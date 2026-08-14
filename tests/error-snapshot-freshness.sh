#!/bin/bash
# Regression: a failed refresh must preserve the timestamp of cached usage data.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-error-snapshot.XXXXXX)"
trap 'rm -rf "$TMP_ROOT"' EXIT

mkdir -p "$TMP_ROOT/.data"
cp "$SCRIPT_DIR/_lib.sh" "$TMP_ROOT/_lib.sh"

cat > "$TMP_ROOT/.data/sample.json" <<'JSON'
{
  "updated_at": "2026-07-18T04:07:11Z",
  "items": [{"label": "Weekly", "used_percentage": 10}]
}
JSON

(
  cd "$TMP_ROOT"
  source ./_lib.sh
  write_error_json .data/sample.json "temporary failure"
)

jq -e '
  .error == "temporary failure" and
  .updated_at == "2026-07-18T04:07:11Z" and
  (.last_attempt_at | type == "string") and
  .items[0].used_percentage == 10
' "$TMP_ROOT/.data/sample.json" >/dev/null

echo "error-snapshot-freshness.sh: passed"
