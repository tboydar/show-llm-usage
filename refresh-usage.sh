#!/bin/bash
# Refresh Claude rate limits via tmux interactive sessions
# Starts each CLI in a tmux session, sends a minimal prompt,
# waits for statusline to update, then kills the session.
#
# Usage: ./refresh-usage.sh [plan]
#   plan: "max", "team", or "all" (default: "all")
#
# Notes:
# - When a plan is hard-rate-limited, Claude may omit rate_limits from the
#   statusline payload; statusline-export then skips the write. After the
#   window resets, a successful reply is required to unstick a stale 100%.
# - Team/Max with OMC stop-hooks often need >20s before statusline writes.

set -u
PLAN="${1:-all}"
WAIT_SECS="${REFRESH_WAIT_SECS:-28}"  # stop hooks + statusline need ~20-28s
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DATA_DIR="${SCRIPT_DIR}/.data"

file_mtime() {
  local f="$1"
  if [ -f "$f" ]; then
    stat -f %m "$f" 2>/dev/null || echo 0
  else
    echo 0
  fi
}

# True if JSON has five_hour.resets_at in the past (stale after window rollover).
is_stuck_past_reset() {
  local f="$1"
  [ -f "$f" ] || return 1
  python3 - "$f" <<'PY'
import json, sys, time
try:
    d = json.load(open(sys.argv[1]))
    ra = (d.get("five_hour") or {}).get("resets_at") or 0
    used = (d.get("five_hour") or {}).get("used_percentage")
    # stuck if reset time already passed (or 100% with ancient reset)
    if ra and float(ra) < time.time() - 60:
        sys.exit(0)
    if used is not None and float(used) >= 99.5 and ra and float(ra) < time.time():
        sys.exit(0)
except Exception:
    pass
sys.exit(1)
PY
}

run_one_attempt() {
  local plan_name="$1"
  local session_name="$2"
  local cli_cmd="$3"
  local wait_secs="$4"
  local prompt="$5"

  tmux kill-session -t "$session_name" 2>/dev/null || true
  # Interactive TTY only — no pipe (pipe forces --print and breaks statusline).
  tmux new-session -d -s "$session_name" "bash -lc $(printf '%q' "$cli_cmd")"

  sleep 6  # team/max with OMC hooks need longer to ready the prompt

  # Literal prompt (avoid single-digit "1" which can race/no-op on some builds)
  tmux send-keys -t "$session_name" -l -- "$prompt"
  tmux send-keys -t "$session_name" Enter

  sleep "$wait_secs"

  tmux send-keys -t "$session_name" '/exit' Enter
  sleep 2
  tmux kill-session -t "$session_name" 2>/dev/null || true
}

refresh_plan() {
  local plan_name="$1"
  local cli_cmd="$2"
  local session_name="usage-refresh-${plan_name}"
  local export_file="${DATA_DIR}/claude-rate-limits-${plan_name}.json"
  local before_mtime
  before_mtime=$(file_mtime "$export_file")
  local stuck=0
  if is_stuck_past_reset "$export_file"; then
    stuck=1
    echo "${plan_name}: stale snapshot (5h reset already passed) — forcing refresh" >&2
  fi

  # Attempt 1
  run_one_attempt "$plan_name" "$session_name" "$cli_cmd" "$WAIT_SECS" "reply with only: ok"

  local after_mtime
  after_mtime=$(file_mtime "$export_file")
  if [ "$after_mtime" -gt "$before_mtime" ]; then
    echo "${plan_name}: done (updated)"
    return 0
  fi

  # Attempt 2: longer wait + different prompt (helps after hard rate-limit)
  echo "${plan_name}: no update on first try — retrying with longer wait" >&2
  before_mtime=$after_mtime
  run_one_attempt "$plan_name" "$session_name" "$cli_cmd" "$((WAIT_SECS + 12))" "ping"

  after_mtime=$(file_mtime "$export_file")
  if [ "$after_mtime" -gt "$before_mtime" ]; then
    echo "${plan_name}: done (updated on retry)"
    return 0
  fi

  if [ "$stuck" -eq 1 ]; then
    echo "${plan_name}: FAIL — still stale after retry (rate_limits missing or auth/session issue)" >&2
    return 1
  fi
  echo "${plan_name}: done (no file change — rate_limits missing or statusline skipped)" >&2
  return 0
}

case "$PLAN" in
  max)
    refresh_plan "max" "claude --dangerously-skip-permissions"
    ;;
  team)
    refresh_plan "team" "CLAUDE_CONFIG_DIR=${HOME}/.onr-claude-team claude --dangerously-skip-permissions"
    ;;
  all)
    refresh_plan "max" "claude --dangerously-skip-permissions" &
    pid_max=$!
    refresh_plan "team" "CLAUDE_CONFIG_DIR=${HOME}/.onr-claude-team claude --dangerously-skip-permissions" &
    pid_team=$!
    wait $pid_max
    wait $pid_team
    echo "All plans refreshed"
    ;;
  *)
    echo "Usage: $0 [max|team|all]" >&2
    exit 1
    ;;
esac
