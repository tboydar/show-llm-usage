#!/usr/bin/env python3
"""ollama (Ollama Pro) Cloud Usage settings page text -> usage JSON.

Reads the dashboard page innerText on stdin, writes the generic usage JSON
(consumed by Sources/main.swift's parseGenericItems) on stdout. Exits non-zero
when no usage windows are found — e.g. a login redirect — so the caller can
keep the previous good snapshot instead of overwriting it with nothing.

Note: the page's innerText runs windows together with no separator, e.g.
"Resets in 25 minutesWeekly usage". Slicing each window's block at the next
window label keeps a reset duration from absorbing the following label.
"""
import json
import re
import sys
from datetime import datetime, timezone

# (page label, output label) in display order: session then weekly.
WINDOWS = [
    ("Session usage", "Session"),
    ("Weekly usage", "Weekly"),
]


def parse(text):
    items = []
    for page_label, label in WINDOWS:
        start = text.find(page_label)
        if start < 0:
            continue
        rest = text[start + len(page_label):]
        cut = len(rest)
        for other, _ in WINDOWS:
            if other == page_label:
                continue
            j = rest.find(other)
            if 0 <= j < cut:
                cut = j
        block = rest[:cut]
        pct_m = re.search(r"(\d+(?:\.\d+)?)\s*%", block)
        if not pct_m:
            continue
        reset_m = re.search(r"Resets in\s*([^\n]+)", block)
        items.append({
            "label": label,
            # Page shows decimals ("0.8% used"); Swift reads an Int field.
            "used_percentage": round(float(pct_m.group(1))),
            "resets_info": reset_m.group(1).strip() if reset_m else "",
        })
    return items


def main():
    items = parse(sys.stdin.read())
    if not items:
        sys.stderr.write("parse-ollama: no usage windows found\n")
        sys.exit(1)
    out = {
        "plan": "Pro",
        "items": items,
        "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }
    json.dump(out, sys.stdout, ensure_ascii=False)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
