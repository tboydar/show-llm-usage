#!/bin/bash
# Regression: Z.ai fetch must keep BOTH token windows (5h + weekly).
# The API returns two TOKENS_LIMIT entries: a 5-hour rolling window and a
# 7-day weekly window. They are distinct quota buckets, not duplicates —
# collapsing them hides an exhausted weekly quota behind a fresh 5h window.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_ROOT="$(mktemp -d /tmp/show-llm-usage-zai-dup.XXXXXX)"
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

cp "$SCRIPT_DIR/fetch-zai-usage.sh" "$TMP_ROOT/"
cp "$SCRIPT_DIR/_lib.sh" "$TMP_ROOT/"
mkdir -p "$TMP_ROOT/.data" "$TMP_ROOT/bin"

cat > "$TMP_ROOT/.data/keys.env" <<'EOF'
ZAI_API_KEY=test-key
EOF

# Fixture A: current real API shape — unit/number present, 5h entry has no
# nextResetTime (inactive rolling window), weekly entry 100% used.
cat > "$TMP_ROOT/bin/curl" <<'SH'
#!/bin/bash
cat <<'JSON'
{
  "code": 200,
  "data": {
    "level": "max",
    "limits": [
      { "type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 0 },
      { "type": "TOKENS_LIMIT", "unit": 6, "number": 1, "percentage": 100,
        "nextResetTime": 1785142526992 },
      { "type": "TIME_LIMIT", "unit": 5, "number": 1,
        "currentValue": 34, "usage": 4000, "remaining": 3966,
        "percentage": 1, "nextResetTime": 1787216126994 }
    ]
  }
}
JSON
SH
chmod +x "$TMP_ROOT/bin/curl"

(
  cd "$TMP_ROOT"
  PATH="$TMP_ROOT/bin:$PATH" \
  bash ./fetch-zai-usage.sh >/tmp/fetch-zai.log
)

FILE="$TMP_ROOT/.data/zai-usage.json"
[ -s "$FILE" ] || { echo "FAIL: $FILE missing/empty" >&2; exit 1; }

if jq -e '.items | length == 3' "$FILE" >/dev/null; then :; else
  echo "FAIL: expected 3 usage items (5h + 7d + monthly)" >&2
  cat "$FILE" >&2
  exit 1
fi

if jq -e '.items[0].label == "5h Token" and .items[0].percentage_used == 0' "$FILE" >/dev/null; then :; else
  echo "FAIL: first row should be 5h Token at 0%" >&2
  cat "$FILE" >&2
  exit 1
fi

if jq -e '.items[1].label == "7d Token" and .items[1].percentage_used == 100 and .items[1].resets_at_epoch == 1785142526992' "$FILE" >/dev/null; then :; else
  echo "FAIL: second row should be 7d Token at 100% with weekly reset" >&2
  cat "$FILE" >&2
  exit 1
fi

if jq -e '.items[2].label == "Monthly Tools"' "$FILE" >/dev/null; then :; else
  echo "FAIL: monthly label missing" >&2
  cat "$FILE" >&2
  exit 1
fi

# Fixture B: legacy shape without unit/number — classify by reset order
# (sooner reset = 5h window, later reset = weekly window).
cat > "$TMP_ROOT/bin/curl" <<'SH'
#!/bin/bash
cat <<'JSON'
{
  "code": 200,
  "data": {
    "level": "max",
    "limits": [
      { "type": "TOKENS_LIMIT", "percentage": 37, "nextResetTime": 1785142526992 },
      { "type": "TOKENS_LIMIT", "percentage": 49, "nextResetTime": 1784628040549 },
      { "type": "TIME_LIMIT", "currentValue": 34, "usage": 4000, "remaining": 3966,
        "percentage": 1, "nextResetTime": 1787216126994 }
    ]
  }
}
JSON
SH
chmod +x "$TMP_ROOT/bin/curl"

(
  cd "$TMP_ROOT"
  PATH="$TMP_ROOT/bin:$PATH" \
  bash ./fetch-zai-usage.sh >/tmp/fetch-zai.log
)

if jq -e '.items | length == 3' "$FILE" >/dev/null; then :; else
  echo "FAIL: legacy shape should also produce 3 items" >&2
  cat "$FILE" >&2
  exit 1
fi

if jq -e '.items[0].label == "5h Token" and .items[0].percentage_used == 49 and .items[0].resets_at_epoch == 1784628040549' "$FILE" >/dev/null; then :; else
  echo "FAIL: legacy sooner-reset entry should be 5h Token at 49%" >&2
  cat "$FILE" >&2
  exit 1
fi

if jq -e '.items[1].label == "7d Token" and .items[1].percentage_used == 37 and .items[1].resets_at_epoch == 1785142526992' "$FILE" >/dev/null; then :; else
  echo "FAIL: legacy later-reset entry should be 7d Token at 37%" >&2
  cat "$FILE" >&2
  exit 1
fi

echo "parse-zai-duplicate.sh: passed"
