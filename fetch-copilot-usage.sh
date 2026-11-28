#!/bin/bash
# Fetch GitHub Copilot AI credit / premium request usage via opencli browser automation
# Requires: opencli + Browser Bridge extension connected
#
# Usage: ./fetch-copilot-usage.sh
# Output: .data/copilot-usage.json

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/copilot-usage.json"
SERVICE="copilot"

# Serialize with other opencli fetches so they don't fight over the automation window
opencli_lock_or_error "$SERVICE" "$EXPORT_FILE" || exit 1

# Check opencli connectivity (with brief retry on transient disconnects)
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

# Navigate to AI usage page (reuses existing automation window)
opencli_goto "https://github.com/settings/billing/ai_usage"
if ! oc_browser wait selector '[data-testid="credit-usage-card"]' --timeout 15000 >/dev/null 2>&1; then
  msg="usage card did not load"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

# Extract usage data via JS
JS_FILE=$(mktemp /tmp/copilot-extract.XXXXXX.js)
cat > "$JS_FILE" << 'JSEOF'
(() => {
const text = document.body.innerText || '';
const card = document.querySelector('[data-testid="credit-usage-card"]');
const scope = card ? card.innerText : text;

function toNumber(raw) {
  if (raw == null) return null;
  const num = Number(String(raw).replace(/,/g, ''));
  return Number.isFinite(num) ? num : null;
}

function normalizeLabel(raw) {
  const s = String(raw || '').trim();
  if (!s) return null;
  if (/premium request/i.test(s)) return 'Premium';
  if (/ai credits/i.test(s)) return 'AI Credits';
  if (s.length > 60) return null;
  return s;
}

function pickLabelBefore(lines, idx) {
  for (let i = idx - 1; i >= 0; i--) {
    const s = (lines[i] || '').trim();
    if (!s) continue;
    if (s.length > 2 && s.length <= 60) return s;
  }
  return null;
}

function toUsageItems(found) {
  const out = [];
  const seen = new Set();
  for (const f of found) {
    const used = toNumber(f.used);
    const total = toNumber(f.total);
    const usedPct = used != null && total != null && total > 0
      ? Math.round((used / total) * 100)
      : null;
    const item = {
      label: normalizeLabel(f.label) || 'Premium 月用量',
      used: used,
      total: total,
      used_percentage: usedPct,
      remaining: used != null && total != null ? (total - used) : null,
      reset_days: toNumber(f.resetDays),
      reset_label: f.resetLabel || null,
    };
    const key = item.label + '|' + (item.used ?? '') + '|' + (item.total ?? '');
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(item);
  }
  return out;
}

const found = [];

// Parse 'X / Y AI credits' (new format as of Jun 2026). GitHub renders
// the current value and '/ total' on separate lines, so match the card as a whole.
const creditsMatch = scope.match(/(\d[\d,]*)\s*\/\s*(\d[\d,]*)\s*AI credits/i);
if (creditsMatch) {
  found.push({
    used: creditsMatch[1],
    total: creditsMatch[2],
    label: 'Premium',
  });
}

// Parse legacy form: 'X of Y included'
const includedRe = /(\d[\d,]*)\s+of\s+(\d[\d,]*)\s+included/i;
let m;
while ((m = includedRe.exec(scope)) !== null) {
  const used = m[1];
  const total = m[2];
  const beforeIdx = scope.slice(0, m.index).split(/\n/).length - 1;
  const label = pickLabelBefore(scope.slice(0, m.index).split(/\n/), beforeIdx + 1);
  found.push({ used, total, label });
}

// Parse reset info 'Resets in N days on DATE'
const resetMatch = scope.match(/Resets in (\d+) days? on (.+?)(?:\.|$)/im);
const resetDays = resetMatch ? toNumber(resetMatch[1]) : null;
const resetDate = resetMatch ? resetMatch[2].trim() : null;
for (const f of found) {
  f.resetDays = resetDays;
  f.resetLabel = resetDate;
}

// Parse additional billed cost from table
const billedMatch = text.match(/\$([\d.]+)\s*\/\s*\$0\.00 budget/i);
const billedCost = billedMatch ? parseFloat(billedMatch[1]) : 0;

const items = toUsageItems(found);
const primary = items[0] || {};

return JSON.stringify({
  used: primary.used != null ? primary.used : null,
  total: primary.total != null ? primary.total : null,
  remaining: primary.remaining != null ? primary.remaining : null,
  used_percentage: primary.used_percentage != null ? primary.used_percentage : null,
  billed_cost: billedCost,
  reset_days: resetDays,
  reset_date: resetDate,
  items: items,
  updated_at: new Date().toISOString()
});
})()
JSEOF

JS_CODE=$(cat "$JS_FILE")
rm -f "$JS_FILE"
RESULT=$(oc_browser eval "$JS_CODE" 2>/dev/null)

if [ -z "$RESULT" ] || [ "$RESULT" = "null" ]; then
  msg="data extraction failed (page layout may have changed)"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

echo "$RESULT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
if not isinstance(d.get('used'), (int, float)) or not isinstance(d.get('total'), (int, float)) or not d.get('items'):
    sys.exit(2)
d.pop('error', None)
json.dump(d, open('$EXPORT_FILE', 'w'), indent=2)
print(f\"Copilot: {d.get('used')}/{d.get('total')} PRU used ({d.get('used_percentage')}%), resets in {d.get('reset_days')} days\")
"
process_rc=$?
if [ $process_rc -eq 2 ]; then
  msg="no usage items extracted; keeping previous snapshot"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi
if [ $process_rc -ne 0 ]; then
  msg="data extraction failed (invalid browser result)"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

log_to_sqlite "$SERVICE" "$EXPORT_FILE"

# Keep automation window open for reuse by next fetch (no more window-pop churn).
[ -n "$FRONT_APP" ] && osascript -e "tell application \"$FRONT_APP\" to activate" >/dev/null 2>&1
