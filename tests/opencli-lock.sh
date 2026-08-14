#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-opencli-lock.XXXXXX)"
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

assert_file_contains() {
  local file="$1"
  local needle="$2"
  if ! grep -Fq "$needle" "$file"; then
    echo "assertion failed: expected '$file' to contain '$needle'" >&2
    exit 1
  fi
}

# stale lock should be recovered and released when the subshell exits
(
  export OPENCLI_LOCK_DIR="${TMP_ROOT}/stale.lock.d"
  export OPENCLI_LOCK_MAX_WAIT_STEPS=2
  export OPENCLI_LOCK_SLEEP_SECS=0.01
  mkdir "$OPENCLI_LOCK_DIR"
  touch -t 200001010000 "$OPENCLI_LOCK_DIR"
  opencli_lock
)
[ ! -d "${TMP_ROOT}/stale.lock.d" ]

# busy lock should time out quickly under test overrides
mkdir "${TMP_ROOT}/busy.lock.d"
(
  export OPENCLI_LOCK_DIR="${TMP_ROOT}/busy.lock.d"
  export OPENCLI_LOCK_MAX_WAIT_STEPS=2
  export OPENCLI_LOCK_SLEEP_SECS=0.01
  if opencli_lock; then
    echo "assertion failed: opencli_lock should time out on busy lock" >&2
    exit 1
  fi
)
rmdir "${TMP_ROOT}/busy.lock.d"

# helper should persist an explicit error snapshot when lock acquisition fails
mkdir "${TMP_ROOT}/helper.lock.d"
(
  export OPENCLI_LOCK_DIR="${TMP_ROOT}/helper.lock.d"
  export OPENCLI_LOCK_MAX_WAIT_STEPS=1
  export OPENCLI_LOCK_SLEEP_SECS=0.01
  _LIB_DB="${TMP_ROOT}/usage-history.db"
  export_file="${TMP_ROOT}/codex-usage.json"
  if opencli_lock_or_error "codex" "$export_file"; then
    echo "assertion failed: opencli_lock_or_error should fail on busy lock" >&2
    exit 1
  fi
  assert_file_contains "$export_file" "\"error\": \"opencli automation window busy; fetch skipped\""
)
rmdir "${TMP_ROOT}/helper.lock.d"

echo "opencli lock tests passed"
