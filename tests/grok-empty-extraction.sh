#!/bin/bash
# Regression: an empty Grok extraction must not re-log a stale snapshot as fresh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-grok-empty.XXXXXX)"
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

cp "${SCRIPT_DIR}/fetch-grok-usage.sh" "$TMP_ROOT/"
cp "${SCRIPT_DIR}/_lib.sh" "$TMP_ROOT/"
mkdir -p "${TMP_ROOT}/.data" "${TMP_ROOT}/bin"

cat > "${TMP_ROOT}/.data/grok-usage.json" <<'JSON'
{
  "plan": "SuperGrok Heavy",
  "items": [
    {
      "label": "Free credits",
      "used_percentage": 21,
      "resets_info": "Resets Jul 1"
    }
  ],
  "updated_at": "2026-06-30T23:51:29Z"
}
JSON

cat > "${TMP_ROOT}/bin/opencli" <<'SH'
#!/bin/bash
if [ "$1" = "doctor" ]; then
  echo "[OK] Daemon: running"
  echo "[OK] Connectivity: connected"
  exit 0
fi

if [ "$1" = "browser" ]; then
  shift
  shift # session
  cmd="$1"
  shift
  case "$cmd" in
    get)
      echo "https://grok.com/"
      ;;
    open)
      ;;
    eval)
      code="$*"
      # check_opencli's live page probe evaluates a bare `1`; a healthy
      # browser must answer it before the fetcher is allowed to proceed.
      if [ "$code" = "1" ]; then
        echo 1
      elif [[ "$code" == *"location.href"* ]]; then
        echo "null"
      else
        echo '{"plan":null,"items":[],"updated_at":"2026-07-02T00:00:00.000Z"}'
      fi
      ;;
    *)
      echo "unexpected browser command: $cmd" >&2
      exit 1
      ;;
  esac
  exit 0
fi

echo "unexpected opencli args: $*" >&2
exit 1
SH

cat > "${TMP_ROOT}/bin/sleep" <<'SH'
#!/bin/bash
exit 0
SH

chmod +x "${TMP_ROOT}/bin/opencli" "${TMP_ROOT}/bin/sleep"

set +e
(
  cd "$TMP_ROOT"
  PATH="${TMP_ROOT}/bin:$PATH" \
  OPENCLI_LOCK_DIR="${TMP_ROOT}/opencli.lock.d" \
  bash ./fetch-grok-usage.sh >"${TMP_ROOT}/out.log" 2>"${TMP_ROOT}/err.log"
)
rc=$?
set -e

[ "$rc" -ne 0 ] || fail "empty extraction should exit non-zero"

jq -e '
  .error == "no usage items extracted; keeping previous snapshot" and
  .items[0].resets_info == "Resets Jul 1"
' "${TMP_ROOT}/.data/grok-usage.json" >/dev/null \
  || fail "error snapshot should preserve old items"

if [ -f "${TMP_ROOT}/.data/usage-history.db" ]; then
  count=$(sqlite3 "${TMP_ROOT}/.data/usage-history.db" "SELECT COUNT(*) FROM usage_log;")
else
  count=0
fi

[ "$count" = "0" ] || fail "empty extraction should not be logged"

echo "grok-empty-extraction.sh: passed"
