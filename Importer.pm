package Plugins::PlayCUE::Importer;

# Scanner side (scanner.pl): post-scan importer. Weight 80 runs it before the
# full-text search index (weight 90), so the index never sees the removed rows.

use strict;
use warnings;

use Slim::Music::Import;
use Plugins::PlayCUE::Cleanup;
use Plugins::PlayCUE::EmbeddedCue;

sub initPlugin {
    my $class = shift;

    # loaded by both scanner.pl and the server
    Plugins::PlayCUE::EmbeddedCue->install();

    Slim::Music::Import->addImporter($class, {
        type   => 'post',
        weight => 80,
        use    => 1,
    });

    return 1;
}

sub startScan {
    my $class = shift;

    Plugins::PlayCUE::Cleanup->run();

    Slim::Music::Import->endImporter($class);
    return;
}

1;
