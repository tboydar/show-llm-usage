#!/bin/bash
# Fetch ArliAI subscription status via opencli browser automation.
# ArliAI is a flat monthly subscription (no per-token quota), so there is no
# usage percentage on the account page. We track the subscription as a
# countdown bar: the bar depletes as the renewal date approaches, then resets
# to 100% when it renews.
# Output: .data/arlai-usage.json
#
# Page: https://www.arliai.com/account?lang=en
#   CURRENT PLAN  EXPIRY DATE  RENEWAL DATE  PAYMENT PROVIDER
#   PRO           9/11/2026    9/9/2026     Paypal

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/arlai-usage.json"
SERVICE="arlai"
URL="https://www.arliai.com/account?lang=en"

# Serialize with the other opencli fetches over the shared automation window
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

FRONT_APP=$(osascript -e 'tell application "System Events" to get name of first application process whose frontmost is true' 2>/dev/null)

opencli_goto "$URL"
sleep 5

restore_focus() {
  [ -n "$FRONT_APP" ] && osascript -e "tell application \"$FRONT_APP\" to activate" >/dev/null 2>&1
}

JS_FILE=$(mktemp /tmp/arlai-extract.XXXXXX.js)
cat > "$JS_FILE" << 'JSEOF'
(() => {
  const t = document.body ? document.body.innerText : "";
  const lines = t.split("\n").map(s => s.trim()).filter(s => s.length);

  // The plan table renders as two tab-separated rows: a header starting with
  // "CURRENT PLAN" and the data row beneath it. Align columns by header index.
  const hdrIdx = lines.findIndex(l => l.includes("CURRENT PLAN"));
  let plan = null;
  let renewal = "";
  if (hdrIdx >= 0 && hdrIdx + 1 < lines.length) {
    const hdr = lines[hdrIdx].split("\t");
    const row = lines[hdrIdx + 1].split("\t");
    plan = row[0] || null;
    const ri = hdr.findIndex(h => /RENEWAL DATE/i.test(h));
    renewal = ri >= 0 ? row[ri] : "";
    // Fallback: pick the renewal date from the row by position (2nd date column).
    if (!renewal) {
      const dates = (lines[hdrIdx + 1].match(/\d{1,2}\/\d{1,2}\/\d{4}/g) || []);
      renewal = dates[1] || dates[0] || "";
    }
  }
  return JSON.stringify({ plan: plan, renewal: renewal, updated_at: new Date().toISOString() });
})()
JSEOF

JS_CODE=$(cat "$JS_FILE")
rm -f "$JS_FILE"

RESULT=$(oc_browser eval "$JS_CODE" 2>/dev/null)

if [ -z "$RESULT" ] || [ "$RESULT" = "null" ]; then
  msg="data extraction failed (not logged in, or page layout changed)"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  restore_focus
  exit 1
fi

# Convert to the generic Z.ai-style schema. The "usage" is the fraction of the
# monthly cycle already elapsed; remaining% = days-to-renewal / CYCLE * 100.
echo "$RESULT" | python3 -c "
import sys, json, re, datetime

d = json.load(sys.stdin)
export_file = '${EXPORT_FILE}'

plan = d.get('plan') or ''
renewal = (d.get('renewal') or '').strip()

tz = datetime.timezone(datetime.timedelta(hours=8))  # Asia/Taipei
now = datetime.datetime.now(tz)

# Parse M/D/YYYY (renewal date has no time → treat as local midnight).
m = re.search(r'(\d{1,2})/(\d{1,2})/(\d{4})', renewal)
if not m:
    print('No renewal date extracted', file=sys.stderr)
    sys.exit(2)
mo, day, yr = int(m.group(1)), int(m.group(2)), int(m.group(3))
renewal_dt = datetime.datetime(yr, mo, day, 0, 0, 0, tzinfo=tz)
renewal_ms = int(renewal_dt.timestamp() * 1000)

CYCLE_DAYS = 30.0  # monthly subscription
days_left = (renewal_dt - now).total_seconds() / 86400.0
remaining_pct = max(0, min(100, round(days_left / CYCLE_DAYS * 100)))
used = 100 - remaining_pct

out = {
    'plan': plan,
    'items': [
        {'label': 'Subscription', 'percentage_used': used, 'resets_at_epoch': renewal_ms}
    ],
    'updated_at': d.get('updated_at') or datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
}
with open(export_file, 'w') as f:
    json.dump(out, f, indent=2, ensure_ascii=False)

print(f\"  Subscription: {remaining_pct}% left  (renews {renewal})\")
"
process_rc=$?
if [ $process_rc -eq 2 ]; then
  msg="no renewal date extracted; keeping previous snapshot"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  restore_focus
  exit 1
fi
if [ $process_rc -ne 0 ]; then
  msg="data extraction failed (invalid browser result)"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  restore_focus
  exit 1
fi

log_to_sqlite "$SERVICE" "$EXPORT_FILE"
restore_focus
