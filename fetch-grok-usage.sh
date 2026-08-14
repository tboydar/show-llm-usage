#!/bin/bash
# Fetch Grok (SuperGrok) subscription usage via opencli browser automation.
# Scrapes the Settings -> Usage panel at https://grok.com/?_s=usage and reads the
# rendered "N% used · Resets <date>" subscription meter.
# Output: .data/grok-usage.json
#
# Why scrape instead of an API:
#   - The xAI Management API measures api.x.ai *spend* in USD (needs a separate
#     Management key + team_id), not the SuperGrok subscription quota.
#   - The `grok` CLI (Grok Build TUI) exposes no usage/quota subcommand.
#   - The logged-in web UI is the only source of the consumer subscription meter.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/grok-usage.json"
SERVICE="grok"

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

# The Usage data only exists in the DOM while the Settings->Usage modal is open.
# The ?_s=usage deep-link opens it, but only when the SPA actually processes a
# navigation. Bounce through grok.com/ first so a re-run that is already sitting
# on the usage URL still re-triggers the modal.
opencli_goto "https://grok.com/"
opencli_goto "https://grok.com/?_s=usage"
oc_browser wait selector '#dialog-portal [role="dialog"]' --timeout 15000 >/dev/null 2>&1 || true
sleep 1

JS_FILE=$(mktemp /tmp/grok-extract.XXXXXX.js)
cat > "$JS_FILE" << 'JSEOF'
(() => {
  const t = document.body ? document.body.innerText : "";
  const lines = t.split("\n").map(s => s.trim());
  // Plan name, e.g. "SuperGrok Heavy" from English or localized credits text.
  // The "no usage yet" state has no "Free credits with ..." row, so also pull
  // the plan from the "Start using the credits included with your <Plan>
  // subscription" line.
  let plan = null;
  const pm =
    t.match(/Free credits with ([^\n]+)/i) ||
    t.match(/隨\s*([^\n]+?)\s*附贈免費點數/) ||
    t.match(/included with your\s+(.+?)\s+subscription/i) ||
    t.match(/開始使用您的\s*(.+?)\s*訂閱所包含的點數/);
  if (pm) plan = pm[1].trim();
  if (!plan) {
    const wm = t.match(/(?:Weekly|每週)\s+(.+?)\s*(?:limit|限制)/i);
    if (wm) plan = wm[1].trim();
  }
  const usageHeaderRe = /^(Usage|Subscription usage|使用情況)$/i;
  const usedLineRe = /^(?:used|已使用)$/i;
  const resetLineRe = /^(?:Resets|重設於)/i;
  const normalizeLabel = (label) => label
    .replace(/^Free credits with .+$/i, "Free credits")
    .replace(/^隨\s*.+?\s*附贈免費點數$/, "Free credits")
    .replace(/^Weekly\s+.+?\s+limit$/i, "Weekly")
    .replace(/^每週\s*.+?\s*限制$/, "Weekly");
  const items = [];
  const pushItem = (item) => {
    const key = `${item.label}|${item.used_percentage}|${item.resets_info || ""}`;
    if (!items.some(existing => `${existing.label}|${existing.used_percentage}|${existing.resets_info || ""}` === key)) {
      items.push(item);
    }
  };

  // number-flow-react keeps the visible percentage in aria-label/shadow DOM,
  // so current Grok pages no longer expose "0%" through body.innerText.
  if (typeof document.querySelectorAll === "function") {
    for (const heading of document.querySelectorAll("h3")) {
      const headingText = (heading.innerText || "").trim();
      if (!/^(?:Weekly\s+.+?\s+limit|每週\s*.+?\s*限制)$/i.test(headingText)) continue;
      let card = heading;
      let meter = null;
      for (let depth = 0; card && depth < 5; depth++, card = card.parentElement) {
        meter = card.querySelector?.('number-flow-react[aria-label$="%"], [role="img"][aria-label$="%"]');
        if (meter) break;
      }
      if (!card || !meter) continue;
      const pctMatch = (meter.getAttribute("aria-label") || "").match(/(\d+(?:\.\d+)?)%/);
      if (!pctMatch) continue;
      const cardText = card.innerText || "";
      const resetMatch = cardText.match(/((?:Resets|重設於)\s*[^\n]+)/i);
      pushItem({
        label: normalizeLabel(headingText),
        used_percentage: Math.round(Number(pctMatch[1])),
        resets_info: resetMatch ? resetMatch[1].trim() : "",
      });
    }
  }
  const labelBefore = (index) => {
    for (let j = index - 1; j >= 0; j--) {
      const p = lines[j];
      if (
        p &&
        !usageHeaderRe.test(p) &&
        !/^(\d+)%$/.test(p) &&
        !usedLineRe.test(p) &&
        !resetLineRe.test(p)
      ) {
        return normalizeLabel(p);
      }
    }
    return "Credits";
  };
  // Each "N% used · Resets <when>" / "N% 已使用 · 重設於 <when>"
  // item becomes one quota row. Grok also renders the same data split across
  // adjacent lines: label, "N%", "已使用", "重設於...".
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i].match(/(\d+)%\s*(?:used|已使用)(?:\s*[·\-]\s*(?:Resets|重設於)\s*(.+))?/i);
    if (m) {
      pushItem({ label: labelBefore(i), used_percentage: parseInt(m[1]), resets_info: m[2] ? ("Resets " + m[2].trim()) : "" });
      continue;
    }
    const split = lines[i].match(/^(\d+)%$/);
    if (split && usedLineRe.test(lines[i + 1] || "")) {
      const resetLine = resetLineRe.test(lines[i + 2] || "") ? lines[i + 2].trim() : "";
      pushItem({ label: labelBefore(i), used_percentage: parseInt(split[1]), resets_info: resetLine });
    }
  }
  // Fresh cycle / no usage yet: the page shows "No usage yet" / "尚無用量" with
  // no percentage meter. Synthesize a 0%-used item so we overwrite the previous
  // cycle's stale snapshot instead of preserving it as if the fetch failed.
  if (items.length === 0 && /尚無用量|no usage yet|no usage/i.test(t)) {
    pushItem({ label: "Free credits", used_percentage: 0, resets_info: "" });
  }
  return JSON.stringify({ plan: plan, items: items, updated_at: new Date().toISOString() });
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
  exit 1
fi

echo "$RESULT" | python3 -c "
import sys, json, os
d = json.load(sys.stdin)
export_file = '${EXPORT_FILE}'
if not d.get('items'):
    print('No data extracted, keeping existing file', file=sys.stderr)
    sys.exit(2)
d.pop('error', None)
with open(export_file, 'w') as f:
    json.dump(d, f, indent=2, ensure_ascii=False)
for item in d.get('items', []):
    remaining = 100 - item.get('used_percentage', 0)
    print(f\"  {item['label']}: {remaining}% left  {item.get('resets_info','')}\")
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
