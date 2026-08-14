#!/bin/bash
# Unit test for parse-zyloo.py
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PARSER="${SCRIPT_DIR}/parse-zyloo.py"
FIXTURE="${SCRIPT_DIR}/tests/fixtures/zyloo-usage.txt"

pass=0
fail() { echo "FAIL: $1" >&2; exit 1; }
ok()   { pass=$((pass + 1)); }

OUT=$(python3 "$PARSER" < "$FIXTURE")

echo "$OUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
assert d.get('plan') == 'PRO+', f\"plan: {d.get('plan')!r}\"
items = d.get('items')
assert isinstance(items, list) and len(items) == 12, f'want 12 items, got {len(items) if isinstance(items, list) else items}'
byl = {i['label']: i for i in items}
assert 'claude-opus-4-7' in byl
assert byl['claude-opus-4-7']['used_percentage'] == 0
assert byl['claude-opus-4-7']['resets_info'] == '0 used'

assert 'gpt-5.6-sol' in byl
assert byl['gpt-5.6-sol']['used_percentage'] == 50
assert 'Aug 28' in byl['gpt-5.6-sol']['resets_info']
" || fail "happy path"
ok

# --- garbage page (login redirect) → non-zero exit, no JSON --------------
if printf 'Sign in\nEmail address\nContinue\n' | python3 "$PARSER" >/dev/null 2>&1; then
  fail "garbage page should exit non-zero"
fi
ok

echo "parse-zyloo.sh: $pass assertions passed"
