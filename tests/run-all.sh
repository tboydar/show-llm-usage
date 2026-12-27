#!/bin/bash
# Run every test in tests/ and report a pass/fail tally.
# A test passes when its script exits 0 (a SKIP also exits 0).
#
# Usage: ./tests/run-all.sh [--offline]
#   --offline  skip live-browser tests that can refresh snapshots and write history
#              (same as SHOW_LLM_USAGE_OFFLINE=1)

OFFLINE="${SHOW_LLM_USAGE_OFFLINE:-0}"
if [ "$#" -gt 1 ]; then
  echo "usage: $0 [--offline]" >&2
  exit 2
fi
case "${1:-}" in
  --offline) OFFLINE=1 ;;
  "") ;;
  -h|--help) echo "usage: $0 [--offline]"; exit 0 ;;
  *) echo "usage: $0 [--offline]" >&2; exit 2 ;;
esac
if [ "$OFFLINE" = "1" ]; then
  export SHOW_LLM_USAGE_OFFLINE=1
fi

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
