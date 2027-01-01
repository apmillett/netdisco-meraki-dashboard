package App::NetdiscoX::Worker::Plugin::Macsuck::Meraki;

use strict;
use warnings;
use Dancer ':syntax';

use App::Netdisco::Worker::Plugin;
use Dancer::Plugin::DBIC 'schema';
use aliased 'App::Netdisco::Worker::Status';
use App::NetdiscoX::MerakiSync::NodeReconcile qw(filter_vlan0_duplicates);
use App::NetdiscoX::MerakiSync::Vendor qw(is_meraki_vendor);

# Run before Macsuck::Nodes (namespace "nodes") in the store phase. A Meraki
# SNMP walk can report the same forwarding entry in VLAN 0 even though a recent
# Dashboard client observation supplies its actual VLAN. Filter only that
# duplicate; leave VLAN 0 intact when the API has no recent, port-specific row.
register_worker({ phase => 'store' }, sub {
    my ($job) = @_;
    my $device = $job->device;

    return Status->done('Meraki VLAN reconciliation skipped')
        unless $device && is_meraki_vendor($device->vendor);

    # Direct macsuck jobs are how the API observations enter NetDisco. They
    # already carry their authoritative VLAN and must pass through unchanged.
    return Status->done('Meraki direct client ingest retained') if $job->is_offline;

    my $fwtable = vars->{'fwtable'} || {};
    my $unknown = $fwtable->{0} || {};
    return Status->done('No Meraki VLAN 0 entries to reconcile') unless %$unknown;

    my $conf = setting('meraki') || {};
    my $window = $conf->{clients_poll_timespan} || 2400;
    $window = int($window);
    $window = 2400 if $window < 1 || $window > 86400;

    my $recent = schema('netdisco')->resultset('Node')->search({
        switch    => $device->ip,
        active    => 1,
        vlan      => { '!=' => '0' },
        time_last => { '>' => \[
            "LOCALTIMESTAMP - (? * INTERVAL '1 second')", $window,
        ] },
    }, { columns => [qw/mac port/] });

    my %known_vlan;
    while (my $node = $recent->next) {
        $known_vlan{$node->port}{$node->mac} = 1;
    }

    my ($removed, $suppressed) = filter_vlan0_duplicates($fwtable, \%known_vlan);

    # Retire already-visible VLAN 0 rows too. Filtering only this SNMP result
    # would leave old duplicates active indefinitely when node_freshness is off.
    my $nodes = schema('netdisco')->resultset('Node');
    foreach my $entry (@$suppressed) {
        $nodes->search({
            switch => $device->ip,
            port   => $entry->{port},
            mac    => $entry->{mac},
            vlan   => '0',
            active => 1,
        })->update({ active => 0 });
    }

    debug sprintf ' [%s] macsuck - reconciled %d Meraki VLAN 0 entries using recent Dashboard client VLANs',
        $device->ip, $removed;

    return Status->done("Reconciled $removed Meraki VLAN 0 entries");
});

1;
