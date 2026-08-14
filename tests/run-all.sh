#!/bin/bash
# Run every test in tests/ and report a pass/fail tally.
# A test passes when its script exits 0 (a SKIP also exits 0).
#
# Usage: ./tests/run-all.sh

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
SELF="$(basename "$0")"

passed=0
failed=0
failures=()

for t in "$TESTS_DIR"/*.sh; do
  name="$(basename "$t")"
  [ "$name" = "$SELF" ] && continue
  echo "── $name ──────────────────────────────"
  if bash "$t"; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    failures+=("$name")
  fi
  echo
done

echo "════════════════════════════════════════"
echo "passed: $passed   failed: $failed"
if [ "$failed" -gt 0 ]; then
  printf 'FAILED: %s\n' "${failures[@]}"
  exit 1
fi
echo "all tests passed"
