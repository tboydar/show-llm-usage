#!/bin/bash
# Fetch OpenAI Codex / ChatGPT agentic usage via opencli + backend API.
# Uses /backend-api/wham/usage (authenticated via session accessToken).
# Page scraping is only a fallback when the API is unavailable.
#
# Usage: ./fetch-codex-usage.sh
# Output: .data/codex-usage.json
#
# Notes (2026-07):
# - Pro agentic pool no longer exposes a 5h secondary window (secondary_window=null).
# - Items: weekly primary, optional 5h secondary when present, Spark add-ons, credits.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/codex-usage.json"
SERVICE="codex"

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

# Need a chatgpt.com origin so /api/auth/session + /backend-api/* share cookies
opencli_goto "https://chatgpt.com/#settings/Usage"
sleep 3

# Write JS to a temp file to avoid shell escaping issues
JS_FILE=$(mktemp /tmp/codex-extract.XXXXXX.js)
cat > "$JS_FILE" << 'JSEOF'
(async () => {
  function labelForWindow(seconds, sparkName) {
    const spark = sparkName ? String(sparkName).trim() : "";
    const prefix = spark ? (spark + " ") : "";
    // 5h ≈ 18000s; tolerate slight API variance
    if (seconds > 0 && seconds <= 6 * 3600) {
      return prefix + (spark ? "5 小時使用情況限制" : "5 小時使用情況限制");
    }
    // weekly ≈ 604800s
    if (seconds > 0 && seconds <= 10 * 86400) {
      return prefix + "每週用量上限";
    }
    return prefix + "用量上限";
  }

  function mapWindow(w, label) {
    if (!w || typeof w !== "object") return null;
    const used = Number(w.used_percent);
    const usedPct = Number.isFinite(used) ? used : 0;
    const remaining = Math.max(0, Math.min(100, Math.round(100 - usedPct)));
    let resets_at = null;
    if (typeof w.reset_at === "number" && w.reset_at > 0) {
      // Format as local Chinese-style string so Swift fmtCodexResetWallClock parses it
      const d = new Date(w.reset_at * 1000);
      const y = d.getFullYear();
      const mo = d.getMonth() + 1;
      const day = d.getDate();
      let h = d.getHours();
      const mi = String(d.getMinutes()).padStart(2, "0");
      const ap = h < 12 ? "上午" : "下午";
      let h12 = h % 12;
      if (h12 === 0) h12 = 12;
      resets_at = `${y}年${mo}月${day}日 ${ap}${h12}:${mi}`;
    } else if (typeof w.reset_after_seconds === "number" && w.reset_after_seconds > 0) {
      const d = new Date(Date.now() + w.reset_after_seconds * 1000);
      const y = d.getFullYear();
      const mo = d.getMonth() + 1;
      const day = d.getDate();
      let h = d.getHours();
      const mi = String(d.getMinutes()).padStart(2, "0");
      const ap = h < 12 ? "上午" : "下午";
      let h12 = h % 12;
      if (h12 === 0) h12 = 12;
      resets_at = `${y}年${mo}月${day}日 ${ap}${h12}:${mi}`;
    }
    return {
      label,
      remaining,
      resets_at,
      window_seconds: w.limit_window_seconds ?? null,
    };
  }

  function pushWindows(items, rl, sparkName) {
    if (!rl) return;
    // Prefer secondary (shorter) first so UI shows 5h above weekly when both exist
    const sec = mapWindow(
      rl.secondary_window,
      labelForWindow(rl.secondary_window && rl.secondary_window.limit_window_seconds, sparkName)
    );
    const pri = mapWindow(
      rl.primary_window,
      labelForWindow(rl.primary_window && rl.primary_window.limit_window_seconds, sparkName)
    );
    if (sec) items.push(sec);
    if (pri) items.push(pri);
  }

  // --- Primary path: authenticated wham/usage API ---
  try {
    const sr = await fetch("/api/auth/session", { credentials: "include" });
    if (!sr.ok) throw new Error("session HTTP " + sr.status);
    const session = await sr.json();
    if (!session || !session.accessToken) throw new Error("no accessToken");
    const headers = { Authorization: "Bearer " + session.accessToken };
    const ur = await fetch("/backend-api/wham/usage", { credentials: "include", headers });
    if (!ur.ok) throw new Error("wham/usage HTTP " + ur.status);
    const usage = await ur.json();

    const items = [];
    pushWindows(items, usage.rate_limit, null);

    const extras = Array.isArray(usage.additional_rate_limits)
      ? usage.additional_rate_limits
      : [];
    for (const extra of extras) {
      const name = extra.limit_name || extra.metered_feature || "Extra";
      pushWindows(items, extra.rate_limit, name);
    }

    let credits = null;
    if (usage.credits && usage.credits.balance != null) {
      const bal = parseFloat(usage.credits.balance);
      if (Number.isFinite(bal)) {
        credits = Math.round(bal * 1000) / 1000;
        // remaining holds the integer balance for compact UIs; not a percentage.
        items.push({
          label: "剩餘積分",
          remaining: Math.max(0, Math.round(bal)),
          resets_at: null,
          credits_balance: credits,
        });
      }
    }

    return JSON.stringify({
      items,
      plan: usage.plan_type || "pro",
      credits,
      source: "wham/usage",
      updated_at: new Date().toISOString(),
    });
  } catch (apiErr) {
    // fall through to page scrape
  }

  // --- Fallback: scrape analytics page text (legacy layout) ---
  try {
    if (!/codex/i.test(location.pathname + location.hash)) {
      location.href = "https://chatgpt.com/codex/cloud/settings/analytics#usage";
      await new Promise((r) => setTimeout(r, 4000));
    }
  } catch (_) {}

  const text = document.body ? document.body.innerText : "";
  const reZh = /(\d+)%\s*(?:還剩|剩餘|可用)/gi;
  const reEn = /(\d+)%\s*(?:remaining|available)/gi;
  const reResetZh = /重設時間\s*([^\n]+)/i;
  const reResetEn = /Resets?\s*([^\n]+)/i;
  function collect(rePct, reReset) {
    const matches = [];
    let m;
    while ((m = rePct.exec(text)) !== null) {
      matches.push({ idx: m.index, end: m.index + m[0].length, pct: parseInt(m[1], 10) });
    }
    return matches.map((cur, i) => {
      const before = text.substring(Math.max(0, cur.idx - 80), cur.idx).trim().split("\n").pop().trim();
      const sliceEnd = i + 1 < matches.length ? matches[i + 1].idx : text.length;
      const window = text.substring(cur.end, sliceEnd);
      const r = window.match(reReset);
      return { label: before, remaining: cur.pct, resets_at: r ? r[1].trim() : null };
    });
  }
  let items = collect(reZh, reResetZh);
  if (items.length === 0) items = collect(reEn, reResetEn);
  return JSON.stringify({
    items,
    source: "page-scrape",
    updated_at: new Date().toISOString(),
    note: items.some((i) => /5\s*小時|5-?hour/i.test(i.label || ""))
      ? undefined
      : "no 5h window in current ChatGPT Pro agentic limits (secondary_window null)",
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
import sys, json, os
raw = sys.stdin.read().strip()
# opencli sometimes appends CLI update banners after the JSON
end = raw.rfind('}')
if end < 0:
    print('Error: no JSON in opencli result', file=sys.stderr)
    sys.exit(1)
d = json.loads(raw[: end + 1])
export_file = '${EXPORT_FILE}'
if not d.get('items'):
    if os.path.exists(export_file):
        print('No data extracted, keeping existing file')
        sys.exit(0)
d.pop('error', None)
with open(export_file, 'w') as f:
    json.dump(d, f, indent=2, ensure_ascii=False)
src = d.get('source', '?')
print(f'source={src} plan={d.get(\"plan\", \"\")} credits={d.get(\"credits\")}')
for item in d.get('items', []):
    lab = item.get('label') or ''
    if '積分' in lab or 'credit' in lab.lower():
        print(f\"  {lab}: {item.get('credits_balance', item.get('remaining'))}\")
    else:
        print(f\"  {lab}: {item['remaining']}% left  ↻{item.get('resets_at') or ''}\")
"

log_to_sqlite "$SERVICE" "$EXPORT_FILE"

# Keep automation window open for reuse by next fetch (no more window-pop churn).
# Restore focus in case the first-time open stole it.
[ -n "$FRONT_APP" ] && osascript -e "tell application \"$FRONT_APP\" to activate" >/dev/null 2>&1
