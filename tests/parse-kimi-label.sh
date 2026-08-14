#!/bin/bash
# Validate the Kimi extraction JS picks quota headings as labels, not the
# percentage line. Regression guard for labels coming out as "56%" / "0%".

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
FIXTURE="${SCRIPT_DIR}/fixtures/kimi-console.txt"

command -v node >/dev/null 2>&1 || {
  echo "parse-kimi-label.sh: skipped (node not installed)"
  exit 0
}

# Pull the browser-eval snippet straight out of the fetcher so the test can
# never drift from what actually runs against the page.
JS_BODY=$(awk '/<< .JSEOF.$/{f=1;next} /^JSEOF$/{f=0} f' "${REPO_DIR}/fetch-kimi-usage.sh")
if [ -z "$JS_BODY" ]; then
  echo "parse-kimi-label.sh: FAILED to extract JS from fetch-kimi-usage.sh" >&2
  exit 1
fi

RUNNER=$(mktemp /tmp/kimi-label-test.XXXXXX.js)
trap 'rm -f "$RUNNER"' EXIT
{
  echo "const fs = require('fs');"
  echo "const pageText = fs.readFileSync(process.argv[2], 'utf8');"
  echo "globalThis.document = { body: { innerText: pageText } };"
  echo "const out = JSON.parse("
  echo "$JS_BODY"
  echo ");"
  cat <<'CHECKS'
const fail = (msg) => { console.error('parse-kimi-label.sh: ' + msg); process.exit(1); };

if (out.items.length !== 2) fail(`expected 2 items, got ${out.items.length}`);

const labels = out.items.map((i) => i.label);
const expected = ['本週用量', '頻率限制明細'];
if (JSON.stringify(labels) !== JSON.stringify(expected)) {
  fail(`unexpected labels: ${JSON.stringify(labels)}`);
}

for (const item of out.items) {
  if (/^\d+(\.\d+)?%$/.test(item.label)) fail(`label is a percentage: ${item.label}`);
}

const pcts = out.items.map((i) => i.used_percentage);
if (JSON.stringify(pcts) !== JSON.stringify([56, 0])) {
  fail(`unexpected percentages: ${JSON.stringify(pcts)}`);
}

if (out.items[0].resets_info !== '1d 1h 30min後重置') {
  fail(`unexpected resets_info: ${out.items[0].resets_info}`);
}

if (out.plan !== 'Allegro') fail(`unexpected plan: ${out.plan}`);

console.log('parse-kimi-label.sh: passed');
CHECKS
} > "$RUNNER"

node "$RUNNER" "$FIXTURE"
