#!/bin/bash
# Ad-hoc read/write against the Turso (libsql) usage history mirror.
#
# Examples:
#   ./turso-query.sh "SELECT service, MAX(fetched_at) FROM usage_log GROUP BY service"
#   ./turso-query.sh "SELECT raw_json FROM usage_log WHERE service='zai' ORDER BY id DESC LIMIT 1"
#   ./turso-query.sh --json "SELECT * FROM usage_log LIMIT 5"
#
# Latest row per service — claude five_hour/seven_day usage + reset times (GMT+8):
#   NOTE: do NOT use bare `GROUP BY service` with non-aggregate columns; SQLite
#   then picks an arbitrary (oldest) row per group. Filter on MAX(id) instead.
#   ./turso-query.sh "SELECT service,
#     json_extract(raw_json,'\$.five_hour.used_percentage') AS pct_5h,
#     datetime(json_extract(raw_json,'\$.five_hour.resets_at'),'unixepoch','+8 hours') AS reset_5h,
#     json_extract(raw_json,'\$.seven_day.used_percentage') AS pct_7d,
#     datetime(json_extract(raw_json,'\$.seven_day.resets_at'),'unixepoch','+8 hours') AS reset_7d
#   FROM usage_log
#   WHERE id IN (SELECT MAX(id) FROM usage_log WHERE service LIKE 'claude-%' GROUP BY service)
#   ORDER BY service"
#
# Reads creds from .data/keys.env (TURSO_DB_URL, TURSO_AUTH_TOKEN).

set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/_lib.sh"

if [ -z "$TURSO_DB_URL" ] || [ -z "$TURSO_AUTH_TOKEN" ]; then
  echo "Error: TURSO_DB_URL / TURSO_AUTH_TOKEN missing in .data/keys.env" >&2
  exit 1
fi

JSON_OUT=0
if [ "$1" = "--json" ]; then
  JSON_OUT=1
  shift
fi

SQL="${1:-}"
if [ -z "$SQL" ]; then
  echo "Usage: $0 [--json] \"<SQL>\"" >&2
  exit 2
fi

TURSO_URL="$TURSO_DB_URL" TURSO_TOKEN="$TURSO_AUTH_TOKEN" \
SQL="$SQL" JSON_OUT="$JSON_OUT" python3 - <<'PY'
import json, os, sys, urllib.request, urllib.error
url = os.environ['TURSO_URL'].rstrip('/') + '/v2/pipeline'
body = {
    "requests": [
        {"type": "execute", "stmt": {"sql": os.environ['SQL']}},
        {"type": "close"},
    ]
}
req = urllib.request.Request(
    url,
    data=json.dumps(body).encode('utf-8'),
    headers={
        "Authorization": f"Bearer {os.environ['TURSO_TOKEN']}",
        "Content-Type": "application/json",
    },
)
try:
    with urllib.request.urlopen(req, timeout=15) as resp:
        data = json.loads(resp.read())
except urllib.error.HTTPError as e:
    sys.stderr.write(f"HTTP {e.code}: {e.read().decode('utf-8', 'replace')}\n")
    sys.exit(1)
except urllib.error.URLError as e:
    sys.stderr.write(f"Network error: {e}\n")
    sys.exit(1)

results = data.get("results", [])
if not results or results[0].get("type") != "ok":
    sys.stderr.write(json.dumps(data, indent=2) + "\n")
    sys.exit(1)

resp0 = results[0]["response"]["result"]
cols = [c["name"] for c in resp0.get("cols", [])]
rows = resp0.get("rows", [])

def cell(c):
    if c is None:
        return None
    t = c.get("type")
    v = c.get("value")
    if t == "integer":
        return int(v)
    if t == "float":
        return float(v)
    if t == "null":
        return None
    return v

decoded = [[cell(c) for c in r] for r in rows]

if os.environ.get("JSON_OUT") == "1":
    out = [dict(zip(cols, r)) for r in decoded]
    print(json.dumps(out, ensure_ascii=False, indent=2))
else:
    if cols:
        print("\t".join(cols))
        print("-" * 60)
    for r in decoded:
        print("\t".join("" if v is None else str(v) for v in r))
    affected = resp0.get("affected_row_count", 0)
    if affected:
        print(f"-- affected rows: {affected}")
PY
