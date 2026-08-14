#!/bin/bash
# Shared functions for fetch scripts
# Source this at the top: source "$(dirname "$0")/_lib.sh"

_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_LIB_DATA_DIR="${_LIB_DIR}/.data"
_LIB_DB="${_LIB_DATA_DIR}/usage-history.db"

# Source credentials once so any fetch script gets TURSO_* without per-script wiring.
# `set -a` exports everything sourced; `set +a` restores prior behavior.
if [ -f "${_LIB_DATA_DIR}/keys.env" ]; then
  set -a
  # shellcheck disable=SC1091
  source "${_LIB_DATA_DIR}/keys.env"
  set +a
fi

# Write error info to JSON, preserving existing usage data and its timestamp.
# `last_attempt_at` records the failed refresh without making cached data look fresh.
# Usage: write_error_json <json_file> <error_message>
write_error_json() {
  local file="$1"
  local error_msg="$2"
  EXPORT_FILE="$file" ERROR_MSG="$error_msg" python3 -c "
import json, os, datetime
f = os.environ['EXPORT_FILE']
err = os.environ['ERROR_MSG']
attempted_at = datetime.datetime.utcnow().strftime('%Y-%m-%dT%H:%M:%SZ')
result = {'error': err, 'last_attempt_at': attempted_at}
if os.path.exists(f):
    try:
        with open(f) as fh:
            old = json.load(fh)
        for k in list(old.keys()):
            if k not in ('error', 'last_attempt_at'):
                result[k] = old[k]
    except: pass
with open(f, 'w') as fh:
    json.dump(result, fh, indent=2, ensure_ascii=False)
"
}

usage_snapshot_has_data() {
  local file="$1"
  [ -f "$file" ] || return 1
  JSON_FILE="$file" python3 - <<'PY'
import json, os, sys

try:
    with open(os.environ["JSON_FILE"]) as f:
        data = json.load(f)
except Exception:
    sys.exit(1)

if not isinstance(data, dict) or data.get("error"):
    sys.exit(1)

usage_fields = {
    "used_percentage",
    "percentage_used",
    "used_pct",
    "pct_used",
    "remaining",
    "remaining_pct",
    "used",
    "total",
    "weekly_used",
    "weekly_total",
}

def has_number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)

def item_has_usage(item):
    return isinstance(item, dict) and any(
        has_number(item.get(field)) for field in usage_fields
    )

items = data.get("items")
if isinstance(items, list):
    sys.exit(0 if any(item_has_usage(item) for item in items) else 1)

for bucket in ("five_hour", "seven_day"):
    value = data.get(bucket)
    if isinstance(value, dict) and has_number(value.get("used_percentage")):
        sys.exit(0)

if any(has_number(data.get(field)) for field in usage_fields):
    sys.exit(0)

sys.exit(1)
PY
}

# Log JSON file content to SQLite history (auto-creates DB/table)
# Usage: log_to_sqlite <service_name> <json_file>
log_to_sqlite() {
  local service="$1"
  local file="$2"
  [ -f "$file" ] || return
  usage_snapshot_has_data "$file" || return 0
  DB_FILE="$_LIB_DB" SERVICE="$service" JSON_FILE="$file" python3 -c "
import sqlite3, os
db = sqlite3.connect(os.environ['DB_FILE'])
db.execute('''CREATE TABLE IF NOT EXISTS usage_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  service TEXT NOT NULL,
  raw_json TEXT NOT NULL,
  fetched_at TEXT NOT NULL DEFAULT (strftime(\'%Y-%m-%dT%H:%M:%SZ\',\'now\'))
)''')
db.execute('CREATE INDEX IF NOT EXISTS idx_usage_service ON usage_log(service)')
db.execute('CREATE INDEX IF NOT EXISTS idx_usage_fetched ON usage_log(fetched_at)')
with open(os.environ['JSON_FILE']) as f:
    raw = f.read()
db.execute('INSERT INTO usage_log (service, raw_json) VALUES (?, ?)', (os.environ['SERVICE'], raw))
db.commit()
"
  # Mirror to Turso cloud (fire-and-forget; never blocks local write)
  log_to_turso "$service" "$file" &
  disown 2>/dev/null || true
  # Downsample old history at most once a day (local + Turso)
  prune_maybe &
  disown 2>/dev/null || true
}

# Push a usage snapshot to Turso (libsql cloud). No-op when creds missing.
# Usage: log_to_turso <service_name> <json_file>
log_to_turso() {
  local service="$1"
  local file="$2"
  [ -f "$file" ] || return 0
  usage_snapshot_has_data "$file" || return 0
  [ -n "${TURSO_DB_URL:-}" ] && [ -n "${TURSO_AUTH_TOKEN:-}" ] || return 0
  TURSO_URL="$TURSO_DB_URL" TURSO_TOKEN="$TURSO_AUTH_TOKEN" \
  SERVICE="$service" JSON_FILE="$file" python3 - <<'PY' 2>/dev/null || true
import json, os, socket, sys, urllib.request, urllib.error
url = os.environ['TURSO_URL'].rstrip('/') + '/v2/pipeline'
token = os.environ['TURSO_TOKEN']
service = os.environ['SERVICE']
with open(os.environ['JSON_FILE']) as f:
    raw = f.read()
host = socket.gethostname()
body = {
    "requests": [
        {"type": "execute", "stmt": {
            "sql": "INSERT INTO usage_log (service, raw_json, host) VALUES (?, ?, ?)",
            "args": [
                {"type": "text", "value": service},
                {"type": "text", "value": raw},
                {"type": "text", "value": host},
            ],
        }},
        {"type": "close"},
    ]
}
req = urllib.request.Request(
    url,
    data=json.dumps(body).encode('utf-8'),
    headers={
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
    },
)
try:
    with urllib.request.urlopen(req, timeout=8) as resp:
        resp.read()
except (urllib.error.URLError, socket.timeout, OSError):
    sys.exit(0)
PY
}

# Downsample usage history: keep every row for the last 2 days, then collapse
# older data to one row per service per day. Runs at most once per 24h, gated
# by a stamp file, and prunes both the local SQLite DB and the Turso mirror.
# Replaces the old flat 30-day purge — daily rows are tiny, so history is kept.
prune_maybe() {
  local stamp="${_LIB_DATA_DIR}/.prune-stamp"
  if [ -f "$stamp" ]; then
    local age=$(( $(date +%s) - $(stat -f %m "$stamp" 2>/dev/null || echo 0) ))
    [ "$age" -lt 86400 ] && return 0
  fi
  # Stamp up front so a slow or failed prune does not retry on every call.
  touch "$stamp"

  # Keep all rows newer than 2 days; for older rows keep the earliest per
  # (service, calendar day) and delete the rest.
  local sql="DELETE FROM usage_log \
WHERE fetched_at < strftime('%Y-%m-%dT%H:%M:%SZ','now','-2 days') \
AND id NOT IN ( \
  SELECT MIN(id) FROM usage_log \
  WHERE fetched_at < strftime('%Y-%m-%dT%H:%M:%SZ','now','-2 days') \
  GROUP BY service, date(fetched_at) );"

  # Local SQLite. Commit the DELETE before VACUUM — VACUUM cannot run inside a
  # transaction, and the pending DELETE keeps one open until committed.
  DB_FILE="$_LIB_DB" PRUNE_SQL="$sql" python3 -c "
import sqlite3, os
db = sqlite3.connect(os.environ['DB_FILE'])
db.execute(os.environ['PRUNE_SQL'])
db.commit()
db.execute('VACUUM')
" 2>/dev/null || true

  # Turso mirror (skipped when creds are absent)
  if [ -n "${TURSO_DB_URL:-}" ] && [ -n "${TURSO_AUTH_TOKEN:-}" ]; then
    TURSO_URL="$TURSO_DB_URL" TURSO_TOKEN="$TURSO_AUTH_TOKEN" PRUNE_SQL="$sql" \
    python3 - <<'PY' 2>/dev/null || true
import json, os, socket, urllib.request, urllib.error
url = os.environ['TURSO_URL'].rstrip('/') + '/v2/pipeline'
body = {"requests": [
    {"type": "execute", "stmt": {"sql": os.environ['PRUNE_SQL']}},
    {"type": "close"},
]}
req = urllib.request.Request(
    url,
    data=json.dumps(body).encode('utf-8'),
    headers={
        "Authorization": f"Bearer {os.environ['TURSO_TOKEN']}",
        "Content-Type": "application/json",
    },
)
try:
    with urllib.request.urlopen(req, timeout=15) as resp:
        resp.read()
except (urllib.error.URLError, socket.timeout, OSError):
    pass
PY
  fi
}

# Run a command under a hard timeout so a wedged opencli call can never block a
# fetch cycle — or sit on the shared automation lock — indefinitely. Falls back
# to running the command bare when neither timeout(1) nor gtimeout(1) exists.
# Usage: oc_timeout <seconds> <command> [args...]
oc_timeout() {
  local secs="$1"
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "$secs" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$secs" "$@"
  else
    "$@"
  fi
}

# Live probe of the browser *page* channel.
#
# `opencli doctor` only exercises the daemon <-> extension link. When the
# session is bound to a dead page identity the daemon still answers, doctor
# still prints "Connectivity: connected", and yet every page-scoped command
# (open/get/state/extract/wait/eval) blocks until the caller's timeout and
# returns nothing. Evaluating a trivial expression is the cheapest command that
# actually crosses that channel, and unlike `open` it navigates nothing.
# Returns: 0=page channel alive, non-zero=wedged
opencli_probe() {
  local out
  out=$(oc_timeout "${OPENCLI_PROBE_TIMEOUT:-15}" \
        opencli browser "${OPENCLI_SESSION:-default}" eval '1' 2>/dev/null)
  [ $? -eq 0 ] || return 1
  printf '%s\n' "$out" | grep -q '^1$'
}

# Keep the shared lock's mtime fresh while a slow recovery runs, so another
# fetcher's stale-lock reclaim (60s) does not steal the window mid-repair.
_opencli_lock_touch() {
  local lockdir="${OPENCLI_LOCK_DIR:-/tmp/opencli-fetch.lock.d}"
  [ -d "$lockdir" ] && touch "$lockdir" 2>/dev/null
  return 0
}

# Relaunch Chrome. Last-resort recovery: restarting the daemon cannot revive a
# Browser Bridge service worker that Chrome itself has wedged. Chrome restores
# the previous tabs on relaunch, but unsaved form input is lost — hence the
# cooldown and kill switch in _opencli_chrome_restart_allowed.
# Override with OPENCLI_CHROME_RESTART_CMD (used by the tests).
opencli_restart_chrome() {
  if [ -n "${OPENCLI_CHROME_RESTART_CMD:-}" ]; then
    eval "$OPENCLI_CHROME_RESTART_CMD"
    return $?
  fi
  osascript -e 'tell application "Google Chrome" to quit' >/dev/null 2>&1
  local waited=0
  while pgrep -x "Google Chrome" >/dev/null 2>&1; do
    sleep 1
    waited=$((waited + 1))
    # A beforeunload dialog can stall the graceful quit forever; force it.
    if [ "$waited" -ge "${OPENCLI_CHROME_QUIT_GRACE:-10}" ]; then
      pkill -x "Google Chrome" >/dev/null 2>&1
      break
    fi
  done
  sleep 1
  open -a "Google Chrome" >/dev/null 2>&1 || return 1
}

# A Chrome restart closes the user's tabs, so it is opt-in and rate-limited.
#
# Default OFF on purpose. Sourcing _lib.sh must never be able to kill Chrome as
# a side effect — tests stub `opencli` on PATH, so the probe fails there by
# construction and an on-by-default escalation would relaunch the real browser
# mid-test (it did, once). The unattended paths that genuinely want full auto
# recovery — the menu bar app and refresh-usage.sh — export
# OPENCLI_ALLOW_CHROME_RESTART=1 explicitly. Forgetting it degrades recovery to
# the harmless daemon restart rather than surprising the user.
_opencli_chrome_restart_allowed() {
  [ "${OPENCLI_ALLOW_CHROME_RESTART:-0}" = "1" ] || return 1
  local stamp="${OPENCLI_RECOVER_STAMP:-${_LIB_DATA_DIR}/.opencli-chrome-restart-stamp}"
  local cooldown="${OPENCLI_CHROME_RESTART_COOLDOWN:-900}"
  if [ -f "$stamp" ]; then
    local age=$(( $(date +%s) - $(stat -f %m "$stamp" 2>/dev/null || echo 0) ))
    [ "$age" -lt "$cooldown" ] && return 1
  fi
  # Stamp before restarting: a restart that fails still burns the cooldown,
  # otherwise a permanently broken Chrome would be relaunched every cycle.
  touch "$stamp" 2>/dev/null
  return 0
}

# Escalating repair for a wedged opencli browser channel:
#   1. unbind the stale session + restart the daemon   (invisible to the user)
#   2. relaunch Chrome                                 (closes the user's tabs)
# Each step is verified with a live probe before escalating.
# Returns: 0 once the probe passes, non-zero if still wedged.
opencli_recover() {
  echo "opencli: browser channel unresponsive; unbinding session + restarting daemon" >&2
  oc_timeout "${OPENCLI_UNBIND_TIMEOUT:-15}" \
    opencli browser "${OPENCLI_SESSION:-default}" unbind >/dev/null 2>&1
  oc_timeout "${OPENCLI_DAEMON_RESTART_TIMEOUT:-30}" opencli daemon restart >/dev/null 2>&1
  sleep "${OPENCLI_RECOVER_WAIT:-5}"
  _opencli_lock_touch
  if opencli_probe; then
    echo "opencli: recovered after daemon restart" >&2
    return 0
  fi

  if ! _opencli_chrome_restart_allowed; then
    echo "opencli: still unresponsive; Chrome restart skipped (disabled or cooling down)" >&2
    return 1
  fi

  echo "opencli: still unresponsive; restarting Chrome" >&2
  if ! opencli_restart_chrome; then
    echo "opencli: Chrome relaunch failed" >&2
    return 1
  fi

  # Chrome needs a moment to boot and the Bridge service worker to reconnect.
  local waited=0
  local poll="${OPENCLI_CHROME_POLL_SECS:-3}"
  local max="${OPENCLI_CHROME_BOOT_WAIT:-45}"
  while [ "$waited" -lt "$max" ]; do
    sleep "$poll"
    waited=$((waited + poll))
    _opencli_lock_touch
    if opencli_probe; then
      echo "opencli: recovered after Chrome restart" >&2
      return 0
    fi
  done
  echo "opencli: recovery failed after Chrome restart" >&2
  return 1
}

# Check opencli daemon + extension connectivity via `opencli doctor`, then
# confirm the page channel with a live probe (doctor alone cannot see a wedged
# page — see opencli_probe).
# (The old `opencli daemon status` command was removed in v1.7+.)
# Returns: 0=ok, 1=daemon not running, 2=extension disconnected, 3=unknown,
#          4=page channel unresponsive
check_opencli() {
  local out
  out=$(oc_timeout "${OPENCLI_DOCTOR_TIMEOUT:-45}" opencli doctor 2>&1)
  local rc=$?
  if [ $rc -ne 0 ]; then
    if echo "$out" | grep -qiE "daemon.*(not running|fail|error)"; then
      return 1
    fi
    if echo "$out" | grep -qiE "extension.*(disconnected|not connected|fail|error)"; then
      return 2
    fi
    return 3
  fi
  # A successful live connectivity probe is authoritative: the browser is
  # reachable even if the extension worker then reports a transient "unstable
  # ... then disconnected" warning (Chrome suspends the Bridge service worker
  # right after the live check). Trust the verdict over the warning.
  if echo "$out" | grep -qiE "Connectivity: connected"; then
    opencli_probe && return 0
    return 4
  fi
  # doctor exited 0 but still check extension line explicitly —
  # some versions exit 0 even when a soft warning is present.
  if echo "$out" | grep -qiE "extension.*(disconnected|not connected)"; then
    return 2
  fi
  if ! echo "$out" | grep -qi "daemon.*running"; then
    return 1
  fi
  opencli_probe && return 0
  return 4
}

# Retry check_opencli up to N times (default 2) with 2s sleep between,
# giving the daemon/browser extension a chance to reconnect.
# Returns: 0=ok, non-zero=last check_opencli return code
retry_opencli() {
  local max="${1:-2}"
  local i=0
  local rc=0
  while [ $i -lt $max ]; do
    check_opencli
    rc=$?
    [ $rc -eq 0 ] && return 0
    i=$((i + 1))
    [ $i -lt $max ] && sleep 2
  done
  # Transient reconnects are already covered by the retries above; anything that
  # survives them needs the escalating repair, not more waiting.
  if [ "${OPENCLI_AUTO_RECOVER:-1}" = "1" ] && opencli_recover; then
    check_opencli
    return $?
  fi
  return $rc
}

# Serialize opencli-based fetches. The automation window is a single shared
# resource — running codex/copilot/kimi in parallel trampled each other's
# navigations and triggered multiple window pops. Call once at the top of each
# opencli fetch script; the lock auto-releases on script exit.
# macOS has no flock(1), so we use mkdir as an atomic primitive.
opencli_lock() {
  local lockdir="${OPENCLI_LOCK_DIR:-/tmp/opencli-fetch.lock.d}"
  local max_wait_steps="${OPENCLI_LOCK_MAX_WAIT_STEPS:-120}"
  local sleep_secs="${OPENCLI_LOCK_SLEEP_SECS:-0.5}"
  local waited=0
  while ! mkdir "$lockdir" 2>/dev/null; do
    # Stale lock recovery: a healthy fetch finishes in <15s, so anything older
    # than 60s is almost certainly a crashed process that didn't clean up.
    if [ -d "$lockdir" ]; then
      local age=$(( $(date +%s) - $(stat -f %m "$lockdir" 2>/dev/null || echo 0) ))
      if [ "$age" -gt 60 ]; then
        rmdir "$lockdir" 2>/dev/null
        continue
      fi
    fi
    sleep "$sleep_secs"
    waited=$((waited + 1))
    [ "$waited" -ge "$max_wait_steps" ] && return 1
  done
  # shellcheck disable=SC2064
  trap "rmdir '$lockdir' 2>/dev/null" EXIT
}

# Acquire the shared opencli lock or persist an explicit error snapshot so the
# UI shows contention instead of silently running fetches concurrently.
# Usage: opencli_lock_or_error <service_name> <json_file>
opencli_lock_or_error() {
  local service="$1"
  local file="$2"
  local msg="opencli automation window busy; fetch skipped"
  if opencli_lock; then
    return 0
  fi
  echo "Error: $msg" >&2
  write_error_json "$file" "$msg"
  log_to_sqlite "$service" "$file"
  return 1
}

# opencli v1.7.x requires an explicit browser session name:
#   opencli browser <session> <command>
# Route every browser call through this wrapper so the session is supplied in
# one place. Override with OPENCLI_SESSION if a non-default profile is used.
# Usage: oc_browser <command> [args...]
oc_browser() {
  opencli browser "${OPENCLI_SESSION:-default}" "$@"
}

# Navigate the existing session tab with the browser's structured open command.
# OpenCLI reuses the leased tab for the session and waits for navigation reliably.
# Usage: opencli_goto <url>
opencli_goto() {
  local url="$1"
  oc_browser open "$url" >/dev/null 2>&1
}

# Get opencli error message from return code
# Usage: opencli_error_msg $?
opencli_error_msg() {
  case "$1" in
    1) echo "opencli daemon not running" ;;
    2) echo "browser extension disconnected" ;;
    4) echo "browser page channel unresponsive" ;;
    *) echo "opencli unknown error" ;;
  esac
}
