package Plugins::PlayCUE::Plugin;

# Server side: run the cleanup after in-process scans (single album/track rescans,
# auto-rescan). Scans run by scanner.pl are handled by Plugins::PlayCUE::Importer.

use strict;
use warnings;

use base qw(Slim::Plugin::Base);

use Slim::Utils::Log;
use Slim::Utils::Scanner::API;
use Plugins::PlayCUE::Cleanup;
use Plugins::PlayCUE::EmbeddedCue;

# log category is declared in Cleanup.pm, which the scanner loads too
my $log = logger('plugin.playcue');

sub initPlugin {
    my $class = shift;

    my $version = $class->_pluginDataFor('version') || 'unknown';
    $log->info("Initializing PlayCUE plugin $version");

    Plugins::PlayCUE::EmbeddedCue->install();

    Slim::Utils::Scanner::API->onFinished({
        cb => sub { Plugins::PlayCUE::Cleanup->run() },
    });

    $class->SUPER::initPlugin(@_);
}

sub getDisplayName { 'PLUGIN_PLAYCUE' }

1;
