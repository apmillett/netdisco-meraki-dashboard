package App::NetdiscoX::MerakiSync::Inventory;

use strict;
use warnings;
use Exporter 'import';
our @EXPORT_OK = qw(device_ip vlan_values switch_ports gateway_vlans wireless neighbors power_modules save_address topology_snapshot);
use App::NetdiscoX::MerakiSync::ClientData qw(
    ipv4_cidr_for_ip ipv4_cidr_from_mask meraki_port_oper_state
    meraki_port_status_fields meraki_wireless_snapshot meraki_power_module_data
);

sub valid_ip {
    my ($value) = @_;
    return defined($value) && $value ne '0.0.0.0' && ipv4_cidr_for_ip($value, '0.0.0.0/0');
}

sub port_name {
    my ($db, $ip, $id) = @_;
    return unless defined $id && length $id;
    for my $candidate ($id, "Port $id") {
        return $candidate if $db->resultset('DevicePort')->find({ ip => $ip, port => $candidate });
    }
    return;
}

sub put {
    my ($db, $table, $row) = @_;
    return $db->resultset($table)->update_or_create($row);
}

# Dashboard addresses belong to NetDisco's default VRF. Use a single
# upsert so concurrent native discovery cannot race a lookup and insert.
sub save_address {
    my ($db, $ip, $alias, $subnet, $port) = @_;
    $db->storage->dbh_do(sub {
        my (undef, $dbh) = @_;
        $dbh->do(q{
            INSERT INTO device_ip (ip, alias, vrf, subnet, port)
            VALUES (?, ?, '', ?, ?)
            ON CONFLICT (ip, alias, vrf) DO UPDATE SET
                subnet = COALESCE(EXCLUDED.subnet, device_ip.subnet),
                port = COALESCE(EXCLUDED.port, device_ip.port)
        }, undef, $ip, $alias, $subnet, $port);
    });
}

sub device_ip {
    my ($db, $record, $pinned) = @_;
    my @matches = $db->resultset('Device')->search([
        { serial => $record->{serial} }, { chassis_id => $record->{serial} },
    ])->all;
    return if @matches > 1;
    return if $pinned && @matches && $matches[0]->ip ne $pinned;
    return $matches[0]->ip if @matches;
    return $pinned if $pinned;
    my $address = $record->{lanIp};
    return $address if valid_ip($address) && !$db->resultset('Device')->find({ ip => $address });
    return;
}

sub vlan_values {
    my ($list) = @_;
    my %ids;
    for my $entry (split /,/, $list // '') {
        next unless $entry =~ /^\s*(\d+)(?:\s*-\s*(\d+))?\s*$/;
        my ($first, $last) = ($1, $2 // $1);
        next if $first < 1 || $last > 4094 || $first > $last;
        $ids{$_} = 1 for $first .. $last;
    }
    return keys %ids;
}

sub switch_ports {
    my ($db, $ip, $ports, $statuses, $network_vlans) = @_;
    my %live = map { defined $_->{portId} ? ($_->{portId} => $_) : () } @$statuses;
    for my $config (@$ports) {
        my $id = $config->{portId};
        next unless defined $id && length $id;
        my $port = port_name($db, $ip, $id) // "Port $id";
        my $old = $db->resultset('DevicePort')->find({ ip => $ip, port => $port });
        my $status = $live{$id} // {};
        my %row = (ip => $ip, port => $port, type => 'ethernetCsmacd');
        $row{name} = $config->{name} if defined $config->{name};
        $row{up_admin} = $config->{enabled} ? 'up' : 'down' if defined $config->{enabled};
        my $up = meraki_port_oper_state($status->{status}, $old ? $old->up : undef);
        $row{up} = $up if defined $up;
        my $native = $config->{vlan};
        $row{vlan} = $row{pvid} = $native if defined $native && $native =~ /^\d+$/;
        my $fields = meraki_port_status_fields($config, $status);
        for my $field (qw(stp speed duplex)) {
            $row{$field} = $fields->{$field} if exists $fields->{$field};
        }
        put($db, 'DevicePort', \%row);
        put($db, 'DevicePortPower', { ip => $ip, port => $port, %{$fields->{poe}} }) if $fields->{poe};
        my $trunk = ($config->{type} // '') eq 'trunk';
        next unless $trunk || ($config->{type} // '') eq 'access';
        my $allowed = $config->{allowedVlans} // '';
        my $all = $trunk && lc($allowed) eq 'all';
        my %vlans = map { $_ => 1 } $trunk ? ($all ? @$network_vlans : vlan_values($allowed)) : ();
        $vlans{$_} = 1 for grep { defined && /^\d+$/ && $_ > 0 && $_ <= 4094 } ($native, $config->{voiceVlan});
        next unless keys %vlans;
        $db->resultset('DevicePortVlan')->search({ ip => $ip, port => $port, vlan => { -not_in => [keys %vlans] } })->delete
            unless $all || ($trunk && !length $allowed);
        for my $vlan (sort { $a <=> $b } keys %vlans) {
            my $untagged = defined $native && $native == $vlan;
            put($db, 'DevicePortVlan', {
                ip => $ip, port => $port, vlan => $vlan, native => $untagged ? 'true' : 'false',
                egress_tag => $untagged ? 'false' : 'true', vlantype => $config->{type},
                last_discover => \['now()'],
            });
            my $catalog = $db->resultset('DeviceVlan');
            $catalog->find_or_create({ ip => $ip, vlan => $vlan });
        }
    }
}

sub gateway_vlans {
    my ($db, $ip, $vlans) = @_;
    my @valid = grep { defined $_->{id} && $_->{id} =~ /^\d+$/ && $_->{id} >= 1 && $_->{id} <= 4094 } @$vlans;
    return if @valid != @$vlans;
    my (%active, %expired);
    for my $entry (@valid) {
        my $id = $entry->{id};
        my $port = "vlan$id";
        $active{$port} = 1;
        put($db, 'DeviceVlan', { ip => $ip, vlan => $id, description => $entry->{name}, last_discover => \['now()'] });
        put($db, 'DevicePort', { ip => $ip, port => $port, type => 'virtual', name => $entry->{name}, vlan => $id });
        put($db, 'DevicePortVlan', { ip => $ip, port => $port, vlan => $id, native => 'true', egress_tag => 'false', vlantype => 'routed' });
        my $alias = $entry->{applianceIp};
        next unless valid_ip($alias);
        my $subnet = ipv4_cidr_for_ip($alias, $entry->{subnet});
        $db->resultset('DeviceIp')->search({ ip => $ip, vrf => '', port => $port,
            alias => { '!=' => $alias }, -and => [{ alias => { '!=' => $ip } }] })->delete;
        save_address($db, $ip, $alias, $subnet, $port);
    }
    my $memberships = $db->resultset('DevicePortVlan')->search({
        ip => $ip, vlantype => 'routed', port => { -like => 'vlan%' },
    });
    for my $membership ($memberships->all) {
        my $port = $membership->port;
        next if $active{$port} || $port ne 'vlan' . $membership->vlan;
        my $interface = $db->resultset('DevicePort')->find({ ip => $ip, port => $port });
        next if $interface && ($interface->type // '') ne 'virtual';
        $db->resultset('DeviceIp')->search({ ip => $ip, vrf => '', port => $port, alias => { '!=' => $ip } })->delete;
        $expired{$membership->vlan} = 1;
        $membership->delete;
        $interface->delete if $interface;
    }
    for my $vlan (keys %expired) {
        next if $db->resultset('DevicePortVlan')->search({ ip => $ip, vlan => $vlan })->count;
        $db->resultset('DeviceVlan')->search({ ip => $ip, vlan => $vlan })->delete;
    }

}

sub power_modules {
    my ($db, $ip, $device, $slots) = @_;
    return unless ref($slots) eq 'ARRAY';
    my @rows = grep { defined } map { meraki_power_module_data($ip, $device, $_) } @$slots;
    return if @$slots && !@rows;
    my $old = $db->resultset('DeviceModule')->search({ ip => $ip, class => 'meraki-power-supply' });
    $old->delete;
    put($db, 'DeviceModule', $_) for @rows;
}

sub wireless {
    my ($db, $ip, $status) = @_;
    my $view = meraki_wireless_snapshot($status);
    return unless $view && @{$view->{radios}};
    my @radios = map { $_->{port} } @{$view->{radios}};
    my $old_radios = { ip => $ip, port => { -like => 'Meraki Radio %' } };
    $db->resultset('DevicePortSsid')->search($old_radios)->delete;
    for my $radio (@{$view->{radios}}) {
        my %row = %$radio;
        my $port = $row{port};
        delete $row{band};
        put($db, 'DevicePort', { ip => $ip, port => $port, type => 'ieee80211' });
        put($db, 'DevicePortWireless', { ip => $ip, %row });
    }
    put($db, 'DevicePortSsid', { ip => $ip, %$_ }) for @{$view->{ssids}};
    my $stale = { ip => $ip, -and => [
        { port => { -like => 'Meraki Radio %' } }, { port => { -not_in => \@radios } },
    ] };
    $db->resultset($_)->search($stale)->delete for qw(DevicePortWireless DevicePort);
}

sub topology_snapshot {
    my ($ports) = @_;
    return unless ref($ports) eq 'ARRAY';
    my %names = (
        systemname => 'systemName', systemdescription => 'systemDescription',
        portid => 'portId', chassisid => 'chassisId', managementaddress => 'managementAddress',
        deviceid => 'deviceId', platform => 'platform', address => 'address', ipaddress => 'address',
    );
    my %snapshot;
    for my $port (@$ports) {
        next unless ref($port) eq 'HASH' && defined $port->{portId};
        for my $protocol (qw(cdp lldp)) {
            next unless ref($port->{$protocol}) eq 'ARRAY';
            my %fields;
            for my $item (@{$port->{$protocol}}) {
                next unless ref($item) eq 'HASH' && defined $item->{value} && !ref($item->{value});
                my $key = lc($item->{name} // '');
                $key =~ s/[^a-z0-9]//g;
                $fields{$names{$key}} = $item->{value} if exists $names{$key};
            }
            my $identity = $protocol eq 'cdp' ? $fields{deviceId}
                : ($fields{systemName} || $fields{chassisId});
            next unless defined $identity && length $identity;
            $snapshot{$port->{portId}}{$protocol} = \%fields;
        }
    }
    return keys(%snapshot) ? { ports => \%snapshot } : undef;
}

sub neighbors {
    my ($db, $ip, $snapshot) = @_;
    return unless ref($snapshot) eq 'HASH' && ref($snapshot->{ports}) eq 'HASH';
    while (my ($id, $protocols) = each %{$snapshot->{ports}}) {
        next unless ref($protocols) eq 'HASH';
        my $port = port_name($db, $ip, $id) or next;
        my ($neighbor, @fields);
        if (ref($protocols->{cdp}) eq 'HASH') {
            $neighbor = $protocols->{cdp};
            @fields = qw(deviceId portId platform address);
        } elsif (ref($protocols->{lldp}) eq 'HASH') {
            $neighbor = $protocols->{lldp};
            @fields = qw(systemName portId systemDescription managementAddress);
        } else {
            next;
        }
        my ($name, $remote_port, $model, $address) = @{$neighbor}{@fields};
        put($db, 'DevicePort', {
            ip => $ip, port => $port, remote_id => $name // $neighbor->{chassisId},
            remote_port => $remote_port, remote_type => $model,
            remote_ip => valid_ip($address) ? $address : undef,
        });
    }
}

1;
