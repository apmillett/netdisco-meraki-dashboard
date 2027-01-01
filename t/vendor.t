use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../nd-site-local/lib";

use App::NetdiscoX::MerakiSync::Vendor qw(is_meraki_vendor);

ok(is_meraki_vendor('cisco meraki'), 'accepts canonical lowercase vendor');
ok(is_meraki_vendor('Cisco Meraki'), 'accepts existing title-case records');
ok(is_meraki_vendor('CISCO MERAKI'), 'vendor comparison is case-insensitive');
ok(!is_meraki_vendor('Cisco'), 'does not classify Cisco devices as Meraki');
ok(!is_meraki_vendor(undef), 'does not classify a missing vendor as Meraki');

done_testing;
