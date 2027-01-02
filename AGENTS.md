# Working on the Meraki Dashboard extension

This is an independent, site-local Perl extension for NetDisco. It enriches device inventory and imports Cisco Meraki Dashboard observations into NetDisco. The original osmogr project is credited in the README. Use the standalone implementation and documented interfaces when extending it. Keep NetDisco's BSD 3-Clause notice for adapted report code. New project contributions use CC0.

## Where to work

- `nd-site-local/lib/App/NetdiscoX/MerakiSync/` contains API, inventory, client and coverage logic.
- `nd-site-local/lib/App/NetdiscoX/Worker/Plugin/` contains the `merakisync`, `merakiclients`, Discover and Macsuck entry points.
- `nd-site-local/site_plugins/` contains web reports and templates. `scripts/meraki-report` contains on-demand reports.
- `deployment/example.yml` is a merge example. Keep it aligned with the README and use fictional device identifiers, documentation addresses and placeholder credentials.

## Integration rules

- Preserve the existing CLI and site-local configuration unless a change explicitly requires migration. Prefer NetDisco's existing worker and storage interfaces for MAC/IP ingestion and aging.
- Match device identity using reliable serial and interface evidence. Preserve a known management IP and existing SNMP values where Dashboard returns incomplete data. Keep ambiguous client or gateway placement unresolved.
- Reconcile inventory only from complete, appropriate snapshots. Keep API pagination, retries and the shared organization request budget in mind. Avoid adding report queries to the hourly client poll.
- Keep customer names, addresses, serials, API keys and raw production output out of Git, tests and public issue reports. Use synthetic or sanitized fixtures.

## Verification and releases

- When verification is in scope, run the focused Perl checks with `prove -I nd-site-local/lib t`. For worker changes, verify with the installed NetDisco and Perl environment. Prefer a targeted device or network before an organization-wide run.
- For polling changes, distinguish queue delay, Dashboard request time and native ingest runtime. Report the tested NetDisco version and any validation gaps.
- Follow the user's authorization for live deployments and restarts. Keep rollback copies and verify service state and the relevant worker or report after deployment.
- Update `README.md` when operator steps or supported behavior change. Record user-visible changes under **Unreleased** in `CHANGELOG.md` until a version is requested. Keep published release tags stable.
- Use the configured Git identity. Avoid overriding author or committer metadata with a tool identity. Describe AI assistance in the submission when the target project requests disclosure, and include the actual verification performed.
