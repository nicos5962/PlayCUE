package Plugins::PlayCUE::EmbeddedCue;

# Make an external .cue win over a cue sheet embedded in a FLAC file.
#
# Lyrion's Slim::Formats::FLAC::getTag turns a FLAC with an embedded cue sheet
# (CUESHEET tag or CUESHEET metadata block) into a container ('fec') and builds
# the tracks from that embedded sheet. When an external .cue in the same folder
# also references the file, both sheets write the same virtual tracks and the
# embedded one ends up winning, leaving the external sheet's album empty.
#
# This module wraps getTag: if an external .cue in the file's folder references
# the file, the embedded cue sheet is hidden from Lyrion for that call. The file
# is then read as a plain audio file, the external .cue turns it into a hidden
# 'cur' track, and Plugins::PlayCUE::Cleanup handles the rest. FLAC files with
# only an embedded cue sheet are not affected. Files are never modified.

use strict;
use warnings;

use File::Basename qw(dirname basename);
use Slim::Utils::Log;
use Plugins::PlayCUE::Cleanup ();    # declares the plugin.playcue log category

my $log = logger('plugin.playcue');

my $installed;
our $hideEmbedded = 0;    # "our" so it can be local-ized per getTag call

sub install {
    return if $installed;

    eval { require Slim::Formats::FLAC; 1 } or do {
        $log->error("Cannot load Slim::Formats::FLAC, embedded cue sheet override disabled: $@");
        return;
    };

    my $origGetTag      = Slim::Formats::FLAC->can('getTag');
    my $origStandardTag = Slim::Formats::FLAC->can('_getStandardTag');

    if (!$origGetTag || !$origStandardTag) {
        $log->error('Slim::Formats::FLAC changed (getTag/_getStandardTag missing), embedded cue sheet override disabled');
        return;
    }

    no warnings 'redefine';

    *Slim::Formats::FLAC::getTag = sub {
        my ($class, $file) = @_;

        local $hideEmbedded = ($file && hasExternalCue($file)) ? 1 : 0;

        return $origGetTag->(@_);
    };

    *Slim::Formats::FLAC::_getStandardTag = sub {
        my $tags = $origStandardTag->(@_);

        if ($hideEmbedded && ref $tags eq 'HASH'
            && (exists $tags->{CUESHEET} || exists $tags->{CUESHEET_BLOCK})) {
            delete @{$tags}{qw(CUESHEET CUESHEET_BLOCK)};
            main::INFOLOG && $log->is_info && $log->info('External cue sheet wins, ignoring embedded one');
        }

        return $tags;
    };

    $installed = 1;
    $log->info('Embedded cue sheet override installed');
}

# True if a .cue file in the same folder has a FILE line naming this file
sub hasExternalCue {
    my $file = shift;

    my $dir  = dirname($file);
    my $name = basename($file);

    opendir(my $dh, $dir) or return 0;
    my @cues = grep { /\.cue$/i && -f "$dir/$_" } readdir($dh);
    closedir($dh);

    for my $cue (@cues) {
        open(my $fh, '<:raw', "$dir/$cue") or next;

        while (my $line = <$fh>) {
            $line =~ s/^\xEF\xBB\xBF//;    # UTF-8 BOM
            next unless $line =~ /^\s*FILE\s+(?:"([^"]+)"|(\S+))/i;

            my $ref = basename(defined $1 ? $1 : $2);
            $ref =~ s{.*\\}{};             # Windows-style paths

            if ($ref eq $name || lc($ref) eq lc($name)) {
                close($fh);
                return 1;
            }
        }

        close($fh);
    }

    return 0;
}

1;
