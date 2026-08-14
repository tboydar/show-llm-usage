# 各服務取得用量原理

每個檔案詳細說明該服務的 fetch 流程、JSON schema、UI 顯示邏輯。

| 服務 | 文件 | 取得方式 | 認證 |
|------|------|---------|------|
| Claude (Max/Team)     | [claude.md](claude.md)   | tmux + statusline plugin | CLI 自帶 |
| GitHub Copilot        | [copilot.md](copilot.md) | opencli 爬頁面            | 瀏覽器 cookie |
| OpenAI Codex          | [codex.md](codex.md)     | opencli 爬頁面            | 瀏覽器 cookie |
| Z.ai                  | [zai.md](zai.md)         | REST API                  | API key |
| Kimi                  | [kimi.md](kimi.md)       | opencli 爬頁面            | 瀏覽器 cookie |
| Antigravity (agy)     | [gemini.md](gemini.md)   | `agy models` CLI          | agy 自帶 |

### 已停用

不再監測，程式碼與文件保留供日後恢復。

| 服務 | 文件 | 停用日期 | 原因 |
|------|------|---------|------|
| MiniMax     | [minimax.md](minimax.md) | 2026-08-10 | 訂閱已取消 |
| Zyloo       | —                        | 2026-08-10 | 不再使用 |
| Claude Pro  | [claude.md](claude.md)   | 2026-08-10 | 方案已停用 |

---

## 共用機制（所有服務）

### 1. opencli 共用鎖

Copilot / Codex / Kimi 都用 opencli 自動化視窗，是**單一共享資源**。`_lib.sh` 的 `opencli_lock` 用 `mkdir /tmp/opencli-fetch.lock.d` 作為原子鎖：

```
        ┌───────────────────────────┐
        │ codex fetch ─┐            │
fetch ──┤              ├──── lock ──┼─── opencli automation window
        │ kimi  fetch ─┤            │       (single shared)
        │ copilot     ─┘            │
        └───────────────────────────┘
        鎖 stale > 60s → 自動清除
```

未取到鎖 → 寫 `opencli automation window busy` 錯誤 + 跳過，下一輪自動重試。

### 2. SQLite fallback

每次 fetch 成功 → `log_to_sqlite` 寫 raw JSON 到 `.data/usage-history.db`，保留 30 天。當 JSON 檔損毀或為空時，UI 從 DB 讀最近一筆無錯誤的紀錄，顯示為「stale」資料避免畫面空白。

### 3. write_error_json 保資料策略

任何 fetch 失敗都呼叫 `write_error_json`，**保留現有 items 欄位**，只在 root 加 `error` + `updated_at`。UI 同時顯示舊資料 + 紅字錯誤，使用者看得到「最後一筆好資料 + 為什麼現在抓不到」。

### 4. JSON 快取（Swift 端）

`JSONFileCache` 以 mtime 為 key：每 3 秒 rebuild UI 時，若檔案 mtime 沒變則用快取的 parsed 結果，不重做 I/O + JSON parse。

### 5. 自動重新整理排程

| 時機 | 動作 |
|------|------|
| App 啟動                  | 立即 refresh 所有服務 |
| 每 15-20 分鐘（隨機抖動） | refresh 所有服務 |
| 每 20 秒                  | ping opencli automation window keep-alive |
| 使用者點 ↻                | 只 refresh 該服務 |
