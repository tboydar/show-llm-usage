#!/bin/bash
# Unit test for usage logging gate: failed/empty snapshots must not reach DB.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-log-gate.XXXXXX)"
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

_LIB_DB="${TMP_ROOT}/usage-history.db"
unset TURSO_DB_URL TURSO_AUTH_TOKEN

count_rows() {
  if [ ! -f "$_LIB_DB" ]; then
    printf '0'
    return
  fi
  sqlite3 "$_LIB_DB" "SELECT COUNT(*) FROM usage_log;"
}

fail() { echo "FAIL: $1" >&2; exit 1; }

cat > "${TMP_ROOT}/error-with-old-items.json" <<'JSON'
{
  "error": "opencli automation window busy; fetch skipped",
  "items": [
    { "label": "5h", "used_percentage": 7 }
  ]
}
JSON

log_to_sqlite "opencode" "${TMP_ROOT}/error-with-old-items.json"
[ "$(count_rows)" = "0" ] || fail "error snapshot should not be logged"

cat > "${TMP_ROOT}/empty-items.json" <<'JSON'
{
  "items": []
}
JSON

log_to_sqlite "gemini" "${TMP_ROOT}/empty-items.json"
[ "$(count_rows)" = "0" ] || fail "empty items snapshot should not be logged"

cat > "${TMP_ROOT}/null-scalars.json" <<'JSON'
{
  "used": null,
  "total": null,
  "used_percentage": null,
  "billed_cost": 0
}
JSON

log_to_sqlite "copilot" "${TMP_ROOT}/null-scalars.json"
[ "$(count_rows)" = "0" ] || fail "null scalar snapshot should not be logged"

cat > "${TMP_ROOT}/valid-zero-usage.json" <<'JSON'
{
  "items": [
    { "label": "Weekly", "used_percentage": 0 }
  ]
}
JSON

log_to_sqlite "ollama" "${TMP_ROOT}/valid-zero-usage.json"
[ "$(count_rows)" = "1" ] || fail "valid zero-usage snapshot should be logged"

cat > "${TMP_ROOT}/valid-claude.json" <<'JSON'
{
  "plan": "max",
  "five_hour": { "used_percentage": 0 }
}
JSON

log_to_sqlite "claude-max" "${TMP_ROOT}/valid-claude.json"
[ "$(count_rows)" = "2" ] || fail "valid claude snapshot should be logged"

echo "usage-log-gate.sh: passed"
