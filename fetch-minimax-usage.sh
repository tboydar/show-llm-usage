#!/bin/bash
# Fetch MiniMax Token Plan usage via `mmx quota show` (MiniMax CLI).
# Reference: https://github.com/MiniMax-AI/cli
# Output: .data/minimax-usage.json

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/minimax-usage.json"
SERVICE="minimax"

# Locate mmx binary (PATH may be minimal when launched from launchd)
MMX_BIN="$(command -v mmx 2>/dev/null)"
[ -z "$MMX_BIN" ] && [ -x "/opt/homebrew/bin/mmx" ] && MMX_BIN="/opt/homebrew/bin/mmx"
[ -z "$MMX_BIN" ] && [ -x "/usr/local/bin/mmx" ] && MMX_BIN="/usr/local/bin/mmx"

if [ -z "$MMX_BIN" ]; then
  msg="mmx CLI not found (install: https://github.com/MiniMax-AI/cli)"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

RESPONSE=$("$MMX_BIN" quota show --output json --non-interactive --no-color --quiet 2>&1)
MMX_EXIT=$?

# Prefer structured error message from JSON even when exit != 0
_mmx_msg=$(echo "$RESPONSE" | python3 -c '
import sys, json
raw = sys.stdin.read().strip()
if not raw:
    raise SystemExit(0)
try:
    d = json.loads(raw)
except Exception:
    print(raw.splitlines()[0][:80] if raw else "")
    raise SystemExit(0)
err = d.get("error")
if isinstance(err, dict):
    print((err.get("message") or err.get("code") or str(err))[:120])
elif err:
    print(str(err)[:120])
elif d.get("base_resp", {}).get("status_code", 0) not in (0, None):
    print(str(d.get("base_resp"))[:120])
' 2>/dev/null)

if [ $MMX_EXIT -ne 0 ] || [ -z "$RESPONSE" ]; then
  msg="${_mmx_msg:-mmx quota show failed (exit $MMX_EXIT)}"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

# mmx sometimes exits 0 with {"error":{...}} or empty model_remains
if [ -n "$_mmx_msg" ]; then
  echo "Error: $_mmx_msg" >&2
  write_error_json "$EXPORT_FILE" "$_mmx_msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

echo "$RESPONSE" | EXPORT_FILE="$EXPORT_FILE" python3 -c "
import sys, json, os, datetime

try:
    d = json.load(sys.stdin)
except json.JSONDecodeError as e:
    print(f'Error: invalid JSON from mmx: {e}', file=sys.stderr)
    sys.exit(1)

if d.get('base_resp', {}).get('status_code', 0) != 0:
    print(f'Error: {d.get(\"base_resp\", {})}', file=sys.stderr)
    sys.exit(1)

models = d.get('model_remains', [])
if not models:
    print('Error: no model_remains in mmx response', file=sys.stderr)
    sys.exit(1)
result = {'items': [], 'updated_at': datetime.datetime.utcnow().strftime('%Y-%m-%dT%H:%M:%SZ')}

for m in models:
    name = m.get('model_name', '?')
    total = m.get('current_interval_total_count', 0)
    used = m.get('current_interval_usage_count', 0)
    remains_sec = m.get('remains_time', 0) // 1000

    weekly_total = m.get('current_weekly_total_count', 0)
    weekly_used = m.get('current_weekly_usage_count', 0)
    weekly_remains_sec = m.get('weekly_remains_time', 0) // 1000

    # Authoritative quota signal: *_remaining_percent (0-100) from mmx CLI.
    # count fields (usage_count == total_count) are unreliable for pct calc.
    irp = m.get('current_interval_remaining_percent')
    pct_used = (100 - irp) if irp is not None else (round(used / total * 100) if total > 0 else 0)

    wrp = m.get('current_weekly_remaining_percent')
    weekly_pct_used = (100 - wrp) if wrp is not None else (round(weekly_used / weekly_total * 100) if weekly_total > 0 else 0)

    item = {
        'label': name,
        'used': used,
        'total': total,
        'pct_used': pct_used,
        'resets_sec': remains_sec,
        'weekly_used': weekly_used,
        'weekly_total': weekly_total,
        'weekly_pct_used': weekly_pct_used,
        'weekly_resets_sec': weekly_remains_sec,
    }
    result['items'].append(item)

with open(os.environ['EXPORT_FILE'], 'w') as f:
    json.dump(result, f, indent=2, ensure_ascii=False)

# Show main model (M*) summary
main = [i for i in result['items'] if 'M*' in i['label'] or 'M2' in i['label']]
if main:
    m = main[0]
    h = m['resets_sec'] // 3600
    mins = (m['resets_sec'] % 3600) // 60
    print(f\"  {m['label']}: {m['used']}/{m['total']} used ({m['pct_used']}%)  resets {h}h{mins}m\")
"
PY_EXIT=$?

if [ $PY_EXIT -ne 0 ]; then
  msg="parse failed (mmx output malformed)"
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

log_to_sqlite "$SERVICE" "$EXPORT_FILE"
