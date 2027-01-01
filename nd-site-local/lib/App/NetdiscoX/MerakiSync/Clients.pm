package App::NetdiscoX::MerakiSync::Clients;

use strict;
use warnings;
use File::Temp qw(tempfile);
use JSON::PP qw(encode_json);
use App::NetdiscoX::MerakiSync::ClientData qw(
    network_clients_path classify_client_connection wireless_client_data usable_client_ip
);
use App::NetdiscoX::MerakiSync::Inventory qw();

sub store_native {
    my ($config, $action, $ip, $rows) = @_;
    my $program = $config->{netdisco_do_cmd} // "$ENV{HOME}/bin/netdisco-do";
    my ($file, $path) = tempfile(UNLINK => 1);
    print {$file} encode_json($rows) or die "Could not write NetDisco client input\n";
    close $file or die "Could not close NetDisco client input\n";
    system($program, $action, '-d', $ip, '-e', '@' . $path) == 0
        or die "NetDisco $action failed for Dashboard observations\n";
}

sub ingest {
    my ($config, $api, $db, $network, $targets, $scheduled) = @_;
    my $window = $scheduled ? ($config->{clients_poll_timespan} // 3600)
        : ($config->{clients_timespan} // 86400);
    my $clients = $api->collection(network_clients_path($network, $window, $scheduled));
    my @gateways = grep { $_->{model} =~ /^(?:MX|Z)/i } values %$targets;
    my $gateway = @gateways == 1 ? $gateways[0]{ip} : undef;
    my (%macs, %addresses, %wireless, %ports, %seen_arp);
    for my $client (@$clients) {
        my $mac = lc($client->{mac} // '');
        next unless $mac =~ /\A(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\z/;
        my $target = $targets->{$client->{recentDeviceSerial} // ''};
        my $connection = classify_client_connection($client);
        if ($target) {
            my $port;
            if ($connection eq 'wireless' && $target->{model} =~ /^MR/i) {
                $port = 'Meraki AP Clients';
                $wireless{$mac} = wireless_client_data($client);
                $ports{$target->{ip}} = $port;
            } elsif ($connection eq 'wired' && $target->{model} =~ /^MS/i) {
                $port = App::NetdiscoX::MerakiSync::Inventory::port_name($db, $target->{ip}, $client->{switchport});
            }
            if (defined $port) {
                my $vlan = $client->{vlan};
                $vlan = defined($vlan) && $vlan =~ /^\d+$/ && $vlan <= 4094 ? 0 + $vlan : 0;
                my $row = { mac => $mac, port => $port, vlan => $connection eq 'wired' ? $vlan : 0 };
                $row->{dns} = $client->{description} if defined $client->{description};
                $macs{$target->{ip}}{join '/', $mac, $port, $row->{vlan}} = $row;
            }
        }
        if ($gateway) {
            for my $candidate (@{$client}{qw(ip ip6)}) {
                my $address = usable_client_ip($candidate) or next;
                next if $seen_arp{"$address/$mac"}++;
                push @{$addresses{$gateway}}, { ip => $address, mac => $mac };
            }
        }
    }
    $db->txn_do(sub {
        for my $ip (keys %ports) {
            $db->resultset('DevicePort')->find_or_create({ ip => $ip, port => $ports{$ip}, type => 'ieee80211' });
            $db->resultset('DevicePortWireless')->find_or_create({ ip => $ip, port => $ports{$ip} });
        }
        $db->resultset('NodeWireless')->update_or_create($_) for grep { defined } values %wireless;
    });
    store_native($config, 'macsuck', $_, [values %{$macs{$_}}]) for sort keys %macs;
    store_native($config, 'arpnip', $_, $addresses{$_}) for sort keys %addresses;
    return scalar @$clients;
}

1;
