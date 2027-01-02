# Meraki Dashboard extension for NetDisco

A site-local extension for importing Cisco Meraki inventory and client observations into NetDisco. Thanks to osmogr for sharing the [original Meraki importer](https://github.com/osmogr/netdisco-meraki), which inspired this standalone implementation. See the [changelog](CHANGELOG.md) for release history.

## What it provides

- **Discover enrichment** adds Dashboard firmware, serial and location to known devices while keeping their management IP.
- **Inventory sync** imports switch ports with negotiated speed and duplex, VLAN memberships, available LLDP/CDP neighbors, gateway VLAN interfaces and addresses, supported power modules, and AP radios and SSIDs.
- **Client sync** feeds wired and wireless MAC observations and supported IP/MAC mappings into NetDisco's native Macsuck and Arpnip workers. The Macsuck hook reconciles matching VLAN 0 duplicates.
- **Wireless reports** include AP client counts and per-SSID counts in the NetDisco web interface. The command-line reports offer historical Dashboard client counts, RSSI and SNR, and per-network client coverage.

## Install or upgrade

Validated on NetDisco 2.123001. The extension uses NetDisco's site-local plugin interfaces and existing database schema. It also needs a Dashboard API key with read access to the configured organization and the endpoints used by the enabled features.

1. Copy the contents of `nd-site-local/lib/` into the installation's `nd-site-local/lib/`. Copy the contents of `nd-site-local/site_plugins/` into the installation's `site_plugins/`. When upgrading, copy all the modules together.
2. For command-line reports, install [scripts/meraki-report](scripts/meraki-report) in the NetDisco account's `~/bin/`. Run it as that account. The command loads libraries from a standard NetDisco installation under the account’s home directory or `NETDISCO_HOME`. For a custom Perl installation, use the same Perl environment as the NetDisco service.
3. Merge [deployment/example.yml](deployment/example.yml) into the active `environments/deployment.yml`. Preserve existing entries in the plugin, job target and schedule lists. Set `meraki.api_key`, `meraki.org_id`, and the schedule anchor IP. Keep the key in the deployment file.
4. Restart the backend and web services. Check `netdisco-do --list` for `merakisync`, `merakiclients`, `discover::meraki`, and `macsuck::meraki`. The AP reports appear under **Wireless**.
5. Start with a single network before enabling the schedule for the organization.

   ```sh
   MERAKI_SYNC_NETWORK_ID=N_EXAMPLE MERAKI_SYNC_INVENTORY_ONLY=1 ~/bin/netdisco-do merakisync
   MERAKI_SYNC_NETWORK_ID=N_EXAMPLE ~/bin/netdisco-do merakiclients
   ```

## Scheduling and configuration

- `merakisync` handles inventory and can also import clients. Set `MERAKI_SYNC_INVENTORY_ONLY=1` on periodic inventory jobs when `merakiclients` handles client polling. Set `MERAKI_SYNC_DEVICE_SERIAL` to target one device for inventory or its network for client polling.
- `merakiclients` fetches recent online observations. `meraki.clients_poll_timespan` defaults to 3,600 seconds. The example runs hourly, and its anchor IP identifies the scheduled job. Scope the poll to one network with `MERAKI_SYNC_NETWORK_ID` when invoking it manually.
- The top-level `merakisync_timeout` and `merakiclients_timeout` settings give the two actions separate time budgets. Logs break out Dashboard requests, retries, native jobs and elapsed time. Recoverable failures let other networks and devices proceed, and the run reports failure if any of those operations failed.
- Inventory uses the bulk Dashboard switch topology feed when available, with a per-device fallback. Set `meraki.bulk_topology: false` to use only the per-device endpoint.
- Optional switches under `meraki` include `discover`, `clients`, `native_ingest`, `switch_ports`, `topology`, `wireless_status`, and `power_modules`. They default to enabled. Set `meraki.netdisco_do_cmd` if the NetDisco launcher is outside `~/bin/`.

## Client coverage and wireless history

Enable coverage by setting `meraki.client_coverage_file` to an absolute path in a directory writable by the service account. Keep the directory private to that account. The coverage file is created on the first run and records the latest attempt and last successful poll by network.

```sh
~/bin/meraki-report coverage
~/bin/meraki-report uplinks --serial Q2XX-XXXX-XXXX
~/bin/meraki-report client-count --serial Q2XX-XXXX-XXXX --hours 24
~/bin/meraki-report signal-quality --serial Q2XX-XXXX-XXXX --hours 24 --band 5
```

Coverage counts observations accepted by successful native worker invocations and records reasons for skipped placement or addresses. One client can contribute to multiple counters. When a network has multiple mapped gateways, an IP/MAC observation requires a unique match on both the Dashboard VLAN and a stored routed IPv4 subnet. Ambiguous matches and IPv6 observations in these networks are reported as unresolved.

The uplink command shows assigned interface addresses for an MX or Z device. It reads Dashboard on demand and does not change NetDisco management or alias addresses.

The wireless commands query Dashboard on demand and return JSON with hourly intervals. Use `--ssid` with a Dashboard SSID slot number or `--band` to narrow the report. An interval with a null reading represents missing telemetry, distinct from a measured zero. Use `--config` to select a deployment file outside the service account's usual NetDisco directory.

## Operational limits

- Client data represents recent Dashboard observations. Organization-wide runs still launch a native ingest command per affected device, so workload and queue depth matter. Measure a full scheduled cycle before increasing frequency.
- Live ARP table collection is outside this release. The extension submits IP/MAC associations derived from Dashboard client observations.
- The optional [systemd recovery hook](deployment/systemd/netdisco-backend.service.d/10-device-skip-repair.conf) is for sites affected by device action buttons becoming disabled after a restart. It assumes a local PostgreSQL database named `netdisco`. Install the helper scripts in the root-owned directory `/usr/local/libexec/netdisco-meraki/` with mode `0755`, replace the example hostname with the configured `workers.BACKEND` value, install the drop-in, and reload systemd before restarting the backend.

## Licence

The original contributions in this standalone extension are dedicated to the public under [CC0 1.0 Universal](LICENSE). Report code and templates adapted from NetDisco retain their [BSD 3-Clause licence and copyright notice](LICENSE-NetDisco).
