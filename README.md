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
