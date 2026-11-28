# MiniMax

> **已停用（2026-08-10）**：訂閱已取消。fetcher 與這份文件保留供日後恢復或查閱；目前未列入 `Sources/main.swift` 的 `services[]`，UI 不顯示、自動 refresh 也不會執行。

## 概述

MiniMax 多模態 AI 平台，提供超過 10 種模型配額：

| 類型 | 模型 |
|------|------|
| 主力文字 | M*（M1/M2 系列） |
| 影片     | Hailuo / Hailuo-Fast |
| 語音     | speech |
| 圖像     | image |
| 音樂     | music-2.5 / music-2.6 / music-cover / music-lyrics |
| Coding plan 輔助 | cp-vlm / cp-search |

---

## 取得用量原理

呼叫官方 `mmx` CLI（MiniMax 自家工具）：

```bash
mmx quota show --output json --non-interactive --no-color --quiet
```

回傳 `model_remains[]`，每個 model 有：

- `current_interval_*` 欄位 → 5h 視窗用量
- `current_weekly_*` 欄位 → 週視窗用量（部分 model 有）
- `remains_time` / `weekly_remains_time` → 重置倒數（毫秒，需 // 1000）

`mmx` CLI 自己處理登入 / token，本工具只是透傳。

---

## 流程圖

```
┌────────────────────────────────────────────────────────────────────┐
│  fetch-minimax-usage.sh                                            │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  尋找 mmx binary：                                           │  │
│  │   1. command -v mmx                                          │  │
│  │   2. /opt/homebrew/bin/mmx     (Apple Silicon)               │  │
│  │   3. /usr/local/bin/mmx        (Intel)                       │  │
│  │  ※ launchd 啟動時 PATH 很乾淨，必須硬編碼 fallback           │  │
│  │  若都找不到 → write_error_json + exit                        │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  mmx quota show \                                            │  │
│  │    --output json --non-interactive --no-color --quiet        │  │
│  │  ※ --no-color 防 ANSI escape 破 JSON                         │  │
│  │  ※ --non-interactive 防止跳登入提示                          │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  回傳 JSON 結構：                                            │  │
│  │  {                                                           │  │
│  │    "base_resp": { "status_code": 0 },                        │  │
│  │    "model_remains": [                                        │  │
│  │      { "model_name": "MiniMax-M2",                           │  │
│  │        "current_interval_total_count": 100,                  │  │
│  │        "current_interval_usage_count": 23,                   │  │
│  │        "remains_time": 12000000,    ← 毫秒                   │  │
│  │        "current_weekly_total_count": 500,                    │  │
│  │        "current_weekly_usage_count": 67,                     │  │
│  │        "weekly_remains_time": 432000000 },                   │  │
│  │      { "model_name": "Hailuo-Fast", ... },                   │  │
│  │      ...                                                     │  │
│  │    ]                                                         │  │
│  │  }                                                           │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  python3 轉換：                                              │  │
│  │   - resets_sec = remains_time // 1000                        │  │
│  │   - pct_used = round(used / total * 100)                     │  │
│  │   - 同樣處理 weekly_*                                        │  │
│  │  寫入 .data/minimax-usage.json                               │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│              log_to_sqlite "minimax"                               │
└────────────────────────────────────────────────────────────────────┘
                               │
                               ▼
┌────────────────────────────────────────────────────────────────────┐
│  Swift UI 渲染（drawMiniMax in main.swift）                        │
│                                                                    │
│  分三層展示：                                                      │
│                                                                    │
│  Layer 1 — 主力文字模型（M* / M2）                                 │
│    5h  23/100  77% left  ↻3h 20m                                   │
│    [████████░░░░░░░░░░░░░░░░░░░]                                   │
│                                                                    │
│  Layer 2 — 「有使用」的次要模型（used > 0）                        │
│    Hailuo    5/20    75% left                                      │
│    speech    12/50   76% left                                      │
│    image     3/30    90% left                                      │
│                                                                    │
│  Layer 3 — 「閒置」模型（used == 0）摺疊兩行                       │
│    idle   Hailuo-F image cp-vlm cp-search           ← 非音樂類     │
│           m2.5 m2.6 cover lyrics                    ← 音樂類       │
└────────────────────────────────────────────────────────────────────┘
```

---

## UI 分層邏輯

`main.swift` 的 `drawMiniMax` 把所有 items 切成三組：

1. **主力文字模型**：label 含 `M*` / `M2` / `Text` → 一行 + 進度條（最顯眼）
2. **有使用且非主力**：每個 model 一行，依 `miniMaxShortLabel` 縮寫排序
3. **閒置模型**：摺疊成兩行，非音樂類在前、音樂類在後（避免主力文字模型被音樂雜訊淹沒）

`miniMaxShortLabel` 把長 model 名縮成 8 字內以對齊 mono font：

| 原始 | 顯示 |
|------|------|
| `MiniMax-Hailuo-2-Fast` | `Hailuo-F` |
| `MiniMax-Hailuo-2`      | `Hailuo`   |
| `speech-2.5-turbo`      | `speech`   |
| `music-2.6`             | `m2.6`     |
| `music-cover`           | `cover`    |

---

## 常見錯誤

| 錯誤 | 原因 |
|------|------|
| `mmx CLI not found` | 沒裝 mmx，或 launchd PATH 找不到 |
| `mmx quota show failed (exit N)` | 未登入、token 過期、網路斷線 |
| `parse failed (mmx output malformed)` | mmx 改了 schema |
| `base_resp.status_code != 0` | API 端錯誤（含於回應裡） |

---

## 參考

- `mmx` CLI 原始碼：<https://github.com/MiniMax-AI/cli>
- 安裝：跟著 README 走（一般 brew / curl 安裝腳本）
