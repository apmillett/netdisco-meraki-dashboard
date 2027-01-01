use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use App::NetdiscoX::MerakiSync::Coverage qw(gateway_for update_coverage read_coverage);

my @gateways = qw(192.0.2.1 192.0.2.2);
my @routes = (
    { ip => $gateways[0], subnet => '198.51.100.0/24', port => 'vlan10' },
    { ip => $gateways[1], subnet => '203.0.113.0/24', port => 'vlan10' },
);
is_deeply([gateway_for(\@gateways, \@routes, '198.51.100.30', 10)], [$gateways[0], undef], 'unique VLAN and subnet select gateway');
is_deeply([gateway_for(\@gateways, \@routes, '198.51.100.30', 20)], [undef, 'no_matching_gateway_subnet'], 'VLAN mismatch stays unresolved');
push @routes, { ip => $gateways[1], subnet => '198.51.100.0/24', port => 'vlan10' };
is_deeply([gateway_for(\@gateways, \@routes, '198.51.100.30', 10)], [undef, 'ambiguous_gateway'], 'overlap stays unresolved');
is_deeply([gateway_for([$gateways[0]], [], '2001:db8::1', undef)], [$gateways[0], undef], 'single gateway retains IPv6 handling');
my $path = tempdir(CLEANUP => 1) . '/coverage.json';
update_coverage($path, 'N_TEST', { observed => 3 }, 1);
my $last = read_coverage($path)->{N_TEST}{last_success};
ok($last, 'successful timestamp stored');
update_coverage($path, 'N_TEST', { failed_jobs => 1 }, 0);
is(read_coverage($path)->{N_TEST}{last_success}, $last, 'failed poll preserves previous success');
ok(!read_coverage($path)->{N_TEST}{complete}, 'failed attempt clearly marked');
done_testing();
