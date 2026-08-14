#!/bin/bash
# Fetch Kimi Code usage via opencli browser automation
# Scrapes https://www.kimi.com/code/console
# Output: .data/kimi-usage.json

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/kimi-usage.json"
SERVICE="kimi"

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

# Navigate to Kimi console (reuses existing automation window)
opencli_goto "https://www.kimi.com/code/console"
sleep 4

JS_FILE=$(mktemp /tmp/kimi-extract.XXXXXX.js)
cat > "$JS_FILE" << 'JSEOF'
(() => {
  const text = document.body.innerText;
  const lines = text
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line.length > 0);

  const windows = [];
  const usedPctRegex = /(\d+(?:\.\d+)?)\s*%/;

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const lower = line.toLowerCase();
    if (!(lower.includes('重置') || lower.includes('reset'))) continue;

    let usedLine = '';
    let usedIdx = -1;
    for (let j = 1; j <= 3; j++) {
      const cand = lines[i - j] || '';
      if (usedPctRegex.test(cand)) { usedLine = cand; usedIdx = i - j; break; }
    }
    if (!usedLine) {
      const sameLineMatch = line.match(usedPctRegex);
      if (sameLineMatch) { usedLine = line; usedIdx = i; }
    }

    const m = usedLine.match(usedPctRegex);
    if (!m) continue;

    const usedPct = Number(m[1]);
    if (!Number.isFinite(usedPct) || usedPct < 0 || usedPct > 100) continue;

    // Each quota renders as three lines: heading / "NN%" / "…後重置".
    // Walk up from the percentage and take the first line that is neither a
    // percentage nor another reset string — that heading is the real label
    // ("本週用量", "頻率限制明細"). Anchoring on i-1 picks up the percentage
    // itself, which is how labels used to come out as "56%".
    const isNoise = (s) => usedPctRegex.test(s) || /重置|reset/i.test(s);
    let label = 'unknown';
    for (let j = usedIdx - 1; j >= 0 && j >= usedIdx - 3; j--) {
      const cand = (lines[j] || '').trim();
      if (!cand || isNoise(cand)) continue;
      label = cand;
      break;
    }

    windows.push({
      label,
      used_percentage: Math.round(usedPct),
      resets_info: line.replace(/\s+/g, ' ').trim(),
    });
  }

  // fallback: legacy format "xx%\nxxx重置"
  if (!windows.length) {
    const fallbackRe = /(\d+)%\s*\n([^\n]*(?:重置|reset))/gi;
    let fm;
    while ((fm = fallbackRe.exec(text)) !== null) {
      const usedPct = Number(fm[1]);
      if (!Number.isFinite(usedPct) || usedPct < 0 || usedPct > 100) continue;
      windows.push({
        label: text.substring(Math.max(0, fm.index - 60), fm.index).trim().split('\n').pop().trim() || 'unknown',
        used_percentage: usedPct,
        resets_info: fm[2].trim(),
      });
    }
  }

  // de-duplicate identical rows (common on DOM text duplication)
  const seen = new Set();
  const items = [];
  for (const w of windows) {
    const key = `${w.label}::${w.used_percentage}::${w.resets_info}`;
    if (seen.has(key)) continue;
    seen.add(key);
    items.push(w);
  }

  // Plan name sits on the line above a bare "会员"/"會員" line (e.g. "Allegro"
  // then "會員"). Scan the normalized lines rather than raw text: innerText
  // puts blank lines between the two, and an exact match keeps headings like
  // "會員權益" from being mistaken for the marker.
  let plan = null;
  for (let i = 1; i < lines.length; i++) {
    if (/^(?:会员|會員)$/.test(lines[i])) { plan = lines[i - 1]; break; }
  }

  return JSON.stringify({
    plan,
    items,
    updated_at: new Date().toISOString(),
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

if ! echo "$RESULT" | jq -e '.items | length > 0' >/dev/null 2>&1; then
  msg="data extraction failed (no usage items)"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

PY_FILE=$(mktemp /tmp/kimi-kv-sanitize.XXXXXX.py)
cat > "$PY_FILE" << 'KIMI_PY'
import json
import os
import re
import sys


def sanitize(item):
    p = item.get('used_percentage')
    if isinstance(p, str):
        m = re.search(r'-?\d+(?:\.\d+)?', p.replace('%', '').replace('％', '').replace(',', '').strip())
        if not m:
            return None
        p = float(m.group(0))
    elif not isinstance(p, (int, float)):
        return None

    try:
        p = int(float(p))
    except (TypeError, ValueError):
        return None

    if not (0 <= p <= 100):
        return None

    item['used_percentage'] = p
    return item


def main() -> int:
    data = json.load(sys.stdin)
    export_file = sys.argv[1]
    items = data.get('items') or []
    clean = [i for i in (sanitize(i.copy()) for i in items) if i]

    if not clean:
        if os.path.exists(export_file):
            print('No valid usage items, keeping existing file')
        else:
            msg = 'data extraction failed (no valid usage items)'
            with open(export_file, 'w', encoding='utf-8') as f:
                json.dump({'error': msg}, f, ensure_ascii=False)
        return 0

    data['items'] = clean
    data.pop('error', None)
    with open(export_file, 'w', encoding='utf-8') as f:
        json.dump(data, f, indent=2, ensure_ascii=False)

    for item in data.get('items', []):
        remaining = 100 - item.get('used_percentage', 0)
        print("  {}: {}% left  {}".format(
            item.get('label', '?'),
            remaining,
            item.get('resets_info', '')
        ))
    return 0


raise SystemExit(main())
KIMI_PY

echo "$RESULT" | python3 "$PY_FILE" "$EXPORT_FILE"
rm -f "$PY_FILE"

log_to_sqlite "$SERVICE" "$EXPORT_FILE"

# Keep automation window open for reuse by next fetch (no more window-pop churn).
[ -n "$FRONT_APP" ] && osascript -e "tell application \"$FRONT_APP\" to activate" >/dev/null 2>&1
