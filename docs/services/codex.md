# OpenAI Codex

## 概述

OpenAI Codex 雲端 AI coding agent。配額分多種：

- **每週（primary_window，604800s）**：ChatGPT Pro 共用代理式用量（Codex / Work / agents 共用，不含一般 Chat）
- **5 小時（secondary_window）**：若 API 有回才顯示；**2026-07 起 Pro 常為 `null`（產品端已拿掉 5h）**
- **GPT-5.3-Codex-Spark**：獨立 add-on 視窗（同樣可能只有 weekly）
- **剩餘積分（credits）**：超限後可用點數

---

## 取得用量原理

優先走 **authenticated API**（比爬頁穩定）：

1. `opencli` 開已登入的 `chatgpt.com/#settings/Usage`
2. `GET /api/auth/session` → `accessToken`
3. `GET /backend-api/wham/usage`（Bearer token）
4. 把 `rate_limit.primary_window` / `secondary_window`、`additional_rate_limits[]`、`credits.balance` 映射成 `items[]`

`limit_window_seconds` 對應標籤：

| seconds | label |
|---------|--------|
| ≤ 6h (≈18000) | `5 小時使用情況限制`（或 Spark 前綴） |
| ≤ 10d (≈604800) | `每週用量上限` |

API 失敗時才 fallback 爬 `codex/cloud/settings/analytics#usage` 頁面文字（舊 regex）。

---

## 流程圖

```
┌────────────────────────────────────────────────────────────────────┐
│  fetch-codex-usage.sh                                              │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  opencli_lock_or_error  ← 共用鎖（Copilot/Kimi 也用）        │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  retry_opencli 2  ← daemon + extension 健康檢查              │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  opencli_goto                                                │  │
│  │   https://chatgpt.com/codex/cloud/settings/analytics#usage   │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│                      sleep 4   (SPA 渲染 + analytics 載入)         │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  opencli browser eval (從 mktemp tmpfile 讀 JS, 避 escape)   │  │
│  │                                                              │  │
│  │  匹配順序：                                                  │  │
│  │   1. /(\d+)%\s*(?:還剩|可用)/gi    ← 中文新舊版              │  │
│  │   2. label = 該 % 前 80 字元的最後一行 trim                  │  │
│  │   3. /重設時間\s*([^\n]+)/gi       ← 重置時間                │  │
│  │                                                              │  │
│  │  若中文都沒命中：                                            │  │
│  │   4. /(\d+)%\s*(?:remaining|available)/gi                    │  │
│  │   5. /Resets?\s*([^\n]+)/gi                                  │  │
│  │                                                              │  │
│  │  按順序 zip(items, resets) 配對                              │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  python3 解析 + 寫 JSON + log_to_sqlite                      │  │
│  │  ※ 若 items 為空且舊檔存在 → 不覆寫（保留好資料）            │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  恢復 frontmost app                                                │
└────────────────────────────────────────────────────────────────────┘
```

---

## 輸出 JSON

```json
{
  "items": [
    { "label": "每週用量上限", "remaining": 97, "resets_at": "2026年7月20日 上午2:58", "window_seconds": 604800 },
    { "label": "GPT-5.3-Codex-Spark 每週用量上限", "remaining": 100, "resets_at": "…", "window_seconds": 604800 },
    { "label": "剩餘積分", "remaining": 161, "resets_at": null, "credits_balance": 161.077 }
  ],
  "plan": "pro",
  "credits": 161.077,
  "source": "wham/usage",
  "updated_at": "2026-07-13T00:00:00Z"
}
```

若 API 仍回 `secondary_window`，會多一列 `5 小時使用情況限制`（插在 weekly 之前）。

---

## UI 顯示

```
Weekly    97% left  ↻07/20 02:58
[█░░░░░░░░░░░░░░░░░░░░░░░░░░░░]
Spark wk  100% left  ↻…
[░░░░░░░░░░░░░░░░░░░░░░░░░░░░░]
Credits  161
```

---

## 常見錯誤

| 錯誤 | 原因 |
|------|------|
| `data extraction failed` | session/API 都失敗，且頁面 scrape 也空 |
| 沒有 5h 列 | **正常**：Pro agentic `secondary_window` 目前為 null |
| `opencli automation window busy` | Copilot / Kimi 正在跑 |
| `browser extension disconnected` | Browser Bridge 斷線 |
