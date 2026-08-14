# Claude（Max / Team）

## 概述

Anthropic 官方 Claude CLI 的用量監測。一支腳本同時 refresh 兩個帳號（不同訂閱方案），每個帳號對應不同的 `CLAUDE_CONFIG_DIR`。

| 方案 | 設定路徑 | 用途 |
|------|----------|------|
| Max  | `~/.claude`（預設） | 個人最高方案 |
| Team | `~/.onr-claude-team` | 公司 Team 帳號 |

Pro（`~/.onr-claude-pro`）已於 2026-08-10 停用；`statusline-export.sh` 遇到該設定目錄會直接 `exit 0`，不寫任何快照。

---

## 取得用量原理

Anthropic 沒有公開的 quota API，但 Claude CLI 啟動時自帶 statusline plugin，會在每次 response 完成後把 rate limit 資訊寫入本機 JSON 檔。`refresh-usage.sh` 的策略是：**用 tmux 開一個無頭 Claude session、送一個極短的 prompt 觸發 response、等 statusline 寫檔、收掉 session**。

每次約 18 秒，兩個帳號平行執行。

---

## 流程圖

```
┌──────────────────────────────────────────────────────────────────────┐
│  refresh-usage.sh all                                                │
│                                                                      │
│  ┌───────────┐    ┌───────────┐                                      │
│  │ Max plan  │ &  │ Team plan │   (parallel, &)                      │
│  └─────┬─────┘    └─────┬─────┘                                      │
│        │                │                                            │
│        └────────────────┘                                            │
│                         │                                            │
│                         ▼                                            │
│         tmux new-session -d  "claude --dangerously-skip-permissions" │
│                         │                                            │
│                         ▼                                            │
│              sleep 3   (CLI 啟動)                                    │
│                         │                                            │
│                         ▼                                            │
│        tmux send-keys '1' Enter   (送出最小 prompt: "1")             │
│                         │                                            │
│                         ▼                                            │
│              Claude API 回 response                                  │
│                         │                                            │
│                         ▼                                            │
│        statusline plugin 寫入 rate-limit JSON                        │
│              ~/.data/claude-rate-limits-{plan}.json                  │
│                         │                                            │
│                         ▼                                            │
│              sleep 15s   (等 statusline 寫完)                        │
│                         │                                            │
│                         ▼                                            │
│         tmux send-keys '/exit' Enter && kill-session                 │
└──────────────────────────────────────────────────────────────────────┘
                          │
                          ▼
┌──────────────────────────────────────────────────────────────────────┐
│  Swift UI 讀取 ~/.data/claude-rate-limits-{max,team}.json            │
│                                                                      │
│  fields:                                                             │
│    five_hour:  { used_pct, resets_at }   ← 5 小時滾動視窗            │
│    seven_day:  { used_pct, resets_at }   ← 7 天滾動視窗              │
│                                                                      │
│  畫面：                                                              │
│    5h  72% left  ↻14:30 (3h 25m)         ← wall-clock + 倒數         │
│    [████████░░░░░░░░░░░░░░░░░░░]                                     │
│    7d  88% left  ↻5d 12h                                             │
│    [██░░░░░░░░░░░░░░░░░░░░░░░░░]                                     │
└──────────────────────────────────────────────────────────────────────┘
```

---

## 觸發時機

| 時機 | 來源 |
|------|------|
| App 啟動 | `triggerAllRefreshes()` 呼叫 `refresh-usage.sh all` |
| 每 15-20 分鐘 | 定時器自動 refresh |
| 使用者點 ↻ 按鈕 | `triggerRefresh(for: plan)`，只 refresh 該方案 |

---

## 資料檔

| 路徑 | 內容 |
|------|------|
| `~/.data/claude-rate-limits-max.json` | Max 方案 5h / 7d 用量 |
| `~/.data/claude-rate-limits-team.json` | Team 方案 |

`claude-rate-limits-pro.json` 是停用前的殘留檔，已無程式讀取。

---

## 注意事項

- 必須先在兩個 `CLAUDE_CONFIG_DIR` 都登入過 Claude CLI，否則 tmux session 會卡在登入畫面。
- **`CLAUDE_CONFIG_DIR` 只隔離設定目錄，不隔離帳號。** 若兩個目錄登入同一個 Anthropic 帳號，兩條 bar 會顯示完全相同的 rate limit（同一個 quota pool），看起來像 parser bug 其實不是。驗證方式：比對兩個 `.claude.json` 的 `oauthAccount.accountUuid` 與 `organizationType` 是否不同。
- `--dangerously-skip-permissions` 用來避免 CLI 跳出權限確認，無互動 session 不能停下來等使用者輸入。
- statusline plugin 必須安裝且啟用，否則 JSON 不會被寫入（顯示為 no data）。
