package App::NetdiscoX::MerakiSync::Clients;

use strict;
use warnings;
use Time::HiRes qw(time);
use Scalar::Util qw(refaddr);
use Sys::SigAction ();
use App::NetdiscoX::MerakiSync::Coverage qw(gateway_for);
use File::Temp qw(tempfile);
use JSON::PP qw(encode_json);
use App::NetdiscoX::MerakiSync::ClientData qw(
    network_clients_path classify_client_connection wireless_client_data usable_client_ip
);

sub store_native {
    my ($config, $action, $ip, $rows) = @_;
    my $program = $config->{netdisco_do_cmd} // "$ENV{HOME}/bin/netdisco-do";
    my ($file, $path) = tempfile(UNLINK => 1);
    print {$file} encode_json($rows) or die "Could not write NetDisco client input\n";
    close $file or die "Could not close NetDisco client input\n";
    system($program, $action, '-d', $ip, '-e', '@' . $path) == 0
        or die "NetDisco $action failed for Dashboard observations\n";
}

# The caller may recover from individual jobs. A worker deadline must still
# unwind the run immediately.
sub recoverable {
    my ($error) = @_;
    die $error if ref($error) && refaddr($error) == refaddr(Sys::SigAction::TIMEDOUT());
}

sub client_ports {
    my ($db, $clients, $targets) = @_;
    my (%needed, %result);
    for my $client (@$clients) {
        my $target = $targets->{$client->{recentDeviceSerial} // ''};
        my $id = $client->{switchport};
        next unless $target && $target->{model} =~ /^MS/i
            && defined $id && length $id && classify_client_connection($client) eq 'wired';
        $needed{$target->{ip}}{$id} = 1;
        $needed{$target->{ip}}{"Port $id"} = 1;
    }
    return \%result unless keys %needed;
    my @conditions = map { { ip => $_, port => { -in => [keys %{$needed{$_}}] } } } keys %needed;
    while (@conditions) {
        my @batch = splice @conditions, 0, 100;
        my $rows = $db->resultset('DevicePort')->search(\@batch, { columns => [qw(ip port)] });
        while (my $row = $rows->next) {
            $result{$row->ip}{$row->port} = 1;
        }
    }
    return \%result;
}

sub submit_groups {
    my ($config, $metrics, $action, $groups, $coverage) = @_;
    for my $ip (sort keys %$groups) {
        my $started = time;
        ++$metrics->{jobs};
        my $ok = eval { store_native($config, $action, $ip, $groups->{$ip}); 1 };
        my $error = $@;
        $metrics->{native_seconds} += time - $started;
        if ($ok) {
            $coverage->{imported}{$action} += @{$groups->{$ip}};
            next;
        }
        ++$coverage->{failed_jobs};
        recoverable($error);
        ++$metrics->{failed_jobs};
        warn "[Meraki] $action failed for $ip; continuing with other devices\n";
    }
}

sub ingest {
    my ($config, $api, $db, $network, $targets, $scheduled, $metrics, $coverage) = @_;
    my $window = $scheduled ? ($config->{clients_poll_timespan} // 3600)
        : ($config->{clients_timespan} // 86400);
    my %gateways = map { $_->{ip} => 1 } grep { $_->{model} =~ /^(?:MX|Z)/i } values %$targets;
    my @gateways = sort keys %gateways;
    unless (@gateways || grep { $_->{model} =~ /^M[SR]/i } values %$targets) {
        $coverage->{skipped}{no_usable_target} = 1;
        return 0;
    }
    my @routes;
    if (@gateways > 1) {
        my $rows = $db->resultset('DeviceIp')->search({
            ip => { -in => \@gateways }, subnet => { '!=' => undef },
            port => { -like => 'vlan%' },
        }, { columns => [qw(ip subnet port)] });
        while (my $row = $rows->next) {
            push @routes, { ip => $row->ip, subnet => $row->subnet, port => $row->port };
        }
    }
    my $clients = $api->collection(network_clients_path($network, $window, $scheduled));
    $coverage->{observed} = scalar @$clients;
    ++$metrics->{networks};
    $metrics->{clients} += @$clients;
    my $known_ports = client_ports($db, $clients, $targets);
    my (%macs, %addresses, %wireless, %ports, %seen_arp);
    for my $client (@$clients) {
        my $mac = lc($client->{mac} // '');
        unless ($mac =~ /\A(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\z/) {
            ++$coverage->{skipped}{invalid_mac};
            next;
        }
        my $target = $targets->{$client->{recentDeviceSerial} // ''};
        my $connection = classify_client_connection($client);
        if ($target) {
            my $port;
            if ($connection eq 'wireless' && $target->{model} =~ /^MR/i) {
                $port = 'Meraki AP Clients';
                $wireless{$mac} = wireless_client_data($client);
                $ports{$target->{ip}} = $port;
            } elsif ($connection eq 'wired' && $target->{model} =~ /^MS/i) {
                my $id = $client->{switchport};
                my $known = $known_ports->{$target->{ip}} // {};
                if (defined $id && length $id) {
                    $port = $known->{$id} ? $id : $known->{"Port $id"} ? "Port $id" : undef;
                }
            }
            if (!defined $port) {
                ++$coverage->{skipped}{unmapped_port_or_connection};
            } else {
                my $vlan = $client->{vlan};
                $vlan = defined($vlan) && $vlan =~ /^\d+$/ && $vlan <= 4094 ? 0 + $vlan : 0;
                my $row = { mac => $mac, port => $port, vlan => $connection eq 'wired' ? $vlan : 0 };
                $row->{dns} = $client->{description} if defined $client->{description};
                $macs{$target->{ip}}{join '/', $mac, $port, $row->{vlan}} = $row;
            }
        }
        ++$coverage->{skipped}{unmapped_device} unless $target;
        for my $candidate (@{$client}{qw(ip ip6)}) {
            next unless defined $candidate && length $candidate;
            my $address = usable_client_ip($candidate);
            unless ($address) {
                ++$coverage->{skipped}{unusable_address};
                next;
            }
            next if $seen_arp{"$address/$mac"}++;
            my ($gateway, $reason) = gateway_for(\@gateways, \@routes, $address, $client->{vlan});
            if ($gateway) {
                push @{$addresses{$gateway}}, { ip => $address, mac => $mac };
            } else {
                ++$coverage->{skipped}{$reason};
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
    my %mac_rows = map { $_ => [values %{$macs{$_}}] } keys %macs;
    submit_groups($config, $metrics, 'macsuck', \%mac_rows, $coverage);
    submit_groups($config, $metrics, 'arpnip', \%addresses, $coverage);
    return scalar @$clients;
}

1;
