package App::NetdiscoX::MerakiSync::Vendor;

use strict;
use warnings;
use Exporter qw(import);

our @EXPORT_OK = qw(is_meraki_vendor);

sub is_meraki_vendor {
    my ($vendor) = @_;
    return defined $vendor && !ref $vendor && lc($vendor) eq 'cisco meraki';
}

1;
