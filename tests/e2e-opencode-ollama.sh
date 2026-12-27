#!/bin/bash
# End-to-end test: run the real opencode + ollama fetch scripts and verify
# they produce valid usage JSON. Depends on a live opencli browser session;
# skips when the browser is disconnected or a workspace is not configured.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# Offline runs (CI, or `run-all.sh --offline`) must never touch live data.
if [ "${SHOW_LLM_USAGE_OFFLINE:-0}" = "1" ]; then
  echo "SKIP: live browser e2e disabled by SHOW_LLM_USAGE_OFFLINE=1"
  exit 0
fi

# Skip cleanly when the browser automation stack is unavailable — this test
# cannot run in CI or on a machine without the Browser Bridge extension.
if ! opencli doctor 2>&1 | grep -q "Extension: connected"; then
  echo "SKIP: opencli extension not connected — e2e needs a live browser"
  exit 0
fi

assert_valid() {
  local service="$1"
  local file="${SCRIPT_DIR}/.data/${service}-usage.json"
  [ -s "$file" ] || { echo "FAIL: $file missing or empty" >&2; exit 1; }
  python3 - "$file" "$service" <<'PY'
import json, sys
path, service = sys.argv[1], sys.argv[2]
with open(path) as f:
    d = json.load(f)  # raises -> non-zero exit if not valid JSON
if d.get("error"):
    sys.exit(f"FAIL: {service} has error: {d['error']}")
items = d.get("items")
if not isinstance(items, list) or not items:
    sys.exit(f"FAIL: {service} items empty: {items}")
for it in items:
    pct = it.get("used_percentage")
    if not isinstance(pct, int) or not (0 <= pct <= 100):
        sys.exit(f"FAIL: {service} bad used_percentage: {it}")
    if not it.get("label"):
        sys.exit(f"FAIL: {service} missing label: {it}")
print(f"  {service}: {len(items)} items OK")
PY
}

# Inspect configuration in a subshell so keys do not leak into the test process.
if (source "${SCRIPT_DIR}/_lib.sh" && [ -n "${OPENCODE_WORKSPACE_URL:-}" ]); then
  echo "running fetch-opencode-usage.sh ..."
  bash "${SCRIPT_DIR}/fetch-opencode-usage.sh"
  assert_valid opencode
else
  echo "SKIP: OpenCode workspace not configured"
fi
echo "running fetch-ollama-usage.sh ..."
bash "${SCRIPT_DIR}/fetch-ollama-usage.sh"

assert_valid ollama

echo "e2e-opencode-ollama.sh: passed"
