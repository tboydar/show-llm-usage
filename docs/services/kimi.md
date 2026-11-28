# Kimi（月之暗面）

## 概述

Kimi Code AI coding 助理。配額分兩種：

- **本週用量（~7d 視窗）**：週配額總量
- **頻率限制明細（~3h 視窗）**：短期速率限制

主控台現為正體中文，兩個配額各有明確標題，可直接當 label 使用。（早期版本兩者都叫「更多额度」，文件曾記載「無法區分」，已不適用。）

---

## 取得用量原理

Kimi 同樣沒有公開 API，用 `opencli` 開瀏覽器爬 `kimi.com/code/console`。頁面把每個配額渲染成連續三行：

```
本週用量           ← 標題
56%               ← 已用百分比
1d 1h 30min後重置   ← 重置資訊
```

抽取步驟：

1. 找含「重置 / reset」的行（index `i`）
2. 從 `i-1` 往上最多 3 行找出百分比行（index `usedIdx`）
3. 從 `usedIdx-1` 往上最多 3 行，取第一個**既非百分比、也非重置字串**的行當 label

第 3 步是關鍵。舊版直接用 `lines[i-1]` 當 label，而那正是百分比行，於是 label 變成 `"56%"`。若舊格式（`(\d+)%\s*\n([^\n]*(?:重置|reset))`）才抓得到，程式仍保留該 fallback 分支。

重置字串會在 Swift 端用 `parseResetTimeStr` 再轉成秒數（用於排序與倒數顯示）。

---

## 流程圖

```
┌────────────────────────────────────────────────────────────────────┐
│  fetch-kimi-usage.sh                                               │
│                                                                    │
│  opencli_lock_or_error  ← 共用鎖                                   │
│         │                                                          │
│         ▼                                                          │
│  retry_opencli 2                                                   │
│         │                                                          │
│         ▼                                                          │
│  opencli_goto https://www.kimi.com/code/console                    │
│  sleep 4                         (SPA 渲染)                        │
│         │                                                          │
│         ▼                                                          │
│  browser eval（從 mktemp tmpfile 讀 JS）：                         │
│                                                                    │
│    1. innerText 拆成非空行                                         │
│    2. 找含「重置 / reset」的行 i                                   │
│    3. 從 i-1 往上最多 3 行找百分比行 usedIdx                       │
│       （若同一行就含百分比，也可用同一行）                         │
│    4. 從 usedIdx-1 往上最多 3 行，取第一個                         │
│       非百分比、非重置字串的行當 label                             │
│    5. 無命中時 fallback 舊格式：                                   │
│       /(\d+)%\s*\n([^\n]*(?:重置|reset))/gi                     │
│    6. 依 label + percentage + reset 字串去重                       │
│    7. plan 取「会员／會員」單獨一行的上一行                         │
│         │                                                          │
│         ▼                                                          │
│  jq 驗證 items 非空                                                │
│         │ 失敗 → write_error_json                                  │
│         ▼                                                          │
│  python3 sanitize：                                                │
│    - used_percentage 轉 int 並限制 0–100                           │
│    - 無有效 rows 且舊檔存在 → 不覆寫                               │
│    - 寫入 .data/kimi-usage.json                                    │
│         │                                                          │
│         ▼                                                          │
│  log_to_sqlite "kimi" → 恢復 frontmost app                         │
└────────────────────────────────────────────────────────────────────┘
                               │
                               ▼
┌────────────────────────────────────────────────────────────────────┐
│  Swift 端 (parseResetTimeStr in main.swift)                        │
│                                                                    │
│  把 "34小时后重置" / "3 days" / "2h 15m" 轉成秒數：                │
│                                                                    │
│   pattern                       multiplier                         │
│   小时 / 小時 / hour / hr / h   3600                               │
│   分钟 / 分鐘 / minute / m      60                                 │
│   天 / day                      86400                              │
│                                                                    │
│  排序：依 resets_sec 升冪（最快到期在上）                          │
│        unknown (0) 沉到最下                                        │
└────────────────────────────────────────────────────────────────────┘
```

---

## 輸出 JSON

```json
{
  "plan": "Allegro",
  "items": [
    { "label": "本週用量", "used_percentage": 56, "resets_info": "1d 1h 30min後重置" },
    { "label": "頻率限制明細", "used_percentage": 0, "resets_info": "3h 30min後重置" }
  ],
  "updated_at": "2026-08-10T10:32:00Z"
}
```

---

## UI 顯示

```
頻率限制明細   100% left  ↻3h 30m
[░░░░░░░░░░░░░░░░░░░░░░░░░░░░░]
本週用量        44% left  ↻1d 1h 30m
[████████████████░░░░░░░░░░░░░]
```

---

## 注意事項

- label 取自頁面標題，**Kimi 改版或切換語系時會跟著變**。不要在 Swift 端用固定字串比對 label。
- `plan` 用「等於『会员／會員』的那一行的上一行」判定，不能用 regex 掃原始 `text`：innerText 在兩行之間有空行，且「會員權益」這種標題會誤命中。
- `resets_info` 字串本身就是頁面原文，**Swift 顯示時會 fallback 為原字串**（若 parse 失敗）。`parseResetDurationSeconds` 支援 `1d 1h 30min` 這種複合格式（d + h + min 相加）。
- Kimi 改版頻率高，一旦正則對不到，整個 items 會變空 → 保留舊資料 + UI 顯示 stale。
- 回歸測試 `tests/parse-kimi-label.sh` 直接從 `fetch-kimi-usage.sh` 抽出 JS 執行，測試不會與實際跑的程式碼脫節。
