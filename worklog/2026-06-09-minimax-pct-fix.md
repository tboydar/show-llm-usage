# 2026-06-09 MiniMax 用量百分比修正

## Problem

MiniMax 區塊顯示完全錯誤的用量數字：
- `video` 顯示 **100% used**（實際 0% used，quota 全滿）
- `general` **完全不顯示**（主力文字模型消失）

| model | 修前 pct_used | 修後 pct_used | API remaining_percent |
|-------|-------------|-------------|----------------------|
| general (5h) | 0% | **4%** | 96 |
| video (5h) | **100%** | 0% | 100 |
| video (weekly) | **100%** | 0% | 100 |

## Root Cause

Schema 版本漂移：

```
舊 REST endpoint (api.minimax.io/coding_plan/remains)
  current_interval_usage_count = 已用量（真實 used）
  current_interval_total_count = 配額上限（真實 total）
  pct_used = used / total * 100  ← 正確

↓ 換用 mmx quota show CLI (mmx 1.0.16)

新 mmx CLI schema
  current_interval_usage_count == current_interval_total_count（互相相等，非 used/limit）
  新增 current_interval_remaining_percent (0–100) ← 權威訊號
  pct_used = used / total * 100  ← 已失效，算出錯誤值
```

commit `c19b4e7`（2026-04-04）換用 `mmx` CLI 時沿用舊算法，導致 video（3/3 → 100% used）反轉、general（0/0 → 0%）消失。

## Fix

### `fetch-minimax-usage.sh`

改用 `*_remaining_percent` 計算百分比，count-based fallback 保留供 API rollback：

```python
# Before
pct_used = round(used / total * 100) if total > 0 else 0

# After
irp = m.get('current_interval_remaining_percent')
pct_used = (100 - irp) if irp is not None else (round(used / total * 100) if total > 0 else 0)
```

同樣處理 `weekly_pct_used`。

### `Sources/main.swift` — `drawMiniMax`

三處修正：

1. **主力模型偵測**加 `general`（mmx CLI 用此名稱取代 `MiniMax-M2`）：
   ```swift
   // Before
   items.first { $0.label.contains("M*") || $0.label.contains("M2") || $0.label.contains("Text") }
   // After
   items.first { ... || $0.label.lowercased() == "general" }
   ```

2. **主力行 count 改條件顯示**（`total==0` 時省略 `0/0`）：
   ```swift
   let countStr = m.total > 0 ? String(format: "%d/%d  ", m.used, m.total) : ""
   String(format: "5h  %@%d%% left  %@", countStr, pctRemain, resetSuffix)
   ```

3. **active/idle 分類改用 pctUsed**（不再依賴不可靠的 count 欄位）：
   ```swift
   // Before
   nonText filtered by: total > 0
   active = nonText.filter { $0.used > 0 }
   idle   = nonText.filter { $0.used == 0 }

   // After
   nonText no total guard (general excluded by name)
   active = nonText.filter { $0.pctUsed > 0 || $0.weeklyPctUsed > 0 }
   idle   = nonText.filter { $0.pctUsed == 0 && $0.weeklyPctUsed == 0 }
   ```

## Verification

Live app screenshot confirms:

- `MiniMax` header + `general` age label ✅
- `5h  96% left  ↻1h 21m  06/09 13:01` ✅（4% used → 96% left）
- 綠色 progress bar（細，代表 4% used）✅
- `video` 不在 active 行（0% used → idle）✅
- 無 `0/0` count 字串 ✅

## Commits

- `fix: use remaining_percent for MiniMax pct_used; fix general model detection in UI`

## Files Changed

| 檔案 | 改動 |
|------|------|
| `fetch-minimax-usage.sh` | pct_used/weekly_pct_used 改用 remaining_percent |
| `Sources/main.swift` | drawMiniMax: general 偵測 + count 條件顯示 + active/idle 改 pctUsed |
