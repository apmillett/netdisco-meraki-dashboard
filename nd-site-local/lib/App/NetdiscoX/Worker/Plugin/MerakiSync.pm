package App::NetdiscoX::Worker::Plugin::MerakiSync;

use strict;
use warnings;
use Dancer ':syntax';
use Dancer::Plugin::DBIC 'schema';
use App::Netdisco::Worker::Plugin;
use aliased 'App::Netdisco::Worker::Status';
use App::NetdiscoX::MerakiSync::Dashboard;
use App::NetdiscoX::MerakiSync::Inventory qw(
    device_ip vlan_values switch_ports gateway_vlans wireless neighbors power_modules
);
use App::NetdiscoX::MerakiSync::Clients;
use App::NetdiscoX::MerakiSync::ClientData qw(ipv4_cidr_for_ip ipv4_cidr_from_mask);


sub enabled {
    my ($config, $feature) = @_;
    return !exists($config->{$feature}) || $config->{$feature};
}

sub context {
    my $config = setting('meraki') || {};
    return ($config, App::NetdiscoX::MerakiSync::Dashboard->new($config->{api_key}), schema('netdisco'));
}

sub segment {
    my ($value) = @_;
    die "Invalid Dashboard identifier\n" unless defined $value && $value =~ /\A[A-Za-z0-9_-]+\z/;
    return $value;
}

sub save_device {
    my ($config, $api, $db, $record, $network, $vlans, $pinned, $switches) = @_;
    my $serial = segment($record->{serial});
    my $model = $record->{model} // '';
    return unless $model =~ /^(?:MS|MR|MX|Z)/i || ($record->{productType} // '') eq 'wirelessController';
    my $ip = device_ip($db, $record, $pinned) or return;
    my $root = "/devices/$serial";
    my $ports = $model =~ /^MS/i && enabled($config, 'switch_ports')
        ? ($switches->{$serial} // $api->collection("$root/switch/ports", 1)) : undef;
    my $status = $ports ? $api->collection("$root/switch/ports/statuses", 1) : undef;
    my $radio = $model =~ /^MR/i && enabled($config, 'wireless_status')
        ? $api->get("$root/wireless/status", 1) : undef;
    my $neighbors = enabled($config, 'topology') && $model =~ /^MS/i
        ? $api->get("$root/lldp_cdp", 1) : undef;
    my $mgmt = $model =~ /^M[SR]/i ? $api->get("$root/managementInterface", 1) : undef;
    my $cidr;
    if (ref($mgmt) eq 'HASH' && ref($mgmt->{wan1}) eq 'HASH') {
        my $link = $mgmt->{wan1};
        $cidr = ipv4_cidr_from_mask($ip, $link->{staticSubnetMask})
            if ($link->{staticIp} // '') eq $ip;
        for my $vlan (@{$vlans // []}) {
            next unless defined($link->{vlan}) && ($vlan->{id} // '') eq $link->{vlan};
            $cidr //= ipv4_cidr_for_ip($ip, $vlan->{subnet});
        }
    }
    my %network_vlans = map { defined $_->{id} ? ($_->{id} => 1) : () } @{$vlans // []};
    for my $snapshot (values %$switches) {
        for my $port (@$snapshot) {
            $network_vlans{$_} = 1 for grep { defined && /^\d+$/ && $_ > 0 && $_ <= 4094 }
                ($port->{vlan}, $port->{voiceVlan}, vlan_values($port->{allowedVlans}));
        }
    }
    my $old = $db->resultset('Device')->find({ ip => $ip });
    my %fields = (ip => $ip, serial => $serial, model => $model, vendor => (($record->{productType} // '') eq 'wirelessController' ? 'Cisco' : 'cisco meraki'));
    $fields{chassis_id} = $serial unless $old && $old->chassis_id;
    $fields{num_ports} = scalar @$ports if $ports;
    $fields{layers} = '00000100' if $model =~ /^(?:MX|Z)/i
        && (!$old || ($old->layers // '') !~ /1/);
    $fields{os} = (($record->{productType} // '') eq 'wirelessController' ? 'IOS XE' : 'Meraki')
        unless $old && $old->os;
    my %optional = (name => $record->{name}, os_ver => $record->{firmware},
        mac => $record->{mac}, location => $record->{address} || $network->{name});
    for my $field (keys %optional) {
        $fields{$field} = $optional{$field} if defined $optional{$field} && length $optional{$field};
    }
    $fields{last_discover} = \['now()'] unless $pinned;
    $db->txn_do(sub {
        $db->resultset('Device')->update_or_create(\%fields);
        $db->resultset('DeviceIp')->update_or_create({ ip => $ip, alias => $ip, subnet => $cidr }) if $cidr;
        switch_ports($db, $ip, $ports, $status // [], [keys %network_vlans]) if $ports;
        gateway_vlans($db, $ip, $vlans) if $vlans && $model =~ /^(?:MX|Z)/i;
        wireless($db, $ip, $radio) if $radio;
        neighbors($db, $ip, $neighbors) if $neighbors;
    });
    return $ip;
}

sub appliance_vlans {
    my ($api, $network) = @_;
    return unless ref($network->{productTypes}) eq 'ARRAY' && grep { $_ eq 'appliance' } @{$network->{productTypes}};
    my $id = segment($network->{id});
    my $vlans = $api->collection("/networks/$id/appliance/vlans", 1);
    return $vlans if $vlans && @$vlans;
    return;
}

sub sync_discovered_device {
    my ($device) = @_;
    return unless enabled(setting('meraki') || {}, 'discover');
    my ($config, $api, $db) = context();
    my $id = $device->serial || $device->chassis_id or return;
    my $record = $api->get('/devices/' . segment($id), 1) or return;
    my $network = $api->get('/networks/' . segment($record->{networkId}));
    my $vlans = appliance_vlans($api, $network);
    my %switches;
    if (($record->{model} // '') =~ /^MS/i && enabled($config, 'switch_ports')) {
        my $network_id = segment($network->{id});
        my $members = $api->collection("/networks/$network_id/devices");
        %switches = %{switch_snapshots($api, $members)};
    }
    return save_device($config, $api, $db, $record, $network, $vlans, $device->ip, \%switches);
}

sub switch_snapshots {
    my ($api, $records) = @_;
    my %snapshots;
    for my $device (@$records) {
        next unless ($device->{model} // '') =~ /^MS/i;
        my $serial = segment($device->{serial});
        my $ports = $api->collection("/devices/$serial/switch/ports", 1);
        $snapshots{$serial} = $ports if $ports;
    }
    return \%snapshots;
}

sub sync {
    my ($client_only) = @_;
    my ($config, $api, $db) = context();
    return 0 if $client_only && (!enabled($config, 'clients') || !enabled($config, 'native_ingest'));
    my $org = segment($config->{org_id});
    my $filter = $ENV{MERAKI_SYNC_NETWORK_ID};
    my $serial = $ENV{MERAKI_SYNC_DEVICE_SERIAL};
    if ($serial) {
        my $record = $api->get('/devices/' . segment($serial));
        die "Device is outside selected Dashboard network\n" if $filter && $filter ne $record->{networkId};
        $filter = $record->{networkId};
    }
    my $networks = $api->collection("/organizations/$org/networks");
    my @selected = grep { !$filter || $_->{id} eq $filter } @$networks;
    die "Dashboard network is outside configured organization\n" if $filter && !@selected;
    my $devices = $api->collection("/organizations/$org/devices");
    my %inventory;
    push @{$inventory{$_->{networkId}}}, $_ for grep { defined $_->{networkId} && defined $_->{serial} } @$devices;
    my %power;
    if (!$client_only && enabled($config, 'discover') && enabled($config, 'power_modules')) {
        my $rows = $api->collection("/organizations/$org/devices/powerModules/statuses/byDevice?perPage=1000", 1);
        %power = map { defined $_->{serial} ? ($_->{serial} => $_) : () } @{$rows // []};
    }
    my $processed = 0;
    for my $network (@selected) {
        my $id = segment($network->{id});
        my @records = @{$inventory{$id} // []};
        my $vlans = !$client_only ? appliance_vlans($api, $network) : undef;
        my %targets;
        my $switches = !$client_only && enabled($config, 'discover') && enabled($config, 'switch_ports')
            ? switch_snapshots($api, \@records) : {};
        for my $record (@records) {
            next if $serial && !$client_only && $record->{serial} ne $serial;
            my $ip;
            if (!$client_only && enabled($config, 'discover')) {
                $ip = save_device($config, $api, $db, $record, $network, $vlans, undef, $switches);
            }
            if ($ip && (my $snapshot = $power{$record->{serial}})) {
                $db->txn_do(sub { power_modules($db, $ip, $snapshot, $snapshot->{slots}) });
            }
            my @matches = $db->resultset('Device')->search([
                { serial => $record->{serial} }, { chassis_id => $record->{serial} },
            ])->all;
            $ip //= $matches[0]->ip if @matches == 1;
            $targets{$record->{serial}} = { ip => $ip, model => $record->{model} // '' } if $ip;
        }
        if ((!$serial || $client_only) && enabled($config, 'clients') && enabled($config, 'native_ingest')) {
            App::NetdiscoX::MerakiSync::Clients::ingest($config, $api, $db, $id, \%targets, $client_only);
        }
        ++$processed;
    }
    return $processed;
}

sub sync_clients_only { return sync(1) }

register_worker({ phase => 'main' }, sub {
    my $count = eval { sync(0) };
    if ($@) {
        warn $@;
        return Status->error('Dashboard inventory failed');
    }
    return Status->done("Dashboard inventory completed for $count networks");
});

1;
