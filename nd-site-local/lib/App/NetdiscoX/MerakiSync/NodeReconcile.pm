package App::NetdiscoX::MerakiSync::NodeReconcile;

use strict;
use warnings;
use Exporter 'import';

our @EXPORT_OK = qw(filter_vlan0_duplicates);

sub filter_vlan0_duplicates {
    my ($fwtable, $known_vlan) = @_;
    return 0 unless ref $fwtable eq 'HASH' && ref $known_vlan eq 'HASH';

    my $unknown = $fwtable->{0} || {};
    my $removed = 0;
    my @suppressed;
    foreach my $port (keys %$unknown) {
        foreach my $mac (keys %{ $unknown->{$port} || {} }) {
            next unless $known_vlan->{$port}{$mac};
            delete $unknown->{$port}{$mac};
            ++$removed;
            push @suppressed, { port => $port, mac => $mac };
        }
        delete $unknown->{$port} unless keys %{ $unknown->{$port} || {} };
    }
    delete $fwtable->{0} unless keys %$unknown;

    return wantarray ? ($removed, \@suppressed) : $removed;
}

1;
