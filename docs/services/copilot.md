# GitHub Copilot

## 概述

GitHub AI 程式碼助理，計費單位為 Premium Request Unit（PRU）／AI credits。GitHub 沒有提供公開的 quota API，所以本工具用 `opencli`（瀏覽器自動化）讀取已登入的 billing usage 頁面。

目前目標頁是：

```
https://github.com/settings/billing/ai_usage
```

---

## 取得用量原理

`fetch-copilot-usage.sh` 導航到 usage 頁後，等待 `[data-testid="credit-usage-card"]` 出現，再用 `document.body.innerText` 讀取卡片內容。parser 同時支援新版與舊版文字格式：

1. 新版：`X / Y AI credits` → 已用 / 額度
2. 舊版：`X of Y included` → 已用 / 額度
3. `Resets in N days on DATE` → 重置倒數天數 + 日期
4. `$X.XX / $0.00 budget` → 超額費用

若卡片中出現多個 usage 區塊，會放入 `items[]` 去重後保存；目前 Swift UI 只畫第一個 primary item。

---

## 流程圖

```
┌────────────────────────────────────────────────────────────────────┐
│  fetch-copilot-usage.sh                                            │
│                                                                    │
│  opencli_lock_or_error  ← 取得 opencli 共用鎖                       │
│         │                                                          │
│         ▼                                                          │
│  retry_opencli 2        ← daemon + extension + live page probe     │
│         │ 失敗 → write_error_json + exit                           │
│         ▼                                                          │
│  opencli_goto https://github.com/settings/billing/ai_usage         │
│         │                                                          │
│         ▼                                                          │
│  wait selector [data-testid="credit-usage-card"] (15s)             │
│         │ 失敗 → "usage card did not load"                         │
│         ▼                                                          │
│  browser eval:                                                     │
│    - scope = credit-usage-card innerText（fallback: body）         │
│    - parse X / Y AI credits                                        │
│    - parse X of Y included                                         │
│    - parse reset days/date + billed cost                           │
│    - return JSON                                                   │
│         │                                                          │
│         ▼                                                          │
│  python3 validate: 必須有 numeric used/total 且 items 非空         │
│         │                                                          │
│         ▼                                                          │
│  寫入 .data/copilot-usage.json → log_to_sqlite "copilot"           │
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
  "items": [
    {
      "label": "Premium",
      "used": 234,
      "total": 1500,
      "used_percentage": 16,
      "remaining": 1266,
      "reset_days": 12,
      "reset_label": "May 12, 2026"
    }
  ],
  "updated_at": "2026-04-30T08:55:00Z"
}
```

`label` 會正規化常見區塊名稱（例如 `Premium`、`AI Credits`）；過長或空 label 會 fallback 為 `Premium 月用量`。

---

## UI 顯示

目前 `drawCopilotSection` 只使用 root 的 primary 欄位（也就是 `items[0]` 對應的資料）：

```
PRU  234/1500 used  ↻12d  05/12
[████░░░░░░░░░░░░░░░░░░░░░░░░░]
```

進度條以**已用百分比**著色；文字顏色依剩餘比例變化（綠 / 橙 / 紅）。點 usage row 會開 `https://github.com/settings/billing/ai_usage`。

---

## 常見錯誤

| 錯誤 | 原因 |
|------|------|
| `opencli daemon not running` | 沒啟動 opencli daemon |
| `browser extension disconnected` | Browser Bridge extension 沒連 |
| `usage card did not load` | 未登入 GitHub、頁面載入太慢，或 GitHub 改了 testid |
| `data extraction failed (page layout may have changed)` | browser eval 無結果或頁面大改版 |
| `no usage items extracted; keeping previous snapshot` | 頁面有回應但 parser 對不到任何用量區塊 |
| `opencli automation window busy; fetch skipped` | 其他 opencli fetcher 正在使用共享自動化視窗 |

---

## 注意事項

- GitHub 曾改過 usage 頁格式，因此 parser 同時保留新舊兩種 regex；fixture regression 在 `tests/parse-copilot-current.sh`。
- root 欄位保留給 Swift UI primary row；`items[]` 供日後擴充多 row UI 或 dashboard 使用。
