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
│  opencli_lock_or_error  ← 共用鎖（所有 opencli fetcher 共用）       │
│         │                                                          │
│         ▼                                                          │
│  retry_opencli 2        ← daemon + extension 健康檢查               │
│         │ 失敗 → write_error_json + exit                           │
│         ▼                                                          │
│  opencli_goto https://chatgpt.com/#settings/Usage                  │
│  sleep 3                ← 只需要 chatgpt.com origin 與登入 cookie   │
│         │                                                          │
│         ▼                                                          │
│  browser eval（從 mktemp tmpfile 讀 JS）：                         │
│                                                                    │
│    Primary path: authenticated API                                 │
│      1. GET /api/auth/session → accessToken                        │
│      2. GET /backend-api/wham/usage（Bearer token）                │
│      3. rate_limit.primary/secondary_window → items[]              │
│      4. additional_rate_limits[] → Spark 等 add-on rows            │
│      5. credits.balance →「剩餘積分」row                            │
│      6. source = "wham/usage"                                      │
│                                                                    │
│    若 session/API 任一步失敗：                                     │
│      fallback 到 codex/cloud/settings/analytics#usage              │
│      用舊版中文/英文 regex 爬頁面文字，source = "page-scrape"       │
│         │                                                          │
│         ▼                                                          │
│  python3 驗證 + 寫 JSON：                                          │
│    - 去掉 opencli 可能在 JSON 後附加的 CLI banner                  │
│    - items 為空且舊檔存在 → 不覆寫（保留好資料）                   │
│         │                                                          │
│         ▼                                                          │
│  log_to_sqlite "codex" → 恢復 frontmost app                        │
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
