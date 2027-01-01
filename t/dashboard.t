use strict;
use warnings;
use Test::More;
use App::NetdiscoX::MerakiSync::Dashboard;
use App::NetdiscoX::MerakiSync::Inventory qw(vlan_values);

{
    package FakeDashboard;
    our @ISA = ('App::NetdiscoX::MerakiSync::Dashboard');
    sub response {
        my ($self, $path) = @_;
        die "simulated API failure\n" unless exists $self->{$path};
        return @{$self->{$path}};
    }
}

my $api = bless {
    '/networks/start' => [[{ id => 1 }], '<https://api.meraki.com/api/v1/networks/next>; rel="next"'],
    '/networks/next' => [[{ id => 2 }], undef],
}, 'FakeDashboard';
is_deeply($api->collection('/networks/start'), [{ id => 1 }, { id => 2 }], 'collect all pages');
delete $api->{'/networks/next'};
eval { $api->collection('/networks/start') };
like($@, qr/simulated API failure/, 'failed second page fails the entire collection');
$api->{'/networks/next'} = [[{ id => 2 }], '<https://api.meraki.com/api/v1/networks/start>; rel="next"'];
eval { $api->collection('/networks/start') };
like($@, qr/pagination loop/, 'reject a pagination loop');
is_deeply([sort { $a <=> $b } vlan_values('1,3-5,5,4095,7-2')], [1,3,4,5], 'expand valid VLANs only');
done_testing();
