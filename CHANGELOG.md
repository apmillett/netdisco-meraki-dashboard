# Changelog

## Unreleased

## v1.0.2

- Import LLDP/CDP neighbors from Dashboard’s paginated bulk switch topology feed with a per-device fallback.
- Add an on-demand MX/Z uplink address report.
- Import negotiated speed and duplex for connected Meraki switch ports from the existing status response. Preserve stored values when Dashboard returns blank or unsupported values.
- Upsert management and gateway addresses using NetDisco’s full IP, alias and VRF key. Preserve device metadata if a dependent inventory write fails, and continue inventory sync with other devices.

## v1.0.1

- Load NetDisco’s local Perl libraries automatically when running `meraki-report` from a standard installation.
- Add optional per-network client coverage with the last successful poll, completed native submissions and unresolved observations.
- Attribute IP/MAC observations in networks with multiple gateways only when a known VLAN and IPv4 subnet identify a unique gateway.
- Add on-demand wireless client-count and signal-quality history reports.
- Resolve Dashboard devices by serial in bulk and load switch-port matches once per client network.
- Skip client requests for networks with no usable local target. Log Dashboard request counts and elapsed time separately from native ingest.
- Continue with other networks and devices after recoverable client ingestion errors, and report the overall run as failed when any occurred.
- Support `MERAKI_SYNC_INVENTORY_ONLY=1` for scheduled inventory without a second client poll.
- Document installation and upgrade steps, coverage settings, report commands, and current polling limits.

## v1.0.0

- Initial public release of the standalone Meraki Dashboard extension for NetDisco.
- Add targeted and organization-wide inventory through `merakisync` plus Dashboard enrichment during Discover.
- Import switch ports, VLAN memberships, available neighbors, gateway VLAN interfaces and addresses, and supported power module inventory.
- Import AP radio and SSID/BSSID data and provide AP client counts and per-SSID reports.
- Schedule `merakiclients` to import client MAC and IP observations through native Macsuck and Arpnip. Reconcile duplicate VLAN 0 observations when a recent API record identifies the VLAN.
- Include example scheduling and timeout settings and an optional systemd hook for device action recovery.
- Dedicate the extension's original contributions under CC0 1.0 and retain NetDisco's BSD 3-Clause notice for the adapted reports.
