#!/bin/bash
# Fetch Amp (Sourcegraph) subscription usage via opencli browser automation.
# Scrapes ampcode.com/settings: plan name + Agent/Orb "% remaining" meters,
# shared reset date, and credit balance.
# Output: .data/amp-usage.json
#
# Why scrape instead of an API:
#   - Amp exposes no public usage/quota API; the meters live only in the
#     logged-in /settings page. Credits/balance likewise.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/amp-usage.json"
SERVICE="amp"
URL="https://ampcode.com/settings"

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

JS_FILE=$(mktemp /tmp/amp-extract.XXXXXX.js)
cat > "$JS_FILE" << 'JSEOF'
(() => {
  const t = document.body ? document.body.innerText : "";
  const lines = t.split("\n").map(s => s.trim()).filter(s => s.length);
  const idx = (label) => lines.indexOf(label);

  // Plan: line right after the "Subscription" heading (e.g. "Megawatt").
  let plan = null;
  const si = idx("Subscription");
  if (si >= 0 && si + 1 < lines.length) plan = lines[si + 1];

  // A meter is a heading ("Agent Usage"/"Orb Usage") followed within a few
  // lines by an "N%" row, then the word "remaining".
  const meterPct = (label) => {
    const i = idx(label);
    if (i < 0) return null;
    for (let j = i + 1; j < Math.min(i + 5, lines.length); j++) {
      const m = lines[j].match(/^(\d+(?:\.\d+)?)%$/);
      if (m) return Number(m[1]);
    }
    return null;
  };
  const agentRem = meterPct("Agent Usage");
  const orbRem = meterPct("Orb Usage");

  // Shared reset line: "Agent and orb usage resets <date>".
  let resetStr = "";
  const rm = t.match(/usage\s+resets\s+([^\n]+)/i);
  if (rm) resetStr = rm[1].trim();

  // Credit balance: the "$X" line right after "Add Credits & Billing".
  let balance = "";
  const bi = idx("Add Credits & Billing");
  if (bi >= 0 && bi + 1 < lines.length && /^\$/.test(lines[bi + 1])) balance = lines[bi + 1];

  return JSON.stringify({
    plan: plan,
    agent_remaining: agentRem,
    orb_remaining: orbRem,
    reset_str: resetStr,
    balance: balance,
    updated_at: new Date().toISOString()
  });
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

# Convert to the generic Z.ai-style schema (percentage_used + resets_at_epoch ms)
# that parseGenericItems() understands.
echo "$RESULT" | python3 -c "
import sys, json, re, datetime, calendar

d = json.load(sys.stdin)
export_file = '${EXPORT_FILE}'

# Amp dashboard renders times in the viewer's local timezone (Asia/Taipei, GMT+8).
tz = datetime.timezone(datetime.timedelta(hours=8))
months = {name.lower(): i for i, name in enumerate(calendar.month_abbr) if name}

reset_epoch_ms = 0
rs = (d.get('reset_str') or '').strip()
# 'Sep 10, 2026, 8:31 AM'  or  'Sep 10, 2026'
m = re.search(r'([A-Za-z]{3,9})\.?\s+(\d{1,2}),?\s*(\d{4})(?:,?\s*(\d{1,2}):(\d{2})\s*(AM|PM))?', rs)
if m:
    mon = months.get(m.group(1).lower()[:3])
    if mon:
        day = int(m.group(2)); yr = int(m.group(3))
        hh = int(m.group(4)) if m.group(4) else 0
        mm = int(m.group(5)) if m.group(5) else 0
        ap = (m.group(6) or '').upper()
        if ap == 'PM' and hh != 12: hh += 12
        if ap == 'AM' and hh == 12: hh = 0
        try:
            dt = datetime.datetime(yr, mon, day, hh, mm, 0, tzinfo=tz)
            reset_epoch_ms = int(dt.timestamp() * 1000)
        except Exception:
            pass

def item(label, remaining):
    if remaining is None: return None
    used = max(0, min(100, round(100 - remaining)))
    return {'label': label, 'percentage_used': used, 'resets_at_epoch': reset_epoch_ms}

items = []
for label, key in (('Agent', 'agent_remaining'), ('Orb', 'orb_remaining')):
    it = item(label, d.get(key))
    if it: items.append(it)

if not items:
    print('No usage meters extracted', file=sys.stderr)
    sys.exit(2)

plan = d.get('plan') or ''
bal = d.get('balance') or ''
if bal:
    plan = (plan + ' · ' + bal).strip(' · ')

out = {
    'plan': plan,
    'items': items,
    'updated_at': d.get('updated_at') or datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
}
with open(export_file, 'w') as f:
    json.dump(out, f, indent=2, ensure_ascii=False)

for it in items:
    rem = 100 - it['percentage_used']
    print(f\"  {it['label']}: {rem}% left\")
"
process_rc=$?
if [ $process_rc -eq 2 ]; then
  msg="no usage meters extracted; keeping previous snapshot"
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
