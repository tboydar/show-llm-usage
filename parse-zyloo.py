import sys
import json
import re
from datetime import datetime, timezone

def parse(text):
    out = {"plan": "Free", "items": [], "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    
    # Try to find plan name
    m_plan = re.search(r'Current plan\nActive\n(.*?)\n', text)
    if m_plan:
        out["plan"] = m_plan.group(1).strip()
        
    m_renews = re.search(r'Renews(.*?)\n', text)
    renews_str = m_renews.group(1).strip() if m_renews else ""
    
    items = []
    
    for m in re.finditer(r'([A-Za-z0-9.-]+)\n([0-9KMB.]+) used\nUnlimited', text):
        name = m.group(1).strip()
        used = m.group(2).strip()
        items.append({
            "label": name,
            "used_percentage": 0,
            "resets_info": used + " used"
        })
        
    for m in re.finditer(r'([A-Za-z0-9.-]+)\n[0-9A-Z.]+ / [0-9A-Z.]+ tokens\n.*?\n.*?\n(\d+)%', text):
        name = m.group(1).strip()
        pct = int(m.group(2).strip())
        items.append({
            "label": name,
            "used_percentage": pct,
            "resets_info": renews_str if renews_str else "N/A"
        })
        
    if not items:
        return None
        
    out["items"] = items
    return out

if __name__ == "__main__":
    text = sys.stdin.read()
    res = parse(text)
    if not res:
        sys.exit(1)
    json.dump(res, sys.stdout)
