# GitHub Copilot

## 概述

GitHub AI 程式碼助理，計費單位為 Premium Request Unit（PRU）。Pro+ 方案每月 1,500 PRU。

GitHub 沒有提供公開的 quota API，所以本工具用 `opencli`（瀏覽器自動化）登入後爬 settings 頁面文字。

---

## 取得用量原理

Copilot 用量頁面是 React SPA，需要登入 cookie 才能看見。`opencli` 控制使用者已登入的瀏覽器分頁，導航至設定頁，再用 `document.body.innerText` + 正則表達式抽出三個欄位：

1. `X of Y included` → 已用 / 額度
2. `resets in N days on DATE` → 重置倒數天數 + 日期
3. `Billed premium requests $X.XX` → 超額費用

---

## 流程圖

```
┌────────────────────────────────────────────────────────────────────┐
│  fetch-copilot-usage.sh                                            │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  opencli_lock_or_error  ← 取得 opencli 共用鎖（與 Codex/Kimi│  │
│  │                          序列化，防止搶佔自動化視窗）        │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               │                                    │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  retry_opencli 2  ← 確認 daemon + extension 連線（兩次重試） │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               │ 失敗 → write_error_json + exit     │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  opencli_goto                                                │  │
│  │     https://github.com/settings/billing/premium_requests_usage│ │
│  │  （已登入時直接 location.href，無新窗）                      │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               │                                    │
│                               ▼                                    │
│                      sleep 3   (等 SPA 渲染)                       │
│                               │                                    │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  opencli browser eval "...JS..."                             │  │
│  │                                                              │  │
│  │  JS:                                                         │  │
│  │    const text = document.body.innerText;                     │  │
│  │    const idx = text.lastIndexOf('Premium request analytics');│  │
│  │    const section = text.substring(idx);                      │  │
│  │                                                              │  │
│  │    section.match(/([\d,]+)\nof ([\d,]+) included/)           │  │
│  │            → used / total                                    │  │
│  │    section.match(/resets in (\d+) days? on (.+?)\./i)        │  │
│  │            → reset_days / reset_date                         │  │
│  │    section.match(/Billed premium requests\n\$([\d.]+)/)      │  │
│  │            → billed_cost                                     │  │
│  │                                                              │  │
│  │  return JSON.stringify({...});                               │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               │                                    │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  python3 解析 JSON 並寫入 .data/copilot-usage.json           │  │
│  │  log_to_sqlite "copilot" → .data/usage-history.db            │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               │                                    │
│                               ▼                                    │
│  恢復原 frontmost app（避免奪焦）                                  │
└────────────────────────────────────────────────────────────────────┘
```

---

## 輸出 JSON

```json
{
  "used": 234,
  "total": 1500,
  "remaining": 1266,
  "used_percentage": 16,
  "billed_cost": 0,
  "reset_days": 12,
  "reset_date": "May 12, 2026",
  "updated_at": "2026-04-30T08:55:00Z"
}
```

---

## UI 顯示

`PRU` 解析結果以 `rows[]` 呈列，可同時顯示多個用量區段（例如 Premium、AI Credits 或其他額度區塊）。每一列都會有自己的使用率與重置資訊。

```
PRU  234/1500 used  ↻12d (May 12)
Premium  50/300 used  ↻12d (May 12)
[████░░░░░░░░░░░░░░░░░░░░░░░░░]
```

剩餘比例 → 進度條顏色（綠 / 橙 / 紅）。

---

## 常見錯誤

| 錯誤 | 原因 |
|------|------|
| `opencli daemon not running` | 沒啟動 opencli daemon |
| `browser extension disconnected` | Browser Bridge extension 沒連 |
| `data extraction failed (page layout may have changed)` | GitHub 改版 → 正則對不到 |
| `opencli automation window busy; fetch skipped` | Codex / Kimi 正在跑，等下一輪 |
