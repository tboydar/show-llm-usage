#!/bin/bash
# Unit tests for Codex wham/usage → items mapping (Python mirror of fetch JS).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

python3 << 'PY'
import json
from datetime import datetime

def label_for_window(seconds, spark_name=None):
    prefix = (str(spark_name).strip() + " ") if spark_name else ""
    if seconds and seconds <= 6 * 3600:
        return prefix + "5 小時使用情況限制"
    if seconds and seconds <= 10 * 86400:
        return prefix + "每週用量上限"
    return prefix + "用量上限"

def map_window(w, label):
    if not w:
        return None
    used = float(w.get("used_percent") or 0)
    remaining = max(0, min(100, round(100 - used)))
    resets_at = None
    if w.get("reset_at"):
        d = datetime.fromtimestamp(w["reset_at"])
        ap = "上午" if d.hour < 12 else "下午"
        h12 = d.hour % 12 or 12
        resets_at = f"{d.year}年{d.month}月{d.day}日 {ap}{h12}:{d.minute:02d}"
    return {"label": label, "remaining": remaining, "resets_at": resets_at}

def push_windows(items, rl, spark_name=None):
    if not rl:
        return
    sec = rl.get("secondary_window")
    pri = rl.get("primary_window")
    if sec:
        items.append(map_window(sec, label_for_window(sec.get("limit_window_seconds"), spark_name)))
    if pri:
        items.append(map_window(pri, label_for_window(pri.get("limit_window_seconds"), spark_name)))

def parse_wham(usage):
    items = []
    push_windows(items, usage.get("rate_limit"), None)
    for extra in usage.get("additional_rate_limits") or []:
        name = extra.get("limit_name") or "Extra"
        push_windows(items, extra.get("rate_limit"), name)
    credits = None
    bal = (usage.get("credits") or {}).get("balance")
    if bal is not None:
        credits = round(float(bal), 3)
        items.append({"label": "剩餘積分", "remaining": max(0, round(float(bal))), "resets_at": None, "credits_balance": credits})
    return items, credits

# --- no 5h (current Pro) ---
no5h = {
  "plan_type": "pro",
  "rate_limit": {
    "primary_window": {"used_percent": 3, "limit_window_seconds": 604800, "reset_at": 1784487504},
    "secondary_window": None,
  },
  "additional_rate_limits": [{
    "limit_name": "GPT-5.3-Codex-Spark",
    "rate_limit": {
      "primary_window": {"used_percent": 0, "limit_window_seconds": 604800, "reset_at": 1784505571},
      "secondary_window": None,
    },
  }],
  "credits": {"balance": "161.0773500000"},
}
items, credits = parse_wham(no5h)
labels = [i["label"] for i in items]
assert "5 小時使用情況限制" not in labels, labels
assert any("每週用量上限" == l for l in labels), labels
assert any("Spark" in l and "每週" in l for l in labels), labels
assert any(l == "剩餘積分" for l in labels), labels
assert items[0]["remaining"] == 97, items[0]
assert credits == 161.077, credits

# --- with 5h secondary ---
with5h = {
  "rate_limit": {
    "primary_window": {"used_percent": 26, "limit_window_seconds": 604800, "reset_at": 1784000000},
    "secondary_window": {"used_percent": 12, "limit_window_seconds": 18000, "reset_at": 1783900000},
  },
  "additional_rate_limits": [{
    "limit_name": "GPT-5.3-Codex-Spark",
    "rate_limit": {
      "primary_window": {"used_percent": 10, "limit_window_seconds": 604800, "reset_at": 1784000000},
      "secondary_window": {"used_percent": 5, "limit_window_seconds": 18000, "reset_at": 1783900000},
    },
  }],
  "credits": {"balance": "10.5"},
}
items2, _ = parse_wham(with5h)
labels2 = [i["label"] for i in items2]
assert labels2[0] == "5 小時使用情況限制", labels2
assert items2[0]["remaining"] == 88, items2[0]
assert any(l == "每週用量上限" for l in labels2), labels2
assert any("Spark" in l and "5 小時" in l for l in labels2), labels2

print("parse-codex-wham: OK")
PY
