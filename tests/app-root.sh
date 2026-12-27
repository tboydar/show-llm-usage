#!/bin/bash
# Regression: the Swift app must find its checkout without a fixed install path.
# Requires a prior `./build.sh`; --print-app-root exits before opening any window.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd -P)"
BIN="${SCRIPT_DIR}/.build/show-llm-usage"
TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-app-root.XXXXXX)"
# Resolve /tmp -> /private/tmp on macOS so paths match the binary's realpath.
TMP_ROOT="$(cd "$TMP_ROOT" && pwd -P)"
trap 'rm -rf "$TMP_ROOT"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

[ -x "$BIN" ] || fail "missing ${BIN}; run ./build.sh first"

# Built inside the checkout: .build/show-llm-usage resolves to the checkout root.
out="$(env -u SHOW_LLM_USAGE_HOME "$BIN" --print-app-root)"
[ "$out" = "$SCRIPT_DIR" ] || fail "built binary resolved '$out', expected '$SCRIPT_DIR'"

# Explicit override wins, including paths with spaces and a ~ prefix.
out="$(SHOW_LLM_USAGE_HOME="$TMP_ROOT/custom root/with spaces" "$BIN" --print-app-root)"
[ "$out" = "$TMP_ROOT/custom root/with spaces" ] || fail "override resolved '$out'"

# Intentional literal tilde: the app is responsible for expanding it.
# shellcheck disable=SC2088
out="$(SHOW_LLM_USAGE_HOME='~/tilde root' "$BIN" --print-app-root)"
[ "$out" = "$HOME/tilde root" ] || fail "tilde override resolved '$out', expected '$HOME/tilde root'"

# An isolated binary has no checkout nearby, so the legacy path remains the fallback.
mkdir -p "$TMP_ROOT/isolated"
cp "$BIN" "$TMP_ROOT/isolated/show-llm-usage"
out="$(env -u SHOW_LLM_USAGE_HOME "$TMP_ROOT/isolated/show-llm-usage" --print-app-root)"
[ "$out" = "$HOME/cc/tool/show-llm-usage" ] || fail "legacy fallback resolved '$out'"

# A binary nested below a checkout (e.g. an .app bundle inside it) walks upward.
mkdir -p "$TMP_ROOT/checkout/.build"
cp "$BIN" "$TMP_ROOT/checkout/.build/show-llm-usage"
touch "$TMP_ROOT/checkout/refresh-usage.sh" "$TMP_ROOT/checkout/_lib.sh"
out="$(env -u SHOW_LLM_USAGE_HOME "$TMP_ROOT/checkout/.build/show-llm-usage" --print-app-root)"
# Foundation may print /tmp while the shell's physical TMP_ROOT is /private/tmp.
out="$(cd "$out" && pwd -P)"
[ "$out" = "$TMP_ROOT/checkout" ] || fail "nested binary resolved '$out', expected '$TMP_ROOT/checkout'"

echo "app-root.sh: passed"
