package App::NetdiscoX::Worker::Plugin::MerakiClients;

use strict;
use warnings;
use Dancer ':syntax';

use App::Netdisco::Worker::Plugin;
use aliased 'App::Netdisco::Worker::Status';
use App::NetdiscoX::Worker::Plugin::MerakiSync ();

register_worker({ phase => 'main' }, sub {
    my ($job) = @_;
    my $processed = eval {
        App::NetdiscoX::Worker::Plugin::MerakiSync::sync_clients_only();
    };

    if ($@) {
        warn "[Meraki] Scheduled client sync failed: $@\n";
        return Status->error('Meraki client sync failed');
    }

    return Status->done("Meraki client sync: $processed networks processed");
});

1;
