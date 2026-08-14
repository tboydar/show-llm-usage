#!/bin/bash
# Validate Kimi sanitizer keeps only valid percentage entries.

set -euo pipefail

python3 - <<'PY'
import json
import re

sample = {
    "plan": "Pro",
    "items": [
        {"label": "Rate", "used_percentage": 10, "resets_info": "5 分鐘後重置"},
        {"label": "Bad", "used_percentage": 120, "resets_info": "N/A"},
        {"label": "Negative", "used_percentage": -1, "resets_info": "N/A"},
        {"label": "String", "used_percentage": "12", "resets_info": "10 分鐘後重置"},
        {"label": "NoPct", "used_percentage": "n/a", "resets_info": "1 小時後重置"},
    ]
}


def sanitize(item):
    p = item.get('used_percentage')
    if isinstance(p, str):
        m = re.search(r'-?\d+(?:\.\d+)?', p.replace('%', '').replace('％', '').replace(',', '').strip())
        if not m:
            return None
        p = float(m.group(0))
    elif not isinstance(p, (int, float)):
        return None
    try:
        p = int(float(p))
    except (TypeError, ValueError):
        return None
    if not (0 <= p <= 100):
        return None
    item['used_percentage'] = p
    return item

items = sample.get('items', []) or []
clean = [i for i in (sanitize(i.copy()) for i in items) if i]

if len(clean) != 2:
    raise SystemExit(f"expected 2 valid items, got {len(clean)}")

vals = {item['label']: item['used_percentage'] for item in clean}
if vals != {"Rate": 10, "String": 12}:
    raise SystemExit(f"unexpected sanitized values: {vals}")

print("parse-kimi-sanitized.sh: passed")
PY
