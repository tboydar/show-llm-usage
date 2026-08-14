#!/bin/bash
# Unit test for the Grok DOM extractor embedded in fetch-grok-usage.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

JS_CODE=$(
  awk '
    /^cat > "\$JS_FILE" << '\''JSEOF'\''/ { in_js = 1; next }
    /^JSEOF$/ { in_js = 0 }
    in_js { print }
  ' "${SCRIPT_DIR}/fetch-grok-usage.sh"
)

run_case() {
  local text="$1"
  node - "$JS_CODE" "$text" <<'NODE'
const code = process.argv[2];
const text = process.argv[3];
global.document = { body: { innerText: text }, querySelectorAll: () => [] };
const result = JSON.parse(eval(code));
console.log(JSON.stringify(result));
NODE
}

run_shadow_meter_case() {
  node - "$JS_CODE" <<'NODE'
const code = process.argv[2];
const meter = { getAttribute: name => name === 'aria-label' ? '0%' : null };
const card = {
  innerText: '每週 SuperGrok Heavy 限制\n已使用\n重設於2026年7月26日 晚上9:39',
  parentElement: null,
  querySelector: selector => selector.includes('aria-label') ? meter : null,
};
const headingParent = { innerText: '每週 SuperGrok Heavy 限制', parentElement: card, querySelector: () => null };
const heading = { innerText: '每週 SuperGrok Heavy 限制', parentElement: headingParent, querySelector: () => null };
global.document = {
  body: { innerText: '使用情況\n每週 SuperGrok Heavy 限制\n已使用\n重設於2026年7月26日 晚上9:39' },
  querySelectorAll: selector => selector === 'h3' ? [heading] : [],
};
const result = JSON.parse(eval(code));
console.log(JSON.stringify(result));
NODE
}

english=$(run_case $'Usage\nFree credits with SuperGrok Heavy\n18% used · Resets Jul 1')
chinese=$(run_case $'使用情況\n隨 SuperGrok Heavy 附贈免費點數\n18% 已使用 · 重設於 Jul 1')
# Fresh cycle: page shows "No usage yet" / "尚無用量" with no meter → synthesize 0%.
no_usage_en=$(run_case $'Usage\nNo usage yet\nStart using the credits included with your SuperGrok Heavy subscription.')
no_usage_zh=$(run_case $'使用情況\n使用情況\n尚無用量\n開始使用您的 SuperGrok Heavy 訂閱所包含的點數。')
split_zh=$(run_case $'使用情況\n每週 SuperGrok Heavy 限制\n11%\n已使用\n重設於2026年7月12日 晚上9:39\nGrok Build\n10%\n對話\n1%\n額外使用額度')
shadow_meter=$(run_shadow_meter_case)

echo "$english" | jq -e '.plan == "SuperGrok Heavy" and .items[0].used_percentage == 18 and (.items[0].resets_info | contains("Jul 1"))' >/dev/null
echo "$chinese" | jq -e '.plan == "SuperGrok Heavy" and .items[0].used_percentage == 18 and (.items[0].resets_info | contains("Jul 1"))' >/dev/null
echo "$no_usage_en" | jq -e '.plan == "SuperGrok Heavy" and .items[0].used_percentage == 0' >/dev/null
echo "$no_usage_zh" | jq -e '.plan == "SuperGrok Heavy" and .items[0].used_percentage == 0' >/dev/null
echo "$split_zh" | jq -e '.plan == "SuperGrok Heavy" and (.items | length == 1) and .items[0].label == "Weekly" and .items[0].used_percentage == 11 and (.items[0].resets_info | contains("2026年7月12日"))' >/dev/null
echo "$shadow_meter" | jq -e '.plan == "SuperGrok Heavy" and (.items | length == 1) and .items[0].label == "Weekly" and .items[0].used_percentage == 0 and (.items[0].resets_info | contains("2026年7月26日"))' >/dev/null

echo "parse-grok-localized.sh: passed"
