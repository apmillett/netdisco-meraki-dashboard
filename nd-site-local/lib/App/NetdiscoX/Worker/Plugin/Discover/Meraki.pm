package App::NetdiscoX::Worker::Plugin::Discover::Meraki;

use strict;
use warnings;

use App::Netdisco::Worker::Plugin;
use aliased 'App::Netdisco::Worker::Status';
use App::NetdiscoX::Worker::Plugin::MerakiSync ();
use App::NetdiscoX::MerakiSync::Vendor qw(is_meraki_vendor);

register_worker({ phase => 'store' }, sub {
    my ($job) = @_;
    my $device = $job->device;

    return Status->done('Meraki enrichment skipped')
        unless $device && is_meraki_vendor($device->vendor);

    my $updated = eval {
        App::NetdiscoX::Worker::Plugin::MerakiSync::sync_discovered_device($device);
    };
    if ($@) {
        warn "[Meraki] Per-device enrichment failed for " . ($device->ip || 'unknown IP') . ": $@\n";
        # Dashboard enrichment is best-effort; preserve the successful SNMP
        # discovery result if the API is unavailable or returns bad data.
        return Status->done('Meraki enrichment failed; SNMP discovery retained');
    }

    return Status->done($updated ? 'Meraki API enrichment stored' : 'Meraki API enrichment skipped');
});

1;
