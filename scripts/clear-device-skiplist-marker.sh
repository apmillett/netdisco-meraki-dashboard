#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || -z "$1" ]]; then
  echo "Usage: $0 <workers.BACKEND hostname>" >&2
  exit 2
fi

backend=$1
if [[ ! "$backend" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then
  echo "Invalid backend hostname: $backend" >&2
  exit 2
fi

# Delete only NetDisco's synthetic PrimeSkiplist marker. The following
# ExecStartPost hook waits for this marker to be recreated during startup.
sudo -u postgres psql -X -v ON_ERROR_STOP=1 -v backend="$backend" -d netdisco <<'SQL'
DELETE FROM device_skip
 WHERE backend = :'backend'
   AND device = '255.255.255.255'::inet;
SQL
