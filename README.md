# Meraki Dashboard extension for NetDisco

A site-local extension that imports Meraki inventory and client observations into NetDisco. Thanks to osmogr for building and sharing the [original Meraki importer](https://github.com/osmogr/netdisco-meraki), which inspired this standalone extension. This repository contains a replacement worker implementation and report templates adapted from NetDisco 2.117003. See the [changelog](CHANGELOG.md) for release history.

## Install on a staging instance first

1. Copy `nd-site-local/lib/` into the installation's `nd-site-local/lib/`. Copy `nd-site-local/site_plugins/` into the installation's `site_plugins/`.
2. Merge [deployment/example.yml](deployment/example.yml) with the existing settings. Keep existing entries in the plugin, schedule and job target lists. Use a Dashboard key with read access and replace the schedule anchor with a managed Meraki device IP.
3. Restart the backend and web services and check `netdisco-do --list` for the Meraki actions.
4. Start with a single network. Use the existing NetDisco account and its CLI.

       MERAKI_SYNC_NETWORK_ID=N_EXAMPLE ~/bin/netdisco-do merakisync
       MERAKI_SYNC_NETWORK_ID=N_EXAMPLE ~/bin/netdisco-do merakiclients

Set `MERAKI_SYNC_DEVICE_SERIAL` to restrict inventory to a single device. Discover runs the same enrichment against the existing management address. The AP reports appear under Wireless.

Set `MERAKI_SYNC_INVENTORY_ONLY=1` on periodic inventory jobs if `merakiclients` is scheduled separately. The sync log includes Dashboard request counts and time, native job counts and time, and failure totals.

Client polling uses NetDisco's native direct MAC and ARP ingest per affected device. Measure elapsed time and queue depth before enabling organization-wide polling. Use the top-level action timeout options to give inventory and client jobs separate budgets.

## Optional device action recovery

For sites already using the device skip-list workaround, install the two scripts under `/usr/local/libexec/netdisco-meraki/` with root ownership and mode 0755. Replace the example backend hostname in the systemd drop-in with the configured `workers.BACKEND` value. The scripts assume a local PostgreSQL database named `netdisco`. Install the drop-in in the backend unit's configuration, reload systemd and check the backend startup log after restart.

## Validation and limitations

- Targeted inventory and client sync ran on NetDisco 2.117003. Discover enrichment was exercised with an MS130-24X switch, MR76 access point and MX67 gateway.
- After upgrading the deployment to NetDisco 2.123001, the backend and web services restarted successfully and all four Meraki worker actions registered.
- Dashboard client data represents observations from a polling window. The AP report relies on recent AP and SSID observations. Client ingestion still invokes native workers per affected device, so organization-wide runtime depends on inventory size and worker load.

## Licence

The original contributions in this standalone extension are dedicated to the public under [CC0 1.0 Universal](LICENSE). Report code and templates adapted from NetDisco retain their [BSD 3-Clause licence and copyright notice](LICENSE-NetDisco).
