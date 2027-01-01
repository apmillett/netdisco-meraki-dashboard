use strict;
use warnings;
use Test::More;
use lib 'nd-site-local/lib';
use App::NetdiscoX::MerakiSync::NodeReconcile qw(filter_vlan0_duplicates);

my $fwtable = {
    0 => {
        'Port 1' => { '00:11:22:33:44:55' => 1, '00:11:22:33:44:66' => 1 },
        'Port 2' => { '00:11:22:33:44:66' => 1, '00:11:22:33:44:77' => 1 },
    },
    219 => {
        'Port 1' => { '00:11:22:33:44:55' => 1 },
    },
};
my $api_known = {
    'Port 1' => { '00:11:22:33:44:55' => 1 },
    'Port 2' => { '00:11:22:33:44:66' => 1 },
};

my ($removed, $suppressed) = filter_vlan0_duplicates($fwtable, $api_known);
is($removed, 2,
    'removes VLAN 0 rows only for a recent API observation on that port');
is_deeply([sort map { $_->{port} . '/' . $_->{mac} } @$suppressed], [
    'Port 1/00:11:22:33:44:55', 'Port 2/00:11:22:33:44:66',
], 'returns the exact VLAN 0 rows to retire from the database');
ok(!exists $fwtable->{0}{'Port 1'}{'00:11:22:33:44:55'},
    'matching duplicate VLAN 0 row removed');
ok(!exists $fwtable->{0}{'Port 2'}{'00:11:22:33:44:66'},
    'API observation on its matching port removes VLAN 0 row');
ok(exists $fwtable->{0}{'Port 2'}{'00:11:22:33:44:77'},
    'unknown VLAN row retained without a matching API observation');
ok(exists $fwtable->{219}{'Port 1'}{'00:11:22:33:44:55'},
    'known VLAN entry is not modified');

my $wrong_port = { 0 => { 'Port 1' => { '00:11:22:33:44:88' => 1 } } };
is(filter_vlan0_duplicates($wrong_port, {
    'Port 3' => { '00:11:22:33:44:88' => 1 },
}), 0, 'matching MAC on a different port is not treated as a duplicate');

done_testing;
