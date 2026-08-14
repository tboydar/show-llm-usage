#!/bin/bash
# Shared statusline export script for all Claude plans
# Detects plan from CLAUDE_CONFIG_DIR and writes rate_limits to plan-specific file
# Called by Claude Code statusline — reads JSON from stdin, outputs HUD lines to stdout

input=$(cat)

# Auto-detect plan name from config dir.
# Pro is retired — exit rather than fall through to the default, which would
# otherwise write a Pro session's limits into the Max snapshot.
case "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" in
  *onr-claude-pro*)  exit 0 ;;
  *onr-claude-team*) PLAN_NAME="team" ;;
  *)                 PLAN_NAME="max" ;;
esac

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/claude-rate-limits-${PLAN_NAME}.json"

# Skip proxy sessions (cc-zai / mini-cc / any ANTHROPIC_BASE_URL override) —
# they have no Anthropic rate_limits and would null out the real plan snapshot.
if [ -n "$ANTHROPIC_BASE_URL" ] || \
   ! echo "$input" | jq -e '.rate_limits.five_hour != null' >/dev/null 2>&1; then
  exit 0
fi

# Write rate limits + session data to file for the floating window
echo "$input" | jq --arg plan "$PLAN_NAME" '{
  plan: $plan,
  five_hour: .rate_limits.five_hour,
  seven_day: .rate_limits.seven_day,
  model: .model.display_name,
  cost_usd: .cost.total_cost_usd,
  context_pct: (if (.context_window.context_window_size // 0) > 0 then (((.context_window.current_usage.input_tokens // 0) + (.context_window.current_usage.cache_creation_input_tokens // 0) + (.context_window.current_usage.cache_read_input_tokens // 0)) / .context_window.context_window_size * 100) else 0 end),
  updated_at: now | todate
}' > "$EXPORT_FILE" 2>/dev/null

# Log snapshot to SQLite history. Proxy sessions already exited above, so if we're
# here, rate_limits are real. Statusline fires every ~2s, so throttle: only log
# when the rate_limits payload changes OR when last entry is older than 5 minutes.
if [ -s "$EXPORT_FILE" ]; then
  # shellcheck source=_lib.sh
  source "${SCRIPT_DIR}/_lib.sh"
  _WROTE=$(SERVICE_NAME="claude-${PLAN_NAME}" \
  JSON_FILE="$EXPORT_FILE" \
  DB_FILE="${DATA_DIR}/usage-history.db" \
  python3 -c "
import sqlite3, os, json
db = sqlite3.connect(os.environ['DB_FILE'])
db.execute('''CREATE TABLE IF NOT EXISTS usage_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  service TEXT NOT NULL,
  raw_json TEXT NOT NULL,
  fetched_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ','now'))
)''')
db.execute('CREATE INDEX IF NOT EXISTS idx_usage_service ON usage_log(service)')
db.execute('CREATE INDEX IF NOT EXISTS idx_usage_fetched ON usage_log(fetched_at)')
service = os.environ['SERVICE_NAME']
with open(os.environ['JSON_FILE']) as f:
    raw = f.read()
cur = db.execute('SELECT raw_json, fetched_at FROM usage_log WHERE service=? ORDER BY id DESC LIMIT 1', (service,))
row = cur.fetchone()
write = True
if row:
    try:
        old = json.loads(row[0]); new = json.loads(raw)
        # Compare only rate-limit payload so cost/context drift doesn't flood the log
        key = lambda d: (d.get('five_hour'), d.get('seven_day'))
        changed = key(old) != key(new)
        last_ts = row[1]
        cur2 = db.execute(\"SELECT strftime('%s','now') - strftime('%s',?)\", (last_ts,))
        age = int(cur2.fetchone()[0] or 0)
        # used_percentage jitters every statusline tick (~2s), so 'changed'
        # alone never throttles. Time-cap it: a change is logged at most once
        # a minute, an unchanged heartbeat at most once every 5 minutes. This
        # also bounds Turso mirror writes (each SQLite write triggers one).
        if age < 60 or (not changed and age < 300):
            write = False
    except Exception:
        pass
if write:
    db.execute('INSERT INTO usage_log (service, raw_json) VALUES (?, ?)', (service, raw))
    db.commit()
    print('1')
" 2>/dev/null)
  # Mirror to Turso whenever SQLite was updated
  if [ "$_WROTE" = "1" ]; then
    log_to_turso "claude-${PLAN_NAME}" "$EXPORT_FILE" &
    disown 2>/dev/null || true
  fi
  # Downsample old history at most once a day (local + Turso)
  prune_maybe &
  disown 2>/dev/null || true
fi
