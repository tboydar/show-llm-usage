#!/bin/bash
# Unit test for the Copilot DOM extractor embedded in fetch-copilot-usage.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

JS_CODE=$(
  awk '
    /^cat > "\$JS_FILE" << '\''JSEOF'\''/ { in_js = 1; next }
    /^JSEOF$/ { in_js = 0 }
    in_js { print }
  ' "$SCRIPT_DIR/fetch-copilot-usage.sh"
)

node - "$JS_CODE" <<'NODE' | jq -e '
  .used == 5902 and
  .total == 7000 and
  .used_percentage == 84 and
  .reset_days == 12 and
  .reset_date == "Aug 1, 2026" and
  (.items | length == 1) and
  .items[0].label == "Premium"
' >/dev/null
const code = process.argv[2];
const cardText = [
  'Included credits',
  'Copilot Pro Plus',
  '5,902',
  '/ 7,000 AI credits',
  'Resets in 12 days on Aug 1, 2026',
].join('\n');
global.document = {
  body: { innerText: `${cardText}\nAdditional usage\n$0\n/ $0 budget` },
  querySelector: selector => selector.includes('credit-usage-card')
    ? { innerText: cardText }
    : null,
};
console.log(eval(code));
NODE

echo "parse-copilot-current.sh: passed"
