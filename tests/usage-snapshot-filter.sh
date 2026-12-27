#!/bin/bash
# Regression test: public dashboard queries must ignore failed/error snapshots.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# The dashboard is a separate checkout that is not part of this repository.
if [ ! -f "${SCRIPT_DIR}/dar-llm-usage/src/lib/services.ts" ] || \
   [ ! -f "${SCRIPT_DIR}/dar-llm-usage/src/pages/api/usage-history.ts" ]; then
  echo "SKIP: dar-llm-usage dashboard is not present in this checkout"
  exit 0
fi

fail() { echo "FAIL: $1" >&2; exit 1; }

grep -F "json_extract(raw_json, '\$.error') IS NULL" \
  "${SCRIPT_DIR}/dar-llm-usage/src/lib/services.ts" >/dev/null \
  || fail "loadUsageSnapshot must filter top-level error snapshots"

grep -F "json_valid(raw_json) = 1" \
  "${SCRIPT_DIR}/dar-llm-usage/src/lib/services.ts" >/dev/null \
  || fail "loadUsageSnapshot must ignore malformed raw_json snapshots"

grep -F "json_extract(raw_json, '\$.error') IS NULL" \
  "${SCRIPT_DIR}/dar-llm-usage/src/pages/api/usage-history.ts" >/dev/null \
  || fail "usage-history must filter top-level error snapshots"

grep -F "json_valid(raw_json) = 1" \
  "${SCRIPT_DIR}/dar-llm-usage/src/pages/api/usage-history.ts" >/dev/null \
  || fail "usage-history must ignore malformed raw_json snapshots"

TMP_DB="$(mktemp /tmp/usage-snapshot-filter.XXXXXX.db)"
cleanup() { rm -f "$TMP_DB"; }
trap cleanup EXIT

sqlite3 "$TMP_DB" <<'SQL'
CREATE TABLE usage_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  service TEXT NOT NULL,
  raw_json TEXT NOT NULL,
  fetched_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ','now')),
  host TEXT
);

INSERT INTO usage_log(service, raw_json, fetched_at)
VALUES ('grok', '{"items":[{"used_percentage":2}]}', '2026-06-27T04:01:33Z');

INSERT INTO usage_log(service, raw_json, fetched_at)
VALUES (
  'grok',
  '{"error":"opencli automation window busy; fetch skipped","items":[{"used_percentage":2}]}',
  '2026-06-27T04:34:01Z'
);

INSERT INTO usage_log(service, raw_json, fetched_at)
VALUES ('grok', '', '2026-06-27T04:50:00Z');
SQL

selected=$(
  sqlite3 "$TMP_DB" <<'SQL'
SELECT u.fetched_at
FROM usage_log u
JOIN (
  SELECT service, MAX(id) AS max_id
  FROM usage_log
  WHERE json_valid(raw_json) = 1
    AND json_extract(raw_json, '$.error') IS NULL
  GROUP BY service
) latest ON latest.service = u.service AND latest.max_id = u.id;
SQL
)

[ "$selected" = "2026-06-27T04:01:33Z" ] \
  || fail "latest valid snapshot should win over newer error snapshot"

history_count=$(
  sqlite3 "$TMP_DB" <<'SQL'
WITH bucketed AS (
  SELECT service, (unixepoch(fetched_at) / 3600) AS bucket, MAX(id) AS max_id
  FROM usage_log
  WHERE fetched_at >= '2026-06-27T00:00:00Z'
    AND fetched_at <= '2026-06-28T00:00:00Z'
    AND json_valid(raw_json) = 1
    AND json_extract(raw_json, '$.error') IS NULL
  GROUP BY service, bucket
)
SELECT COUNT(*)
FROM usage_log u
JOIN bucketed b ON b.max_id = u.id;
SQL
)

[ "$history_count" = "1" ] || fail "history query should ignore error snapshots"

echo "usage-snapshot-filter.sh: passed"
