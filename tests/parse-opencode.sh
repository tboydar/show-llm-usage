#!/bin/bash
# Unit test for parse-opencode.py — page text → usage JSON.
# Pure: no browser, no network.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PARSER="${SCRIPT_DIR}/parse-opencode.py"
FIXTURE="${SCRIPT_DIR}/tests/fixtures/opencode-page.txt"

pass=0
fail() { echo "FAIL: $1" >&2; exit 1; }
ok()   { pass=$((pass + 1)); }

# --- happy path: real captured page → 3 items ----------------------------
OUT=$(python3 "$PARSER" < "$FIXTURE")

echo "$OUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
assert d.get('plan') == 'Go', f\"plan: {d.get('plan')!r}\"
items = d.get('items')
assert isinstance(items, list) and len(items) == 3, f'want 3 items, got {items}'
labels = [i['label'] for i in items]
assert labels == ['5h', 'Weekly', 'Monthly'], f'labels: {labels}'
for i in items:
    assert isinstance(i['used_percentage'], int), f\"pct not int: {i}\"
    assert 0 <= i['used_percentage'] <= 100, f\"pct range: {i}\"
    assert i['resets_info'].strip(), f\"empty reset: {i}\"
assert items[0]['resets_info'] == '5 小時 0 分鐘', items[0]['resets_info']
assert items[2]['resets_info'] == '15 天 23 小時', items[2]['resets_info']
assert d.get('updated_at'), 'missing updated_at'
" || fail "happy path"
ok

# --- zero usage is emitted, not dropped ----------------------------------
echo "$OUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
assert d['items'][0]['used_percentage'] == 0, d['items'][0]
" || fail "zero usage dropped"
ok

# --- missing reset line: item still emitted, resets_info empty -----------
NO_RESET=$(printf '滾動使用量\n7%%\n每週使用量\n0%%\n重置時間： 3 小時\n')
OUT2=$(printf '%s' "$NO_RESET" | python3 "$PARSER")
echo "$OUT2" | python3 -c "
import sys, json
d = json.load(sys.stdin)
byl = {i['label']: i for i in d['items']}
assert byl['5h']['used_percentage'] == 7, byl['5h']
assert not byl['5h'].get('resets_info', '').strip(), byl['5h']
" || fail "missing reset"
ok

# --- garbage page (login redirect) → non-zero exit, no JSON --------------
if printf 'Sign in to continue\nEmail\nPassword\n' | python3 "$PARSER" >/dev/null 2>&1; then
  fail "garbage page should exit non-zero"
fi
ok

echo "parse-opencode.sh: $pass assertions passed"
