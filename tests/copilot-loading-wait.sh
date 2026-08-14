#!/bin/bash
# Regression: Copilot extraction must wait for the React usage card before eval.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-copilot-wait.XXXXXX)"
trap 'rm -rf "$TMP_ROOT"' EXIT

cp "$SCRIPT_DIR/fetch-copilot-usage.sh" "$TMP_ROOT/"
cp "$SCRIPT_DIR/_lib.sh" "$TMP_ROOT/"
mkdir -p "$TMP_ROOT/.data" "$TMP_ROOT/bin"

cat > "$TMP_ROOT/bin/opencli" <<'SH'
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
    open)
      ;;
    wait)
      touch "$TEST_ROOT/react-ready"
      ;;
    eval)
      # check_opencli's live page probe evaluates a bare `1`; a healthy
      # browser must answer it before the fetcher is allowed to proceed.
      if [ "$*" = "1" ]; then
        echo 1
      elif [ -f "$TEST_ROOT/react-ready" ]; then
        echo '{"used":5902,"total":7000,"remaining":1098,"used_percentage":84,"billed_cost":0,"reset_days":12,"reset_date":"Aug 1, 2026","items":[{"label":"Premium","used":5902,"total":7000,"used_percentage":84,"remaining":1098,"reset_days":12,"reset_label":"Aug 1, 2026"}],"updated_at":"2026-07-20T04:00:00.000Z"}'
      else
        echo 'null'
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

cat > "$TMP_ROOT/bin/osascript" <<'SH'
#!/bin/bash
echo "TestApp"
exit 0
SH

chmod +x "$TMP_ROOT/bin/opencli" "$TMP_ROOT/bin/osascript"

(
  cd "$TMP_ROOT"
  PATH="$TMP_ROOT/bin:$PATH" \
  TEST_ROOT="$TMP_ROOT" \
  OPENCLI_LOCK_DIR="$TMP_ROOT/opencli.lock.d" \
  bash ./fetch-copilot-usage.sh >/dev/null
)

jq -e '
  .used == 5902 and
  .total == 7000 and
  .reset_days == 12 and
  .reset_date == "Aug 1, 2026" and
  (.error == null)
' "$TMP_ROOT/.data/copilot-usage.json" >/dev/null

echo "copilot-loading-wait.sh: passed"
