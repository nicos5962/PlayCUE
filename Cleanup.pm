package Plugins::PlayCUE::Cleanup;

# Make cue sheets win over embedded tags.
#
# When a cue sheet references a file, Lyrion keeps the file as a hidden track
# (content_type 'cur') but still links it to the album, artists, genres and year
# read from the file's own tags. If those tags differ from the cue sheet, they
# show up as empty albums, ghost artists or genres.
#
# This cleanup unlinks every 'cur' track from album, artists, genres and year,
# then removes the rows that nothing visible points to anymore. The visible
# tracks created from the cue sheet are not touched. Safe to run repeatedly.

use strict;
use warnings;

use Slim::Utils::Log;
use Slim::Schema;

my $log = Slim::Utils::Log->addLogCategory({
    category     => 'plugin.playcue',
    defaultLevel => 'INFO',
    description  => 'PLUGIN_PLAYCUE',
});

my $CUR = "SELECT id FROM tracks WHERE content_type = 'cur'";

sub run {
    my $class = shift;

    return 0 unless Slim::Schema::hasLibrary();

    my $dbh = Slim::Schema->dbh;

    # Quick exit when no hidden track carries any link
    my ($pending) = $dbh->selectrow_array(qq{
        SELECT
            (SELECT COUNT(*) FROM tracks WHERE content_type = 'cur'
                AND (album IS NOT NULL OR year IS NOT NULL OR primary_artist IS NOT NULL))
          + (SELECT COUNT(*) FROM contributor_track WHERE track IN ($CUR))
          + (SELECT COUNT(*) FROM genre_track WHERE track IN ($CUR))
          + (SELECT COUNT(*) FROM albums WHERE NOT EXISTS
                (SELECT 1 FROM tracks t WHERE t.album = albums.id))
    });

    if (!$pending) {
        main::INFOLOG && $log->is_info && $log->info('Nothing to clean');
        return 0;
    }

    my (%stats, @removedAlbums);
    my $ownTxn = $dbh->{AutoCommit};

    eval {
        $dbh->begin_work if $ownTxn;

        for my $t (qw(playcue_cur playcue_albums playcue_contribs playcue_genres playcue_years)) {
            $dbh->do("DROP TABLE IF EXISTS $t");
        }

        # What the hidden tracks link to, before unlinking
        $dbh->do("CREATE TEMPORARY TABLE playcue_cur AS $CUR");
        $dbh->do(q{CREATE TEMPORARY TABLE playcue_albums AS
            SELECT DISTINCT album AS id FROM tracks
            WHERE id IN (SELECT id FROM playcue_cur) AND album IS NOT NULL});
        $dbh->do(q{CREATE TEMPORARY TABLE playcue_contribs AS
            SELECT DISTINCT contributor AS id FROM contributor_track
            WHERE track IN (SELECT id FROM playcue_cur)});
        $dbh->do(q{CREATE TEMPORARY TABLE playcue_genres AS
            SELECT DISTINCT genre AS id FROM genre_track
            WHERE track IN (SELECT id FROM playcue_cur)});
        $dbh->do(q{CREATE TEMPORARY TABLE playcue_years AS
            SELECT DISTINCT year AS id FROM tracks
            WHERE id IN (SELECT id FROM playcue_cur) AND year IS NOT NULL});

        # 1. Unlink hidden tracks. tracks.album is ON DELETE CASCADE, so the
        #    album link must go before any album is deleted.
        $stats{contributor_links} = $dbh->do(q{DELETE FROM contributor_track
            WHERE track IN (SELECT id FROM playcue_cur)}) + 0;
        $stats{genre_links} = $dbh->do(q{DELETE FROM genre_track
            WHERE track IN (SELECT id FROM playcue_cur)}) + 0;
        $dbh->do(q{UPDATE tracks SET album = NULL, year = NULL, primary_artist = NULL
            WHERE id IN (SELECT id FROM playcue_cur)
              AND (album IS NOT NULL OR year IS NOT NULL OR primary_artist IS NOT NULL)});

        # 2. Albums without any track. Not only those of hidden tracks: when two
        #    cue sheets describe the same file (embedded + external), the losing
        #    sheet leaves an album nothing points to. Lyrion itself never removes
        #    those, as it only rechecks albums of tracks it deletes.
        @removedAlbums = @{ $dbh->selectcol_arrayref(q{SELECT id FROM albums
            WHERE NOT EXISTS (SELECT 1 FROM tracks t WHERE t.album = albums.id)}) };

        if (@removedAlbums) {
            # their artists and years become candidates for steps 4 and 6
            $dbh->do(q{INSERT INTO playcue_contribs
                SELECT DISTINCT ca.contributor FROM contributor_album ca
                JOIN albums a ON a.id = ca.album
                WHERE NOT EXISTS (SELECT 1 FROM tracks t WHERE t.album = a.id)});
            $dbh->do(q{INSERT INTO playcue_years
                SELECT DISTINCT year FROM albums
                WHERE year IS NOT NULL
                  AND NOT EXISTS (SELECT 1 FROM tracks t WHERE t.album = albums.id)});
        }

        $stats{albums} = $dbh->do(q{DELETE FROM albums
            WHERE NOT EXISTS (SELECT 1 FROM tracks t WHERE t.album = albums.id)}) + 0;

        # 3. Album credits that only came from hidden tracks (albums shared
        #    between the cue sheet and the files' tags)
        $stats{album_credits} = $dbh->do(q{DELETE FROM contributor_album
            WHERE album IN (SELECT id FROM playcue_albums)
              AND contributor IN (SELECT id FROM playcue_contribs)
              AND NOT EXISTS (
                  SELECT 1 FROM contributor_track ct JOIN tracks t ON t.id = ct.track
                  WHERE t.album = contributor_album.album
                    AND ct.contributor = contributor_album.contributor
                    AND ct.role = contributor_album.role)}) + 0;

        # 4. Artists no track or album credits anymore
        $stats{contributors} = $dbh->do(q{DELETE FROM contributors
            WHERE id IN (SELECT id FROM playcue_contribs)
              AND NOT EXISTS (SELECT 1 FROM contributor_track WHERE contributor = contributors.id)
              AND NOT EXISTS (SELECT 1 FROM contributor_album WHERE contributor = contributors.id)}) + 0;

        # Surviving albums whose main artist was just removed
        $dbh->do(q{UPDATE albums SET contributor = (
                SELECT ca.contributor FROM contributor_album ca WHERE ca.album = albums.id
                ORDER BY CASE ca.role WHEN 5 THEN 0 WHEN 1 THEN 1 WHEN 4 THEN 2 ELSE 3 END
                LIMIT 1)
            WHERE id IN (SELECT id FROM playcue_albums)
              AND contributor IS NOT NULL
              AND contributor NOT IN (SELECT id FROM contributors)});

        # 5. Genres no track uses anymore
        $stats{genres} = $dbh->do(q{DELETE FROM genres
            WHERE id IN (SELECT id FROM playcue_genres)
              AND NOT EXISTS (SELECT 1 FROM genre_track WHERE genre = genres.id)}) + 0;

        # 6. Years no track or album uses anymore
        $stats{years} = $dbh->do(q{DELETE FROM years
            WHERE id IN (SELECT id FROM playcue_years)
              AND NOT EXISTS (SELECT 1 FROM tracks WHERE year = years.id)
              AND NOT EXISTS (SELECT 1 FROM albums WHERE year = years.id)}) + 0;

        for my $t (qw(playcue_cur playcue_albums playcue_contribs playcue_genres playcue_years)) {
            $dbh->do("DROP TABLE IF EXISTS $t");
        }

        $dbh->commit if $ownTxn;
    };

    if (my $err = $@) {
        $log->error("Cleanup failed, rolled back: $err");
        eval { $dbh->rollback } if $ownTxn;
        return 0;
    }

    # The schema caches the last album used; drop it if it was removed
    Slim::Schema->wipeLastAlbumCache($_) for @removedAlbums;

    $log->info(sprintf(
        'Cue sheets win: unlinked %d artist and %d genre links from hidden files; removed %d albums, %d album credits, %d artists, %d genres, %d years',
        map { $stats{$_} || 0 } qw(contributor_links genre_links albums album_credits contributors genres years)
    ));

    return 1;
}

1;
