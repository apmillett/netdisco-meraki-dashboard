package App::NetdiscoX::MerakiSync::Dashboard;

use strict;
use warnings;
use HTTP::Tiny;
use JSON::PP qw(decode_json);
use Time::HiRes qw(time sleep);
use App::NetdiscoX::MerakiSync::ClientData qw(next_page_path);

sub new {
    my ($class, $key) = @_;
    die "Meraki API key is missing\n" unless defined $key && length $key;
    return bless {
        http => HTTP::Tiny->new(verify_SSL => 1, timeout => 20, max_redirect => 0),
        key => $key,
        next_request => 0,
        metrics => { requests => 0, retries => 0, seconds => 0 },
    }, $class;
}

sub response {
    my ($self, $path, $optional) = @_;
    die "Invalid Dashboard API path\n" unless $path =~ m{\A/(?:devices|networks|organizations)/[^\s#]+\z};
    my $started = time;
    for my $attempt (0 .. 4) {
        my $delay = $self->{next_request} - time;
        sleep($delay) if $delay > 0;
        $self->{next_request} = time + 0.2;
        ++$self->{metrics}{requests};
        my $reply = $self->{http}->get("https://api.meraki.com/api/v1$path", {
            headers => { 'X-Cisco-Meraki-API-Key' => $self->{key}, Accept => 'application/json' },
        });
        if ($reply->{success}) {
            $self->{metrics}{seconds} += time - $started;
            return (decode_json($reply->{content}), $reply->{headers}{link});
        }
        my $status = $reply->{status};
        if ($optional && ($status == 400 || $status == 404)) {
            $self->{metrics}{seconds} += time - $started;
            return;
        }
        if (($status == 429 || $status >= 500) && $attempt < 4) {
            ++$self->{metrics}{retries};
            my $retry = $reply->{headers}{'retry-after'};
            die "Dashboard retry exceeds request budget\n" if defined $retry && $retry =~ /^\d+$/ && $retry > 60;
            sleep(defined $retry && $retry =~ /^\d+$/ ? $retry : 2 ** $attempt);
            next;
        }
        $self->{metrics}{seconds} += time - $started;
        die "Dashboard GET failed (HTTP $status)\n";
    }
}

sub metrics { return $_[0]{metrics} }

sub get {
    my ($self, @args) = @_;
    my ($data) = $self->response(@args);
    return $data;
}

sub collection {
    my ($self, $path, $optional, $items_key) = @_;
    my (%visited, @rows);
    while (defined $path) {
        die "Dashboard returned a pagination loop\n" if $visited{$path}++;
        my ($page, $links) = $self->response($path, $optional && keys(%visited) == 1);
        return unless defined $page;
        $page = $page->{$items_key} if defined $items_key && ref($page) eq 'HASH';
        die "Dashboard collection response is malformed\n"
            unless ref($page) eq 'ARRAY' && !grep { ref($_) ne 'HASH' } @$page;
        push @rows, @$page;
        $path = next_page_path($links);
    }
    return \@rows;
}

1;
