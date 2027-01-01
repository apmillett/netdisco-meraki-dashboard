# Meraki Dashboard extension for NetDisco

A site-local extension that imports Meraki inventory and client observations into NetDisco. Osmogr's [original importer](https://github.com/osmogr/netdisco-meraki) demonstrated the value of this integration. This repository contains a separate worker implementation and report templates adapted from NetDisco 2.117003. See [LICENSE-NetDisco](LICENSE-NetDisco) for the report scaffolding notice.

## Install on a staging instance first

1. Copy `nd-site-local/lib/` into the installation's `nd-site-local/lib/`. Copy `nd-site-local/site_plugins/` into the installation's `site_plugins/`.
2. Merge [deployment/example.yml](deployment/example.yml) with the existing settings. Keep existing entries in the plugin, schedule and job target lists. Use a Dashboard key with read access and replace the schedule anchor with a managed Meraki device IP.
3. Restart the backend and web services and check `netdisco-do --list` for the Meraki actions.
4. Start with a single network. Use the existing NetDisco account and its CLI.

       MERAKI_SYNC_NETWORK_ID=N_EXAMPLE ~/bin/netdisco-do merakisync
       MERAKI_SYNC_NETWORK_ID=N_EXAMPLE ~/bin/netdisco-do merakiclients

Set `MERAKI_SYNC_DEVICE_SERIAL` to restrict inventory to a single device. Discover runs the same enrichment against the existing management address. The AP reports appear under Wireless.

The current candidate uses NetDisco's native direct MAC and ARP ingest per affected device. Measure elapsed time and queue depth before enabling organization-wide polling. Use the top-level action timeout options to give inventory and client jobs separate budgets.

## Release status

This is a local development candidate. Feature parity and live installation still need validation. The license notice covers the NetDisco-derived report code. Confirm the license grant for project contributions before redistributing this tree.

## Optional device action recovery

For sites already using the device skip-list workaround, install the two scripts under `/usr/local/libexec/netdisco-meraki/` with root ownership and mode 0755. Replace the example backend hostname in the systemd drop-in with the configured `workers.BACKEND` value. The scripts assume a local PostgreSQL database named `netdisco`. Install the drop-in in the backend unit's configuration, reload systemd and check the backend startup log after restart.

## Validation so far

- Dashboard returned inventory for an MS130-24X switch, MR76 AP and MX67 gateway. The staged worker exercised those three Discover targets using NetDisco 2.117003 and rolled back the changes.
- Single-network inventory completed inside a rollback transaction and generated 23 MAC and 19 IP/MAC observations. A separate client-only run completed through the native Macsuck and Arpnip workers with database rollback enabled.
- The production schedule still needs a complete cycle under the replacement. Per-device command fan-out remains. Separate rollbacks are necessary for the inventory and native-ingest checks because native workers open their own database connections.
