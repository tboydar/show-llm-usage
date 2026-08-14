#!/bin/bash
# Regression test for the opencli browser-channel health probe and the
# escalating auto-recovery it triggers.
#
# Background: on 2026-08-14 every opencli-backed fetcher reported "extraction
# failed" for ~11 hours. The session was bound to a dead page identity, so
# page-scoped commands (open/get/state/eval) blocked until the caller's timeout
# and returned nothing -- while `opencli doctor` still said "Connectivity:
# connected". check_opencli() therefore returned 0 and every fetch walked
# straight into the hang. These tests pin both halves of the fix: doctor's
# verdict is no longer trusted on its own, and a wedged channel repairs itself.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-opencli-recover.XXXXXX)"
cleanup() { rm -rf "$TMP_ROOT"; }
trap cleanup EXIT

MOCK_BIN="${TMP_ROOT}/bin"
STATE="${TMP_ROOT}/state"
mkdir -p "$MOCK_BIN" "$STATE"

# Fake opencli. Behaviour is driven entirely by marker files in $OC_STATE so
# each scenario can script daemon/browser responses without a real browser.
cat > "${MOCK_BIN}/opencli" <<'MOCK'
#!/bin/bash
S="$OC_STATE"
case "$1" in
  doctor)
    # Always claims health -- this is exactly the misleading signal that made
    # the original outage invisible to check_opencli().
    echo "[OK] Daemon: running on port 19825 (v1.8.4)"
    echo "[OK] Connectivity: connected in 0.5s"
    exit 0
    ;;
  daemon)
    [ "$2" = "restart" ] || exit 0
    echo restart >> "$S/daemon-restarts"
    [ -f "$S/fix-on-daemon-restart" ] && touch "$S/probe-ok"
    exit 0
    ;;
  browser)
    sub="$3"
    case "$sub" in
      unbind) echo unbind >> "$S/unbinds"; exit 0 ;;
      eval)
        # A wedged channel produces no output; the caller's timeout supplies the
        # non-zero exit. Mock it as an immediate empty failure to keep the test fast.
        [ -f "$S/probe-ok" ] || exit 1
        echo 1
        exit 0
        ;;
      *) exit 0 ;;
    esac
    ;;
esac
exit 0
MOCK
chmod +x "${MOCK_BIN}/opencli"

export PATH="${MOCK_BIN}:${PATH}"
export OC_STATE="$STATE"
export OPENCLI_PROBE_TIMEOUT=5
export OPENCLI_RECOVER_WAIT=0
export OPENCLI_CHROME_POLL_SECS=1
export OPENCLI_CHROME_BOOT_WAIT=2
export OPENCLI_RECOVER_STAMP="${STATE}/chrome-restart-stamp"
# Chrome restart is opt-in (see _opencli_chrome_restart_allowed); the scenarios
# below that exercise it must therefore ask for it explicitly.
export OPENCLI_ALLOW_CHROME_RESTART=1
export OPENCLI_CHROME_RESTART_CMD="touch '${STATE}/chrome-restarted'; [ -f '${STATE}/fix-on-chrome-restart' ] && touch '${STATE}/probe-ok'; true"

# shellcheck source=../_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

fail() { echo "assertion failed: $1" >&2; exit 1; }
reset_state() { rm -rf "$STATE"; mkdir -p "$STATE"; }

# --- doctor says "connected" but the page channel is wedged -> code 4 ---------
reset_state
check_opencli
rc=$?
[ "$rc" -eq 4 ] || fail "check_opencli should return 4 when the page channel is wedged, got $rc"
[ "$(opencli_error_msg 4)" = "browser page channel unresponsive" ] \
  || fail "opencli_error_msg should describe code 4"

# --- healthy page channel still passes ----------------------------------------
reset_state
touch "${STATE}/probe-ok"
check_opencli
rc=$?
[ "$rc" -eq 0 ] || fail "check_opencli should return 0 when the probe succeeds, got $rc"

# --- level 1: unbind + daemon restart is enough -------------------------------
reset_state
touch "${STATE}/fix-on-daemon-restart"
opencli_recover || fail "opencli_recover should succeed once the daemon restart repairs the channel"
[ -s "${STATE}/unbinds" ] || fail "recovery should unbind the stale session"
[ -s "${STATE}/daemon-restarts" ] || fail "recovery should restart the daemon"
[ ! -f "${STATE}/chrome-restarted" ] || fail "Chrome must not be restarted when the daemon restart already fixed it"

# --- level 2: escalate to a Chrome restart ------------------------------------
reset_state
touch "${STATE}/fix-on-chrome-restart"
opencli_recover || fail "opencli_recover should succeed after the Chrome restart repairs the channel"
[ -f "${STATE}/chrome-restarted" ] || fail "recovery should escalate to a Chrome restart"

# --- kill switch: never touch Chrome when disabled ----------------------------
reset_state
(
  export OPENCLI_ALLOW_CHROME_RESTART=0
  opencli_recover && exit 1
  exit 0
) || fail "opencli_recover should fail when it cannot repair the channel"
[ ! -f "${STATE}/chrome-restarted" ] || fail "OPENCLI_ALLOW_CHROME_RESTART=0 must suppress the Chrome restart"

# --- default is opt-in: an unset flag must never relaunch the user's browser ---
# Regression guard: with this defaulting to on, simply sourcing _lib.sh from a
# test that stubs `opencli` was enough to quit and relaunch the real Chrome.
reset_state
(
  unset OPENCLI_ALLOW_CHROME_RESTART
  opencli_recover && exit 1
  exit 0
) || fail "opencli_recover should fail when it cannot repair the channel"
[ ! -f "${STATE}/chrome-restarted" ] || fail "Chrome restart must be opt-in, not the default"

# --- cooldown: one Chrome restart per window ----------------------------------
reset_state
touch "$OPENCLI_RECOVER_STAMP"
(
  export OPENCLI_CHROME_RESTART_COOLDOWN=3600
  opencli_recover && exit 1
  exit 0
) || fail "opencli_recover should fail while the Chrome restart is cooling down"
[ ! -f "${STATE}/chrome-restarted" ] || fail "a fresh stamp must keep the Chrome restart on cooldown"

# --- retry_opencli drives recovery and re-checks -------------------------------
reset_state
touch "${STATE}/fix-on-daemon-restart"
retry_opencli 1
rc=$?
[ "$rc" -eq 0 ] || fail "retry_opencli should return 0 after auto-recovery, got $rc"
[ -s "${STATE}/daemon-restarts" ] || fail "retry_opencli should have triggered recovery"

# --- auto-recovery can be turned off entirely ---------------------------------
reset_state
(
  export OPENCLI_AUTO_RECOVER=0
  retry_opencli 1
  [ $? -eq 4 ] || exit 1
  exit 0
) || fail "OPENCLI_AUTO_RECOVER=0 should surface code 4 without recovering"
[ ! -s "${STATE}/daemon-restarts" ] || fail "OPENCLI_AUTO_RECOVER=0 must not restart the daemon"

echo "opencli recovery tests passed"
