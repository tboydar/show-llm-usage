#!/bin/bash
# Unit test for parse-ollama.py — page text → usage JSON.
# Pure: no browser, no network.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PARSER="${SCRIPT_DIR}/parse-ollama.py"
FIXTURE="${SCRIPT_DIR}/tests/fixtures/ollama-page.txt"

pass=0
fail() { echo "FAIL: $1" >&2; exit 1; }
ok()   { pass=$((pass + 1)); }

# --- happy path: real captured page → 2 items ----------------------------
# Fixture has the run-together quirk: "Resets in 25 minutesWeekly usage".
OUT=$(python3 "$PARSER" < "$FIXTURE")

echo "$OUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
assert d.get('plan') == 'Pro', f\"plan: {d.get('plan')!r}\"
items = d.get('items')
assert isinstance(items, list) and len(items) == 2, f'want 2 items, got {items}'
byl = {i['label']: i for i in items}
assert set(byl) == {'Session', 'Weekly'}, list(byl)
for i in items:
    assert isinstance(i['used_percentage'], int), f'pct not int: {i}'
    assert 0 <= i['used_percentage'] <= 100, f'pct range: {i}'
# decimals round to int: 0.8 -> 1, 3.8 -> 4
assert byl['Session']['used_percentage'] == 1, byl['Session']
assert byl['Weekly']['used_percentage'] == 4, byl['Weekly']
# reset duration must NOT bleed the next window's label into it
assert byl['Session']['resets_info'] == '25 minutes', repr(byl['Session']['resets_info'])
assert byl['Weekly']['resets_info'] == '19 hours', repr(byl['Weekly']['resets_info'])
assert d.get('updated_at'), 'missing updated_at'
" || fail "happy path"
ok

# --- zero usage is emitted, not dropped ----------------------------------
ZERO=$(printf 'Session usage\n0.0%% used\nResets in 5 minutes\nWeekly usage\n0%% used\nResets in 2 days\n')
OUT2=$(printf '%s' "$ZERO" | python3 "$PARSER")
echo "$OUT2" | python3 -c "
import sys, json
d = json.load(sys.stdin)
byl = {i['label']: i for i in d['items']}
assert byl['Session']['used_percentage'] == 0, byl['Session']
assert byl['Weekly']['used_percentage'] == 0, byl['Weekly']
" || fail "zero usage dropped"
ok

# --- garbage page (login redirect) → non-zero exit, no JSON --------------
if printf 'Sign in\nEmail address\nContinue\n' | python3 "$PARSER" >/dev/null 2>&1; then
  fail "garbage page should exit non-zero"
fi
ok

echo "parse-ollama.sh: $pass assertions passed"
