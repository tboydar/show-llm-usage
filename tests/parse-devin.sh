#!/bin/bash
# Regression test for fetch-devin-usage.sh
# Mocks opencli to feed fixture network captures, then verifies the parser
# produces the expected devin-usage.json shape.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-devin.XXXXXX)"
cleanup() { rm -rf "$TMP_ROOT"; }
trap cleanup EXIT

cp "$SCRIPT_DIR/fetch-devin-usage.sh" "$TMP_ROOT/"
cp "$SCRIPT_DIR/_lib.sh" "$TMP_ROOT/"
mkdir -p "$TMP_ROOT/.data" "$TMP_ROOT/bin"

pass=0
fail() { echo "FAIL: $1" >&2; exit 1; }
ok()   { pass=$((pass + 1)); }

# --- Fixture: real captured network entries from app.devin.ai/settings/usage
# The mock opencli inspects argv and returns either the network listing or a
# --detail body depending on the subcommand.
cat > "$TMP_ROOT/bin/opencli" <<'SH'
#!/bin/bash
# Mock opencli. Only handles `browser <session> network [--detail <key>] [--since <d>]`.
# Everything else (doctor, browser open, etc.) succeeds silently.
case "$1" in
  doctor)
    echo "[OK] Daemon: running"
    echo "[OK] Connectivity: connected"
    exit 0
    ;;
  browser)
    # shift off `browser <session>`
    shift 2
    # check_opencli's live page probe evaluates a bare `1`; a healthy browser
    # must answer it before the fetcher is allowed to proceed.
    if [ "$1" = "eval" ] && [ "$2" = "1" ]; then
      echo 1
      exit 0
    fi
    if [ "$1" = "network" ]; then
      shift
      detail_key=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --detail) detail_key="$2"; shift 2 ;;
          --since)  shift 2 ;;  # ignore — fixture is always "fresh"
          *)        shift ;;
        esac
      done
      if [ -n "$detail_key" ]; then
        case "$detail_key" in
          *"billing/quota/usage")
            cat <<'JSON'
{
  "key": "GET app.devin.ai/api/org-test/billing/quota/usage",
  "body": {
    "is_quota_plan": true,
    "has_quota_allocation": true,
    "daily_percentage": 42,
    "weekly_percentage": 17,
    "daily_reset_at": "2026-08-05T00:00:00-08:00",
    "weekly_reset_at": "2026-08-09T00:00:00-08:00",
    "overage_balance": 30,
    "hide_daily_quota": false
  }
}
JSON
            ;;
          *"billing/subscription")
            cat <<'JSON'
{
  "key": "GET app.devin.ai/api/billing/subscription",
  "body": {
    "slug": "pro",
    "status": "active",
    "price_cents": 2000
  }
}
JSON
            ;;
          *)
            echo '{"body":{}}'
            ;;
        esac
      else
        cat <<'JSON'
{
  "session": "devin",
  "entries": [
    {
      "key": "GET app.devin.ai/api/billing/subscription",
      "url": "https://app.devin.ai/api/billing/subscription",
      "status": 200
    },
    {
      "key": "GET app.devin.ai/api/org-test/billing/quota/usage",
      "url": "https://app.devin.ai/api/org-test/billing/quota/usage",
      "status": 200
    }
  ]
}
JSON
      fi
      exit 0
    fi
    # other browser subcommands (open, etc.) — no-op success
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
SH
chmod +x "$TMP_ROOT/bin/opencli"

# --- Run the fetcher with the mock opencli on PATH ---
(
  cd "$TMP_ROOT"
  PATH="$TMP_ROOT/bin:$PATH" OPENCLI_SESSION=devin \
  bash ./fetch-devin-usage.sh >/tmp/fetch-devin.log 2>&1
) || fail "fetcher exited non-zero"

FILE="$TMP_ROOT/.data/devin-usage.json"
[ -s "$FILE" ] || fail "devin-usage.json missing/empty"

# --- Assertions on the produced JSON ---
echo "$FILE" | python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
assert d.get('plan') == 'pro', f\"plan: {d.get('plan')!r}\"
assert d.get('source') == 'devin-network', d.get('source')
items = d.get('items')
assert isinstance(items, list) and len(items) == 2, f'want 2 items, got {items}'
byl = {i['label']: i for i in items}
assert set(byl) == {'Daily', 'Weekly'}, list(byl)
assert byl['Daily']['percentage_used'] == 42, byl['Daily']
assert byl['Weekly']['percentage_used'] == 17, byl['Weekly']
# resets_at_epoch must be a positive int (ms)
for i in items:
    assert isinstance(i['resets_at_epoch'], int) and i['resets_at_epoch'] > 0, i
# updated_at must be ISO with milliseconds + Z (JS-compatible)
ua = d.get('updated_at', '')
assert ua.endswith('Z'), f'updated_at must end with Z: {ua!r}'
# microseconds field must be exactly 3 digits
import re
assert re.match(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$', ua), f'bad ts format: {ua!r}'
" "$FILE" || fail "happy path assertions"
ok

# --- Fixture B: hide_daily_quota=true → only Weekly item ---
cat > "$TMP_ROOT/bin/opencli" <<'SH'
#!/bin/bash
case "$1" in
  doctor) echo "[OK] Connectivity: connected"; exit 0 ;;
  browser)
    shift 2
    # check_opencli's live page probe evaluates a bare `1`; a healthy browser
    # must answer it before the fetcher is allowed to proceed.
    if [ "$1" = "eval" ] && [ "$2" = "1" ]; then echo 1; exit 0; fi
    if [ "$1" = "network" ]; then
      shift
      detail_key=""
      while [ $# -gt 0 ]; do
        case "$1" in --detail) detail_key="$2"; shift 2 ;; *) shift ;; esac
      done
      if [ -n "$detail_key" ]; then
        case "$detail_key" in
          *quota*)
            cat <<'JSON'
{"body":{"daily_percentage":0,"weekly_percentage":80,"daily_reset_at":"2026-08-05T00:00:00-08:00","weekly_reset_at":"2026-08-09T00:00:00-08:00","hide_daily_quota":true}}
JSON
            ;;
          *sub*|*subscription*) echo '{"body":{"slug":"team"}}' ;;
          *) echo '{"body":{}}' ;;
        esac
      else
        echo '{"entries":[{"key":"sub","url":"https://app.devin.ai/api/billing/subscription"},{"key":"quota","url":"https://app.devin.ai/api/org-x/billing/quota/usage"}]}'
      fi
      exit 0
    fi
    exit 0
    ;;
  *) exit 0 ;;
esac
SH
chmod +x "$TMP_ROOT/bin/opencli"

(
  cd "$TMP_ROOT"
  PATH="$TMP_ROOT/bin:$PATH" OPENCLI_SESSION=devin \
  bash ./fetch-devin-usage.sh >/tmp/fetch-devin2.log 2>&1
) || fail "fetcher (hide_daily) exited non-zero"

echo "$FILE" | python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
items = d.get('items', [])
assert len(items) == 1, f'hide_daily_quota should yield 1 item, got {len(items)}'
assert items[0]['label'] == 'Weekly', items[0]
assert items[0]['percentage_used'] == 80, items[0]
assert d.get('plan') == 'team', d.get('plan')
" "$FILE" || fail "hide_daily_quota assertions"
ok

# --- Fixture C: network capture missing quota endpoint → error JSON, exit 1 ---
cat > "$TMP_ROOT/bin/opencli" <<'SH'
#!/bin/bash
case "$1" in
  doctor) echo "[OK] Connectivity: connected"; exit 0 ;;
  browser)
    shift 2
    # check_opencli's live page probe evaluates a bare `1`; a healthy browser
    # must answer it before the fetcher is allowed to proceed.
    if [ "$1" = "eval" ] && [ "$2" = "1" ]; then echo 1; exit 0; fi
    if [ "$1" = "network" ]; then
      shift
      detail_key=""
      while [ $# -gt 0 ]; do
        case "$1" in --detail) detail_key="$2"; shift 2 ;; *) shift ;; esac
      done
      if [ -n "$detail_key" ]; then
        echo '{"body":{}}'
      else
        # only subscription, no quota endpoint
        echo '{"entries":[{"key":"sub","url":"https://app.devin.ai/api/billing/subscription"}]}'
      fi
      exit 0
    fi
    exit 0
    ;;
  *) exit 0 ;;
esac
SH
chmod +x "$TMP_ROOT/bin/opencli"

# Pre-write a valid file so we can verify error path preserves it.
echo '{"plan":"pro","items":[{"label":"Weekly","percentage_used":5,"resets_at_epoch":1}]}' > "$FILE"

if (
  cd "$TMP_ROOT"
  PATH="$TMP_ROOT/bin:$PATH" OPENCLI_SESSION=devin \
  bash ./fetch-devin-usage.sh >/tmp/fetch-devin3.log 2>&1
); then
  fail "fetcher should exit non-zero when quota endpoint missing"
fi

# Error JSON must preserve prior items (write_error_json convention).
echo "$FILE" | python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
assert d.get('error'), 'expected error field'
items = d.get('items', [])
assert len(items) == 1 and items[0]['label'] == 'Weekly', f'prior data should be preserved: {d}'
" "$FILE" || fail "error path preserves prior data"
ok

echo "parse-devin.sh: $pass assertions passed"
