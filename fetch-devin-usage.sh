#!/bin/bash
# Fetch Devin (app.devin.ai) organization usage via opencli network capture.
# Requires: opencli + Browser Bridge extension connected and signed in.
#
# Usage: ./fetch-devin-usage.sh
# Output: .data/devin-usage.json

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/devin-usage.json"
SERVICE="devin"

# Serialize with other opencli fetches over the shared automation window
opencli_lock_or_error "$SERVICE" "$EXPORT_FILE" || exit 1

# Check opencli connectivity
retry_opencli 2
_rc=$?
if [ $_rc -ne 0 ]; then
  msg=$(opencli_error_msg $_rc)
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

# Save frontmost app to restore focus later (only matters for first-time window open)
FRONT_APP=$(osascript -e 'tell application "System Events" to get name of first application process whose frontmost is true' 2>/dev/null)

# app.devin.ai/settings/usage loads the current org's usage and fires the APIs we need
opencli_goto "https://app.devin.ai/settings/usage"
sleep 6

# Python parser writes the JSON file or exits non-zero with a message on stderr.
# On failure the shell layer calls write_error_json to preserve prior usage data
# (matching the convention used by fetch-codex-usage.sh / fetch-kimi-usage.sh).
# Capture stderr while preserving the exit code (no `|| true`).
ERR_MSG=$(python3 - "$EXPORT_FILE" << 'PY' 2>&1 1>/dev/null
from datetime import datetime, timezone
import json
import os
import subprocess
import sys

export_file = sys.argv[1]
session = os.environ.get('OPENCLI_SESSION', 'default')

def to_epoch_ms(iso):
    if not iso:
        return 0
    return int(datetime.fromisoformat(iso).timestamp() * 1000)

def now_iso_ms():
    # Match JS new Date().toISOString(): 3-digit milliseconds, trailing Z.
    return datetime.now(timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')

def opencli_json(args):
    cmd = ['opencli', 'browser', session] + args
    out = subprocess.check_output(cmd, text=True, timeout=30)
    # opencli appends an "Update available" notice after the JSON; grab the
    # outermost JSON object directly so future notice text cannot break parsing.
    start = out.find('{')
    end = out.rfind('}')
    if start < 0 or end < 0 or end < start:
        raise RuntimeError('opencli returned no JSON object')
    return json.loads(out[start:end + 1])

def body_of(key):
    return opencli_json(['network', '--detail', key])['body']

try:
    # --since 30s avoids reusing stale entries from a previous fetch in the
    # same browser session (the network buffer accumulates across navigations).
    network = opencli_json(['network', '--since', '30s'])
    quota_key = None
    sub_key = None
    for entry in network.get('entries', []):
        url = entry.get('url', '')
        # Overwrite so the LAST match wins — entries are chronological and a
        # page may fire the same endpoint twice (e.g. after a tab switch).
        if '/billing/quota/usage' in url:
            quota_key = entry['key']
        if url == 'https://app.devin.ai/api/billing/subscription':
            sub_key = entry['key']

    if not quota_key or not sub_key:
        raise RuntimeError('required API calls not found in network capture (page may not have loaded)')

    quota = body_of(quota_key)
    sub = body_of(sub_key)

    items = []
    if not quota.get('hide_daily_quota'):
        items.append({
            'label': 'Daily',
            'percentage_used': max(0, min(100, quota.get('daily_percentage', 0) or 0)),
            'resets_at_epoch': to_epoch_ms(quota.get('daily_reset_at')),
        })
    items.append({
        'label': 'Weekly',
        'percentage_used': max(0, min(100, quota.get('weekly_percentage', 0) or 0)),
        'resets_at_epoch': to_epoch_ms(quota.get('weekly_reset_at')),
    })

    data = {
        'plan': sub.get('slug') or 'unknown',
        'items': items,
        'updated_at': now_iso_ms(),
        'source': 'devin-network',
    }

    with open(export_file, 'w', encoding='utf-8') as f:
        json.dump(data, f, indent=2, ensure_ascii=False)

    # stdout is discarded by the shell wrapper; diagnostics go to stderr only
    # when the script is run by hand.
    print(f"source={data['source']} plan={data['plan']}", file=sys.stderr)
    for item in items:
        rem = max(0, 100 - item['percentage_used'])
        print(f"  {item['label']}: {item['percentage_used']}% used  {rem}% left", file=sys.stderr)
except Exception as e:
    # Only the error message reaches the shell wrapper via stderr.
    print(str(e), file=sys.stderr)
    sys.exit(1)
PY
)
rc=$?

if [ $rc -ne 0 ]; then
  msg="devin fetch failed: ${ERR_MSG:-unknown error}"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  [ -n "$FRONT_APP" ] && osascript -e "tell application \"$FRONT_APP\" to activate" >/dev/null 2>&1
  exit 1
fi

# Surface stderr diagnostics from a successful run when run interactively.
[ -n "$ERR_MSG" ] && echo "$ERR_MSG" >&2

log_to_sqlite "$SERVICE" "$EXPORT_FILE"

# Keep automation window open for reuse by next fetch
[ -n "$FRONT_APP" ] && osascript -e "tell application \"$FRONT_APP\" to activate" >/dev/null 2>&1
