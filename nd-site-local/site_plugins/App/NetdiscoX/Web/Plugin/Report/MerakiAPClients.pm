package App::NetdiscoX::Web::Plugin::Report::MerakiAPClients;

use strict;
use warnings;
use Dancer ':syntax';
use Dancer::Plugin::DBIC 'schema';
use Dancer::Plugin::Auth::Extensible;
use App::Netdisco::Web::Plugin;
use File::Basename qw(dirname);
use File::Spec;

my $site_local = File::Spec->rel2abs(
    File::Spec->catdir(dirname(__FILE__), qw(.. .. .. .. ..))
);
register_template_path($site_local);

sub _window_seconds {
    my $config = setting('meraki') || {};
    my $window = $config->{clients_poll_timespan} || 2400;
    $window = 2400 unless $window =~ /\A\d+\z/ && $window > 0 && $window <= 86400;
    return int $window;
}

sub _query_rows {
    my ($sql, @bind) = @_;
    my $dbh = schema(vars->{'tenant'})->storage->dbh;
    my $rows = $dbh->selectall_arrayref($sql, { Slice => {} }, @bind);
    return $rows || [];
}

sub _serve_report {
    my ($tag, $sql, @bind) = @_;
    my $results = _query_rows($sql, @bind);
    if (request->is_ajax) {
        return template "ajax/report/$tag.tt",
            { results => to_json($results) }, { layout => 'noop' };
    }

    header('Content-Type' => 'text/comma-separated-values');
    return template "ajax/report/${tag}_csv.tt",
        { results => $results }, { layout => 'noop' };
}

register_report({
    category     => 'Wireless',
    tag          => 'merakiapclients',
    label        => 'Meraki AP Client Count',
    provides_csv => 1,
    api_endpoint => 1,
});

register_report({
    category     => 'Wireless',
    tag          => 'merakiapclientsbyssid',
    label        => 'Meraki AP Clients by SSID',
    provides_csv => 1,
    api_endpoint => 1,
});

get '/ajax/content/report/merakiapclients' => require_login sub {
    return _serve_report('merakiapclients', q{
        SELECT d.ip::text AS ip,
               COALESCE(d.dns, d.name, d.ip::text) AS device,
               d.model,
               COUNT(DISTINCT n.mac)::integer AS client_count
          FROM device d
          JOIN (SELECT DISTINCT ip FROM device_port_wireless
                 WHERE port LIKE 'Meraki Radio %') ap ON ap.ip = d.ip
          LEFT JOIN node n
            ON n.switch = d.ip
           AND n.port = 'Meraki AP Clients'
           AND n.active = TRUE
           AND n.time_last >= LOCALTIMESTAMP - (? * INTERVAL '1 second')
         GROUP BY d.ip, d.dns, d.name, d.model
         ORDER BY device, d.ip
    }, _window_seconds());
};

get '/ajax/content/report/merakiapclientsbyssid' => require_login sub {
    return _serve_report('merakiapclientsbyssid', q{
        WITH ap_ssids AS (
            SELECT DISTINCT ip, ssid
              FROM device_port_ssid
             WHERE port LIKE 'Meraki Radio %'
               AND ssid IS NOT NULL AND ssid <> ''
        ), current_ssid AS (
            SELECT DISTINCT ON (mac) mac, ssid
              FROM node_wireless
             WHERE time_last >= LOCALTIMESTAMP - (? * INTERVAL '1 second')
               AND ssid IS NOT NULL AND ssid <> ''
             ORDER BY mac, time_last DESC
        )
        SELECT d.ip::text AS ip,
               COALESCE(d.dns, d.name, d.ip::text) AS device,
               d.model,
               ap_ssids.ssid,
               COUNT(DISTINCT c.mac)::integer AS client_count
          FROM ap_ssids
          JOIN device d ON d.ip = ap_ssids.ip
          LEFT JOIN node n
            ON n.switch = d.ip
           AND n.port = 'Meraki AP Clients'
           AND n.active = TRUE
           AND n.time_last >= LOCALTIMESTAMP - (? * INTERVAL '1 second')
          LEFT JOIN current_ssid c ON c.mac = n.mac AND c.ssid = ap_ssids.ssid
         GROUP BY d.ip, d.dns, d.name, d.model, ap_ssids.ssid
         ORDER BY device, ap_ssids.ssid
    }, _window_seconds(), _window_seconds());
};

1;
