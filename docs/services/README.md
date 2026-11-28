# 各服務取得用量原理

本目錄整理各服務的 fetch 流程、JSON schema、UI 顯示邏輯。目前只有部分服務有獨立深入文件；其餘服務請先看根目錄的 [`SERVICES.md`](../../SERVICES.md)。

## 使用中的服務

| 服務 | 文件 | 取得方式 | 認證 |
|------|------|----------|------|
| Claude (Max/Team) | [claude.md](claude.md) | tmux + Claude Code statusline | CLI 登入狀態 |
| GitHub Copilot | [copilot.md](copilot.md) | opencli 爬 `ai_usage` 卡片 | 瀏覽器 cookie |
| OpenAI Codex | [codex.md](codex.md) | opencli + `/backend-api/wham/usage` | 瀏覽器 cookie |
| Z.ai | [zai.md](zai.md) | REST API | `ZAI_API_KEY` |
| Kimi | [kimi.md](kimi.md) | opencli 爬 console 頁 | 瀏覽器 cookie |
| Antigravity (`gemini`) | [gemini.md](gemini.md) | `fetchAvailableModels` internal API | 本機 OAuth refresh token + client metadata |
| OpenCode | [`SERVICES.md`](../../SERVICES.md) | opencli 爬 workspace + `parse-opencode.py` | 瀏覽器 cookie |
| Ollama | [`SERVICES.md`](../../SERVICES.md) | opencli 爬 settings + `parse-ollama.py` | 瀏覽器 cookie |
| Grok | [`SERVICES.md`](../../SERVICES.md) | opencli 開 Usage modal 後爬頁 | 瀏覽器 cookie |
| Amp | [`SERVICES.md`](../../SERVICES.md) | opencli 爬 settings | 瀏覽器 cookie |
| ArliAI | [`SERVICES.md`](../../SERVICES.md) | opencli 爬 account 訂閱表 | 瀏覽器 cookie |
| Devin | [`SERVICES.md`](../../SERVICES.md) | opencli network capture | 瀏覽器 cookie |

## 已停用

不再監測，程式碼與文件保留供日後恢復或查閱。

| 服務 | 文件 | 停用日期 | 原因 |
|------|------|----------|------|
| MiniMax | [minimax.md](minimax.md) | 2026-08-10 | 訂閱已取消 |
| Zyloo | — | 2026-08-10 | 不再使用；fetcher/parser 仍保留但未接入 UI |
| Claude Pro | [claude.md](claude.md) | 2026-08-10 | 方案已停用 |

---

## 共用機制（所有服務）

### 1. opencli 共用鎖

Copilot、Codex、Kimi、OpenCode、Ollama、Grok、Amp、ArliAI、Devin 都用 opencli 自動化視窗，是**單一共享資源**。`_lib.sh` 的 `opencli_lock` 用 `mkdir /tmp/opencli-fetch.lock.d` 作為原子鎖：

```
        ┌───────────────────────────┐
        │ codex fetch ─┐            │
fetch ──┤              ├──── lock ──┼─── opencli automation window
        │ kimi  fetch ─┤            │       (single shared)
        │ copilot     ─┘            │
        └───────────────────────────┘
        鎖 stale > 60s → 自動清除
```

未取到鎖 → 寫 `opencli automation window busy; fetch skipped` 錯誤並跳過，下一輪自動重試。

### 2. SQLite fallback

每次 fetch 成功 → `log_to_sqlite` 寫 raw JSON 到 `.data/usage-history.db`。最近 2 天保留完整列；更早的資料每天每個 service 保留一筆。當 JSON 檔損毀或為空時，UI 從 DB 讀最近一筆無錯誤的紀錄，顯示為「stale」資料避免畫面空白。

### 3. write_error_json 保資料策略

fetch 失敗時呼叫 `write_error_json`，**保留現有 usage 欄位**（包含原本的 `updated_at`），只在 root 更新 `error` + `last_attempt_at`。UI 同時顯示舊資料 + 紅字錯誤，使用者看得到「最後一筆好資料 + 為什麼現在抓不到」。

### 4. JSON 快取（Swift 端）

`JSONFileCache` 以 mtime 為 key：rebuild UI 時，若檔案 mtime 沒變則用快取的 parsed 結果，不重做 I/O + JSON parse。

### 5. 自動重新整理排程

| 時機 | 動作 |
|------|------|
| App 啟動 | 立即 refresh 所有服務 |
| `Auto` 設定到期 | refresh 所有服務；可選 3／5／10／15 分鐘、隨機 16–26 分鐘或 Off，預設 15 分鐘 |
| 每 20 秒 | ping opencli automation window keep-alive |
| 使用者點服務旁的 ↻ | 只 refresh 該服務 |
| 使用者點 All / Plans / Svc | refresh 全部、只刷新 Claude plans，或只刷新非 Claude services |
