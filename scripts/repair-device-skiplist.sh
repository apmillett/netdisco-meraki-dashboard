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

# PrimeSkiplist creates this sentinel after it completes. Wait for it after the
# daemon starts; inserting earlier lets jq_warm_thrusters delete our rows.
wait_seconds=${DEVICE_SKIP_MARKER_TIMEOUT:-300}
if [[ ! "$wait_seconds" =~ ^[0-9]+$ ]]; then
  echo "DEVICE_SKIP_MARKER_TIMEOUT must be a non-negative integer." >&2
  exit 2
fi
deadline=$((SECONDS + wait_seconds))
while :; do
  marker=$(sudo -u postgres psql -X -A -t -v ON_ERROR_STOP=1 \
    -d netdisco \
    -c "SELECT EXISTS (SELECT 1 FROM device_skip WHERE backend = '$backend' AND device = '255.255.255.255'::inet)" \
    | tr -d '[:space:]')
  if [[ "$marker" == "t" ]]; then
    break
  fi
  if (( SECONDS >= deadline )); then
    echo "PrimeSkiplist marker did not appear for $backend within ${wait_seconds}s; no rows changed." >&2
    exit 1
  fi
  sleep 5
done

sudo -u postgres psql -X -v ON_ERROR_STOP=1 -v backend="$backend" -d netdisco <<'SQL'
INSERT INTO device_skip (backend, device, actionset, deferrals)
SELECT :'backend', d.ip, '{}'::text[], 0
  FROM device AS d
ON CONFLICT (backend, device) DO NOTHING;
SQL

echo "device_skip allow rows ensured for backend $backend (existing restrictions preserved)."
