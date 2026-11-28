# Z.ai（智譜 AI / GLM）

## 概述

中國 AI 平台「智譜清言」的 GLM 系列 API。提供：

- **TOKENS_LIMIT** × 2（5h 滾動視窗 + 7d 每週 token 用量）
- **TIME_LIMIT**（每月 tools 呼叫次數）

Z.ai **有正式 REST API**，是所有服務裡最乾淨的。

---

## 取得用量原理

直接呼叫 `https://api.z.ai/api/monitor/usage/quota/limit`，帶 Bearer token，回傳 `data.limits[]` 陣列，每筆有 `type` / `percentage` / `nextResetTime`（epoch ms）。

API key 從 `.data/keys.env` 讀取（環境變數 `ZAI_API_KEY`）。

---

## 流程圖

```
┌────────────────────────────────────────────────────────────────────┐
│  fetch-zai-usage.sh                                                │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  source .data/keys.env  → $ZAI_API_KEY                       │  │
│  │  若空 → write_error_json "ZAI_API_KEY not set" + exit        │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  curl -s --max-time 10                                       │  │
│  │    -H "Authorization: Bearer $ZAI_API_KEY"                   │  │
│  │    https://api.z.ai/api/monitor/usage/quota/limit            │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               │                                    │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  回應：                                                      │  │
│  │  {                                                           │  │
│  │    "code": 200,                                              │  │
│  │    "data": {                                                 │  │
│  │      "level": "Pro",                                         │  │
│  │      "limits": [                                             │  │
│  │        { "type": "TOKENS_LIMIT",                             │  │
│  │          "percentage": 35,                                   │  │
│  │          "nextResetTime": 1714492800000 },                   │  │
│  │        { "type": "TIME_LIMIT",                               │  │
│  │          "currentValue": 240,                                │  │
│  │          "usage": 1000,                                      │  │
│  │          "remaining": 760,                                   │  │
│  │          "percentage": 24,                                   │  │
│  │          "nextResetTime": 1716998400000 }                    │  │
│  │      ]                                                       │  │
│  │    }                                                         │  │
│  │  }                                                           │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│  ┌──────────────────────────────────────────────────────────────┐  │
│  │  python3 解析：                                              │  │
│  │   - TOKENS_LIMIT(5h) → {label: "5h Token", ...}              │  │
│  │   - TOKENS_LIMIT(7d) → {label: "7d Token", ...}              │  │
│  │   - TIME_LIMIT       → {label: "Monthly Tools", ...}         │  │
│  │  以 unit/number 分辨視窗（3=小時、6=週）；無 unit 時依          │  │
│  │  nextResetTime 遠近分 5h/7d                                  │  │
│  │  寫入 .data/zai-usage.json                                   │  │
│  └────────────────────────────┬─────────────────────────────────┘  │
│                               ▼                                    │
│              log_to_sqlite "zai"                                   │
└────────────────────────────────────────────────────────────────────┘
```

---

## 輸出 JSON

```json
{
  "plan": "Pro",
  "items": [
    {
      "label": "5h Token",
      "remaining": 65,
      "percentage_used": 35,
      "resets_at_epoch": 1714492800000
    },
    {
      "label": "7d Token",
      "remaining": 80,
      "percentage_used": 20,
      "resets_at_epoch": 1714996800000
    },
    {
      "label": "Monthly Tools",
      "used": 240,
      "total": 1000,
      "remaining": 760,
      "percentage_used": 24,
      "resets_at_epoch": 1716998400000
    }
  ],
  "updated_at": "2026-04-30T08:55:00Z"
}
```

5h 視窗是滾動制（有消耗才開始計時），未啟動時 `resets_at_epoch` 為 0。

---

## UI 顯示

三個項目按 `nextResetTime` 升冪排序（最快到期的在上面）：

```
5h Token        65% left  ↻3h 12m
[██████░░░░░░░░░░░░░░░░░░░░░░░]
7d Token        80% left  ↻5d 2h
[████████░░░░░░░░░░░░░░░░░░░░░]
Monthly Tools   76% left  ↻28d 5h
[████████░░░░░░░░░░░░░░░░░░░░░]
```

---

## 注意事項

- `nextResetTime` 是 **毫秒**（epoch ms），Swift 端要除以 1000 轉成 `TimeInterval`。
- API key 一定要放在 `.data/keys.env`（不要 commit，已加到 `.gitignore`）。
- 速率限制：API 本身有 quota，但預設 fetch 頻率（15 分鐘一次）遠低於上限，正常不會觸發；若在 UI 改成更短週期，仍需留意 API 端限制。
