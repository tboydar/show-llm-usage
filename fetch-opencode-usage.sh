#!/bin/bash
# Fetch OpenCode Go usage via opencli browser automation.
# Requires: opencli + Browser Bridge extension connected.
#
# Thin glue: scrape page innerText, hand it to parse-opencode.py, write JSON.
#
# Usage: ./fetch-opencode-usage.sh
# Output: .data/opencode-usage.json

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/opencode-usage.json"
SERVICE="opencode"
# The workspace belongs to the local user. Never open someone else's dashboard.
URL="${OPENCODE_WORKSPACE_URL:-}"
if [ -z "$URL" ]; then
  msg="Set OPENCODE_WORKSPACE_URL in .data/keys.env to enable OpenCode"
  echo "$msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  exit 1
fi

# Serialize with the other opencli fetches over the shared automation window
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

# Save frontmost app to restore focus later (matters only for first window open)
FRONT_APP=$(osascript -e 'tell application "System Events" to get name of first application process whose frontmost is true' 2>/dev/null)

# Navigate to the workspace page (reuses existing automation window)
opencli_goto "$URL"
sleep 5

restore_focus() {
  [ -n "$FRONT_APP" ] && osascript -e "tell application \"$FRONT_APP\" to activate" >/dev/null 2>&1
}

# Browser side does one dumb thing: hand back the page text. All parsing lives
# in parse-opencode.py so it can be unit-tested without a browser.
PAGE_TEXT=$(oc_browser eval 'document.body.innerText' 2>/dev/null)

RESULT=$(printf '%s' "$PAGE_TEXT" | python3 "${SCRIPT_DIR}/parse-opencode.py" 2>/dev/null)
parse_rc=$?
if [ $parse_rc -ne 0 ] || [ -z "$RESULT" ]; then
  msg="data extraction failed (page layout may have changed)"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"   # preserves previous items
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  restore_focus
  exit 1
fi

printf '%s\n' "$RESULT" > "$EXPORT_FILE"
log_to_sqlite "$SERVICE" "$EXPORT_FILE"

printf '%s' "$RESULT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
for it in d.get('items', []):
    print(f\"  {it['label']}: {it['used_percentage']}% used  ↻{it.get('resets_info','')}\")
"

restore_focus
