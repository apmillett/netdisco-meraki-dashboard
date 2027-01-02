package App::NetdiscoX::MerakiSync::ClientData;

use strict;
use warnings;
use Exporter qw(import);
use Socket qw(AF_INET AF_INET6 inet_pton);

our @EXPORT_OK = qw(
    next_page_path network_clients_path classify_client_connection
    ipv4_cidr_from_mask ipv4_cidr_for_ip meraki_port_oper_state
    serial_ip_match_result topology_reconcile_plan
    usable_client_ip wireless_client_data meraki_port_status_fields
    meraki_power_module_data meraki_wireless_snapshot
);

sub next_page_path {
    my ($link_header) = @_;
    return unless defined $link_header && length $link_header;

    for my $link (split /,(?=\s*<)/, $link_header) {
        next unless $link =~ /<([^>]+)>/;
        my $url = $1;
        next unless $link =~ /(?:^|;)\s*rel\s*=\s*(?:"next"|next)(?:\s*;|\s*$)/i;

        if ($url =~ m{\Ahttps://api\.meraki\.com/api/v1(/[^\s]*)\z}i) {
            return $1;
        }
        if ($url =~ m{\A(/api/v1/[^\s]*)\z}) {
            $url = $1;
            $url =~ s{\A/api/v1}{};
            return $url;
        }

        die "[Meraki] Refusing unsafe pagination URL: $url\n";
    }

    return;
}

sub network_clients_path {
    my ($network_id, $timespan, $online_only) = @_;
    die "[Meraki] Invalid network ID for client query\n"
        unless defined $network_id && $network_id =~ /\A[A-Za-z0-9_-]+\z/;
    die "[Meraki] Invalid client query timespan\n"
        unless defined $timespan && $timespan =~ /\A\d+\z/
            && $timespan > 0 && $timespan <= 2_678_400;

    my $path = "/networks/$network_id/clients?perPage=5000&timespan=$timespan";
    # This endpoint declares statuses as an array query parameter. Meraki's
    # API rejects the scalar form (statuses=Online) with "must be an array".
    $path .= '&statuses%5B%5D=Online' if $online_only;
    return $path;
}

sub classify_client_connection {
    my ($client) = @_;
    return 'unknown' unless ref $client eq 'HASH';

    if (defined $client->{recentDeviceConnection} && length $client->{recentDeviceConnection}) {
        return 'wireless' if lc($client->{recentDeviceConnection}) eq 'wireless';
        return 'wired' if lc($client->{recentDeviceConnection}) eq 'wired';
        return 'unknown';
    }

    return 'wireless' if defined $client->{ssid} && length $client->{ssid};
    return 'wired' if defined $client->{switchport} && length $client->{switchport};
    return 'unknown';
}

# Dashboard configuration tells us whether a port is administratively enabled;
# it does not tell us whether a cable/link is up. Use only the live status
# endpoint for operational state and retain an existing SNMP/API value when
# Dashboard has no recognized live status for that port.
sub meraki_port_oper_state {
    my ($status, $existing) = @_;
    return 'up'   if defined $status && lc($status) eq 'connected';
    return 'down' if defined $status && lc($status) =~ /\A(?:disconnected|disabled)\z/;
    return $existing if defined $existing && length $existing;
    return;
}

# Meraki client inventory includes both IPv4 and IPv6 addresses. Netdisco's
# direct arpnip worker accepts either family, but link-local IPv6 addresses
# are not useful as network-wide client identities and may be duplicated.
sub usable_client_ip {
    my ($ip) = @_;
    return unless defined $ip && length $ip && $ip !~ m{[/\s]};

    return $ip if inet_pton(AF_INET, $ip) && $ip ne '0.0.0.0';

    my $packed = inet_pton(AF_INET6, $ip) or return;
    my @octets = unpack 'C16', $packed;
    return if !grep { $_ } @octets;                       # ::
    return if $octets[15] == 1 && !grep { $_ } @octets[0..14]; # ::1
    return if $octets[0] == 0xff;                        # multicast
    return if $octets[0] == 0xfe && ($octets[1] & 0xc0) == 0x80; # fe80::/10
    return $ip;
}

sub wireless_client_data {
    my ($client) = @_;
    return unless ref $client eq 'HASH';
    return unless classify_client_connection($client) eq 'wireless';
    return unless defined $client->{mac} && length $client->{mac};
    return unless defined $client->{ssid} && length $client->{ssid};

    return {
        mac       => lc $client->{mac},
        ssid      => $client->{ssid},
        time_last => \['now()'],
    };
}

# Normalize Meraki's per-AP BSS response into Netdisco's wireless inventory
# shape. Each radio is represented by a stable logical interface; multiple
# SSIDs/BSSIDs on that radio share its channel and transmit-power row.
sub meraki_wireless_snapshot {
    my ($status) = @_;
    return unless ref $status eq 'HASH'
        && ref $status->{basicServiceSets} eq 'ARRAY';

    my (%radios, @ssids);
    for my $bss (@{ $status->{basicServiceSets} }) {
        next unless ref $bss eq 'HASH';
        my $band = $bss->{band} || '';
        $band =~ s/^\s+|\s+$//g;
        next unless $band =~ /\A(?:2\.4|5|6)\s*GHz\z/i;
        $band = $band =~ /^2\.4/i ? '2.4 GHz'
            : $band =~ /^5/i ? '5 GHz' : '6 GHz';
        my $port = "Meraki Radio $band";

        my %radio = (band => $band, port => $port);
        $radio{channel} = 0 + $bss->{channel}
            if defined $bss->{channel} && $bss->{channel} =~ /\A\d+\z/;
        if (defined $bss->{power} && !ref $bss->{power}
            && $bss->{power} =~ /\A\s*(-?\d+)(?:\s*dBm)?\s*\z/i) {
            $radio{power} = 0 + $1;
        }

        # Channel and power are radio-wide. Prefer a complete value if one BSS
        # lacks telemetry; the normal case has identical values for that band.
        my $current = $radios{$band} ||= { band => $band, port => $port };
        $current->{channel} = $radio{channel}
            if defined $radio{channel} && !defined $current->{channel};
        $current->{power} = $radio{power}
            if defined $radio{power} && !defined $current->{power};

        # Meraki returns reserved placeholder names for disabled SSID slots
        # (for example, "Unconfigured SSID 10"). Keep radio telemetry from
        # those entries, but do not expose the disabled slots in inventory.
        next if defined $bss->{enabled} && !$bss->{enabled};

        my $bssid = $bss->{bssid};
        next unless defined $bssid && $bssid =~ /\A(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\z/i;
        next unless defined $bss->{ssidName} && length $bss->{ssidName};

        my %ssid = (
            port  => $port,
            bssid => lc $bssid,
            ssid  => $bss->{ssidName},
        );
        $ssid{broadcast} = $bss->{visible} ? 1 : 0 if defined $bss->{visible};
        push @ssids, \%ssid;
    }

    return {
        radios => [ map { $radios{$_} } sort keys %radios ],
        ssids  => \@ssids,
    };
}

# Normalize the fields which have direct homes in Netdisco's existing schema.
# Meraki's `isAllocated` means power is being drawn; it is not a wattage value.
sub meraki_port_status_fields {
    my ($port, $status) = @_;
    $port = {} unless ref $port eq 'HASH';
    $status = {} unless ref $status eq 'HASH';

    my %fields;
    if (lc($status->{status} // '') eq 'connected') {
        my $speed = $status->{speed} // '';
        if ($speed =~ /\A([0-9]+(?:\.[0-9]+)?) (Mbps|Gbps)\z/ && $1 > 0) {
            my ($rate, $unit) = ($1, $2);
            $fields{speed} = $unit eq 'Gbps' ? sprintf('%.1f Gbps', $rate) : "$rate Mbps";
        }
        my $duplex = lc($status->{duplex} // '');
        $fields{duplex} = $duplex if $duplex eq 'half' || $duplex eq 'full';
    }
    my $stp = ref $status->{spanningTree} eq 'HASH'
        ? $status->{spanningTree}{statuses} : undef;
    $fields{stp} = join(', ', grep { defined $_ && !ref $_ && length $_ } @$stp)
        if ref $stp eq 'ARRAY' && grep { defined $_ && !ref $_ && length $_ } @$stp;

    my $poe = $status->{poe};
    if (ref $poe eq 'HASH' && exists $poe->{isAllocated}
        && defined $poe->{isAllocated} && "$poe->{isAllocated}" =~ /\A(?:0|1)\z/) {
        my $allocated = $poe->{isAllocated} ? 1 : 0;
        my $enabled = $port->{poeEnabled};
        my $admin = defined $enabled && "$enabled" =~ /\A(?:0|1)\z/
            ? ($enabled ? 'true' : 'false') : undef;
        my $power_status = $allocated ? 'deliveringPower'
            : defined $admin ? ($enabled ? 'searching' : 'disabled') : undef;
        $fields{poe} = {
            (defined $admin ? (admin => $admin) : ()),
            (defined $power_status ? (status => $power_status) : ()),
        };
    }

    return \%fields;
}

sub meraki_power_module_data {
    my ($device_ip, $device, $slot) = @_;
    return unless defined $device_ip && ref $device eq 'HASH' && ref $slot eq 'HASH';
    return unless defined $slot->{number} && $slot->{number} =~ /\A\d+\z/;

    my $number = 0 + $slot->{number};
    my $model = defined $slot->{model} && !ref $slot->{model} ? $slot->{model} : '';
    my $serial = defined $slot->{serial} && !ref $slot->{serial} ? $slot->{serial} : '';
    my $status = defined $slot->{status} && !ref $slot->{status} ? $slot->{status} : '';
    return unless length $model || length $serial || length $status;

    return {
        ip            => $device_ip,
        index         => 1_000_000 + $number,
        name          => "Power Supply $number",
        description   => join(' - ', grep { length } ($model, $status)),
        type          => 'Power Supply',
        class         => 'meraki-power-supply',
        pos           => $number,
        model         => (length $model ? $model : undef),
        serial        => (length $serial ? $serial : undef),
        fru           => 1,
        last_discover => \['now()'],
    };
}

sub serial_ip_match_result {
    my ($ips) = @_;
    $ips = [] unless ref $ips eq 'ARRAY';
    return { status => 'none' } unless @$ips;
    return { status => 'ambiguous' } if @$ips > 1;
    return { status => 'unique', ip => $ips->[0] };
}

sub topology_reconcile_plan {
    my ($snapshot, $existing_ports) = @_;
    $snapshot = {} unless ref $snapshot eq 'HASH';
    $existing_ports = [] unless ref $existing_ports eq 'ARRAY';
    my %ports = map { $_ => { %{$snapshot->{$_} || {}} } } keys %$snapshot;
    for my $port (@$existing_ports) {
        next unless ref $port eq 'HASH' && defined $port->{port};
        next if exists $ports{$port->{port}};
        next unless grep { defined $port->{$_} }
            qw(remote_ip remote_id remote_port remote_type);
        $ports{$port->{port}} = {
            remote_ip => undef,
            remote_id => undef,
            remote_port => undef,
            remote_type => undef,
        };
    }
    return \%ports;
}

sub ipv4_octets {
    my ($ip) = @_;
    return unless defined $ip && $ip =~ /\A(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\z/;
    my @octets = ($1, $2, $3, $4);
    return if grep { $_ > 255 } @octets;
    return @octets;
}

sub ipv4_cidr_for_ip {
    my ($ip, $network) = @_;
    my @ip_octets = ipv4_octets($ip);
    return unless @ip_octets;
    return unless defined $network && $network =~ /\A(\d{1,3}(?:\.\d{1,3}){3})\/(\d{1,2})\z/;
    my ($base, $prefix) = ($1, $2);
    return if $prefix > 32;
    my @base_octets = ipv4_octets($base);
    return unless @base_octets;

    my @network_octets;
    my $remaining = 0 + $prefix;
    for my $octet (@ip_octets) {
        my $bits = $remaining >= 8 ? 8 : $remaining;
        my $mask = $bits == 0 ? 0 : (255 << (8 - $bits)) & 255;
        push @network_octets, $octet & $mask;
        $remaining -= $bits;
    }

    return unless join('.', @network_octets) eq join('.', @base_octets);
    return join('.', @network_octets) . "/$prefix";
}

sub ipv4_cidr_from_mask {
    my ($ip, $mask) = @_;
    my @mask_octets = ipv4_octets($mask);
    return unless @mask_octets;
    my $bits = join '', map { sprintf '%08b', $_ } @mask_octets;
    return unless $bits =~ /\A1*0*\z/;
    my $prefix = ($bits =~ tr/1/1/);
    my @ip_octets = ipv4_octets($ip);
    return unless @ip_octets;

    my @network_octets;
    my $remaining = $prefix;
    for my $octet (@ip_octets) {
        my $count = $remaining >= 8 ? 8 : $remaining;
        my $octet_mask = $count == 0 ? 0 : (255 << (8 - $count)) & 255;
        push @network_octets, $octet & $octet_mask;
        $remaining -= $count;
    }

    return join('.', @network_octets) . "/$prefix";
}

1;
