package App::NetdiscoX::MerakiSync::Coverage;

use strict;
use warnings;
use Exporter 'import';
use File::Basename qw(dirname);
use File::Temp qw(tempfile);
use JSON::PP qw(decode_json encode_json);
use POSIX qw(strftime);
use App::NetdiscoX::MerakiSync::ClientData qw(ipv4_cidr_for_ip);

our @EXPORT_OK = qw(gateway_for update_coverage read_coverage);

sub gateway_for {
    my ($gateways, $routes, $address, $vlan) = @_;
    return ($gateways->[0], undef) if @$gateways == 1;
    return (undef, 'no_gateway') unless @$gateways;
    my %allowed = map { $_ => 1 } @$gateways;
    my %matches;
    for my $route (@$routes) {
        next unless $allowed{$route->{ip}};
        next unless defined $vlan && $vlan =~ /^\d+$/ && $route->{port} eq "vlan$vlan";
        next unless ipv4_cidr_for_ip($address, $route->{subnet});
        $matches{$route->{ip}} = 1;
    }
    return ((keys %matches)[0], undef) if keys(%matches) == 1;
    return (undef, keys(%matches) ? 'ambiguous_gateway' : 'no_matching_gateway_subnet');
}

sub read_coverage {
    my ($path) = @_;
    local $/;
    open my $fh, '<:raw', $path or die "Cannot read Meraki coverage file: $!\n";
    return decode_json(<$fh>);
}

sub update_coverage {
    my ($path, $network, $stats, $complete) = @_;
    return unless defined $path && length $path;
    my $coverage = -e $path ? read_coverage($path) : {};
    my $now = strftime('%Y-%m-%dT%H:%M:%SZ', gmtime);
    my $previous = $coverage->{$network}{last_success};
    $coverage->{$network} = {
        %$stats, last_attempt => $now, complete => $complete ? JSON::PP::true : JSON::PP::false,
        last_success => $complete ? $now : $previous,
    };
    my ($fh, $tmp) = tempfile('.meraki-coverage-XXXXXXXX', DIR => dirname($path), UNLINK => 1);
    print {$fh} encode_json($coverage) or die "Cannot write Meraki coverage: $!\n";
    close $fh or die "Cannot close Meraki coverage: $!\n";
    rename $tmp, $path or die "Cannot replace Meraki coverage: $!\n";
}

1;
