# Claude（Max / Team）

## 概述

Anthropic 官方 Claude CLI 的用量監測。`refresh-usage.sh` 可 refresh 兩個帳號（不同訂閱方案），每個帳號對應不同的 `CLAUDE_CONFIG_DIR`。

| 方案 | 設定路徑 | 用途 |
|------|----------|------|
| Max  | `~/.claude`（預設） | 個人最高方案 |
| Team | `~/.onr-claude-team` | 公司 Team 帳號 |

Pro（`~/.onr-claude-pro`）已於 2026-08-10 停用；`statusline-export.sh` 遇到該設定目錄會直接 `exit 0`，不寫任何快照。

---

## 取得用量原理

Anthropic 沒有公開的 quota API，但 Claude CLI 的 statusline input 帶有 rate limit 資訊。`refresh-usage.sh` 的策略是：**用 tmux 開一個無頭 Claude session、送一個極短 prompt 觸發 response、等 statusline exporter 寫檔、收掉 session**。

兩個方案在 `all` 模式會平行執行。預設等待 `REFRESH_WAIT_SECS=28` 秒；若 snapshot mtime 沒更新，會用更長等待（+12 秒）和不同 prompt retry 一次。

---

## 流程圖

```
┌──────────────────────────────────────────────────────────────────────┐
│  refresh-usage.sh all                                                │
│                                                                      │
│  ┌───────────┐    ┌───────────┐                                      │
│  │ Max plan  │ &  │ Team plan │   (parallel)                         │
│  └─────┬─────┘    └─────┬─────┘                                      │
│        │                │                                            │
│        └────────────────┘                                            │
│                         │                                            │
│                         ▼                                            │
│         tmux new-session -d  "claude --dangerously-skip-permissions" │
│                         │                                            │
│                         ▼                                            │
│              sleep 6   (CLI 啟動)                                    │
│                         │                                            │
│                         ▼                                            │
│        tmux send-keys 'reply with only: ok' Enter                    │
│                         │                                            │
│                         ▼                                            │
│              Claude API 回 response                                  │
│                         │                                            │
│                         ▼                                            │
│        statusline-export.sh 寫入 rate-limit JSON                     │
│              <repo>/.data/claude-rate-limits-{plan}.json             │
│                         │                                            │
│                         ▼                                            │
│        sleep $REFRESH_WAIT_SECS（預設 28s）                          │
│                         │                                            │
│                         ▼                                            │
│         tmux send-keys '/exit' Enter && kill-session                 │
└──────────────────────────────────────────────────────────────────────┘
                          │
                          ▼
┌──────────────────────────────────────────────────────────────────────┐
│  Swift UI 讀取 <repo>/.data/claude-rate-limits-{max,team}.json       │
│                                                                      │
│  fields:                                                             │
│    five_hour:  { used_percentage, resets_at }  ← 5 小時滾動視窗      │
│    seven_day:  { used_percentage, resets_at }  ← 7 天滾動視窗        │
│                                                                      │
│  畫面：                                                              │
│    5h  72% left  ↻3h 25m  14:30                                      │
│    [████████░░░░░░░░░░░░░░░░░░░]                                     │
│    7d  88% left  ↻5d 12h                                             │
│    [██░░░░░░░░░░░░░░░░░░░░░░░░░]                                     │
└──────────────────────────────────────────────────────────────────────┘
```

---

## 觸發時機

| 時機 | 來源 |
|------|------|
| App 啟動 | `triggerAllRefreshes()` 對每個 plan 呼叫 `refresh-usage.sh <plan>` |
| `Auto` 排程到期 | 預設 15 分鐘；UI 可改 3／5／10／15 分鐘、隨機 16–26 分鐘或 Off |
| 使用者點 plan 旁的 ↻ | `triggerRefresh(for: plan)`，只 refresh 該方案 |
| 使用者點 Plans / All | refresh Claude plans（All 也會 refresh 非 Claude services） |

---

## 資料檔

| 路徑 | 內容 |
|------|------|
| `<repo>/.data/claude-rate-limits-max.json` | Max 方案 5h / 7d 用量 |
| `<repo>/.data/claude-rate-limits-team.json` | Team 方案 5h / 7d 用量 |

`<repo>` 是 checkout 根目錄。Swift app 會依 `SHOW_LLM_USAGE_HOME`、執行檔所在目錄或最近含 `refresh-usage.sh` 的上層目錄、最後才是舊版 `$HOME/cc/tool/show-llm-usage` 的順序解析根目錄，因此可放在任意路徑；可用 `.build/show-llm-usage --print-app-root` 確認實際讀寫位置。

`claude-rate-limits-pro.json` 是停用前的殘留檔，已無程式讀取。

---

## statusline-export.sh 行為

- 從 stdin 讀 Claude Code statusline JSON。
- 依 `CLAUDE_CONFIG_DIR` 判斷 plan：`onr-claude-team` → Team；其他預設 → Max；`onr-claude-pro` 直接略過。
- 若設了 `ANTHROPIC_BASE_URL`（proxy session），或 input 沒有 `.rate_limits.five_hour`，直接略過，避免覆寫真實 plan snapshot。
- 寫入 plan JSON 後，再節流寫入 `.data/usage-history.db`；rate-limit payload 有變時最多每分鐘寫一次，無變化 heartbeat 最多每 5 分鐘寫一次。

---

## 注意事項

- 必須先在兩個 `CLAUDE_CONFIG_DIR` 都登入過 Claude CLI，否則 tmux session 會卡在登入畫面。
- **`CLAUDE_CONFIG_DIR` 只隔離設定目錄，不隔離帳號。** 若兩個目錄登入同一個 Anthropic 帳號，兩條 bar 會顯示完全相同的 rate limit（同一個 quota pool），看起來像 parser bug 其實不是。驗證方式：比對兩個 `.claude.json` 的 `oauthAccount.accountUuid` 與 `organizationType` 是否不同。
- `--dangerously-skip-permissions` 用來避免 CLI 跳出權限確認；無互動 session 不能停下來等使用者輸入。
- statusline pipeline 必須真的把 Claude Code statusline JSON 送進 `statusline-export.sh`，否則 JSON 不會被寫入（UI 顯示 no data 或沿用 SQLite fallback）。
- 當 plan 被 hard-rate-limited，Claude 可能省略 statusline payload 的 `rate_limits`；視窗重置後需要一次成功 response 才會解除 stale 100%。
