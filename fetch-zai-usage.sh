#!/bin/bash
# Fetch Z.ai (智譜 AI/GLM) usage via REST API
# Output: .data/zai-usage.json

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/zai-usage.json"
SERVICE="zai"

source "${DATA_DIR}/keys.env" 2>/dev/null
if [ -z "$ZAI_API_KEY" ]; then
  msg="ZAI_API_KEY not set"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

RESPONSE=$(curl -s --max-time 10 \
  -H "Authorization: Bearer $ZAI_API_KEY" \
  "https://api.z.ai/api/monitor/usage/quota/limit")

if [ -z "$RESPONSE" ]; then
  msg="API request failed"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

echo "$RESPONSE" | python3 -c "
import sys, json

d = json.load(sys.stdin)
if d.get('code') != 200:
    print(f'Error: {d}', file=sys.stderr)
    sys.exit(1)

data = d.get('data', {})
limits = data.get('limits', [])
level = data.get('level', '')

result = {'plan': level, 'items': [], 'updated_at': __import__('datetime').datetime.utcnow().strftime('%Y-%m-%dT%H:%M:%SZ')}

# API returns two TOKENS_LIMIT entries: a 5-hour rolling window and a
# 7-day weekly window. They are distinct quota buckets — keep both.
# Classify by unit/number when present (unit 3 = hours, unit 6 = weeks);
# otherwise fall back to reset order (sooner reset = shorter window).
def window_secs(lim):
    unit = lim.get('unit')
    number = lim.get('number')
    if unit == 3:
        return number * 3600
    if unit == 6:
        return number * 7 * 86400
    return None

token_entries = [lim for lim in limits if lim.get('type') == 'TOKENS_LIMIT']
unknown = [lim for lim in token_entries if window_secs(lim) is None]
unknown.sort(key=lambda lim: lim.get('nextResetTime', 0))
fallback_label = {}
for i, lim in enumerate(unknown):
    fallback_label[id(lim)] = '5h Token' if i == 0 else '7d Token'

def token_label(lim):
    secs = window_secs(lim)
    if secs is None:
        return fallback_label[id(lim)]
    return '7d Token' if secs >= 86400 else '5h Token'

# Dedupe same-window duplicates: keep the constraining entry
# (highest percentage; then prefer an active reset; then soonest reset).
buckets = {}
for lim in token_entries:
    label = token_label(lim)
    key = (-lim.get('percentage', 0), lim.get('nextResetTime', 0) <= 0,
           lim.get('nextResetTime', 0))
    if label not in buckets or key < buckets[label][0]:
        buckets[label] = (key, lim)

for label in ('5h Token', '7d Token'):
    if label in buckets:
        lim = buckets[label][1]
        result['items'].append({
            'label': label,
            'remaining': 100 - lim.get('percentage', 0),
            'percentage_used': lim.get('percentage', 0),
            'resets_at_epoch': lim.get('nextResetTime', 0)
        })

for lim in limits:
    if lim.get('type', '') != 'TIME_LIMIT':
        continue
    usage = lim.get('currentValue', 0)
    total = lim.get('usage', 0)
    remaining = lim.get('remaining', 0)
    result['items'].append({
        'label': 'Monthly Tools',
        'used': usage,
        'total': total,
        'remaining': remaining,
        'percentage_used': lim.get('percentage', 0),
        'resets_at_epoch': lim.get('nextResetTime', 0)
    })

with open('${EXPORT_FILE}', 'w') as f:
    json.dump(result, f, indent=2, ensure_ascii=False)

for item in result['items']:
    r = item.get('remaining', 100 - item.get('percentage_used', 0))
    print(f\"  {item['label']}: {r} left\")
"

log_to_sqlite "$SERVICE" "$EXPORT_FILE"
