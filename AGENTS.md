# AGENTS.md

## 溝通與工作流程

- 使用正體中文溝通。
- 先 Plan，再實作；任務涉及程式修改時，盡量採 TDD/紅綠燈流程。
- 修改前先理解現有設計與測試，不做無關重構。
- 若要進行不可回復或會影響遠端狀態的動作，必須先備份並取得確認。
- 不要覆蓋或回復使用者既有的未提交變更；若工作區已有不相關變更，忽略即可。

## Codebase Discovery

此專案使用 codebase-memory-mcp 維護 knowledge graph。需要理解或定位程式碼時，優先使用 MCP graph tools，而不是直接 grep/glob/file-search。

優先順序：

1. `search_graph`：尋找 functions、classes、routes、variables。
2. `trace_path`：追蹤呼叫者或被呼叫者。
3. `get_code_snippet`：讀取特定 function/class 原始碼。
4. `query_graph`：複雜模式用 Cypher 查詢。
5. `get_architecture`：高階專案摘要。

可以退回 `rg`/檔案讀取的情況：

- 搜尋字串 literal、錯誤訊息、設定值。
- 搜尋非程式檔，例如 shell script、Dockerfile、設定檔。
- MCP graph 結果不足以完成判斷。

若 repo 根目錄有 `.codegraph/`，理解或定位程式碼時也先使用 CodeGraph：

- MCP tools 可用時，先用 `codegraph_explore` 或 `codegraph_node`。
- shell fallback：`codegraph explore "<問題或符號>"`、`codegraph node <symbol-or-file>`。
- 若沒有 `.codegraph/`，跳過 CodeGraph，不自行建立索引。

## Project Notes

- macOS menu bar app 主要在 `Sources/main.swift`。
- Usage fetchers 是根目錄的 `fetch-*-usage.sh`。
- Dashboard 位於 `dar-llm-usage/`，是 Astro/Cloudflare Pages 專案，且有自己的 git 狀態。
- `log_to_sqlite` 會寫入本機 `.data/usage-history.db`，並背景呼叫 `log_to_turso` 同步 Turso；執行完整 fetch script 前，若可能影響遠端資料，先確認。
- 不要直接刪除或更新 Turso row，除非使用者明確確認；需要先備份要修改的 row。
- Turso `usage_log.raw_json` 可能含歷史壞資料；任何 dashboard SQL 只要使用 `json_extract(raw_json, ...)`，必須先用 `json_valid(raw_json) = 1` 過濾。

## Production Incidents and Deploys

- Production no-data/debug 流程：先檢查 `/api/usage`、`/api/usage-history`、`/api/usage.txt` HTTP 狀態與首頁版本字串，再查 Turso 最新有效 row。
- 若 `dar-llm-usage/` 有不相關未提交變更，不要直接 `bun run deploy`。先從 dashboard repo `HEAD` 建立乾淨臨時副本，只套用必要修正後 build/deploy。
- Cloudflare Pages deploy 後，至少驗證主網域 `/api/usage`、`/api/usage-history`、`/api/usage.txt` 都回 200，並確認首頁版本已更新。
- Production incident 修復後，建立 `RCA-report-YYYY-MM-DD.md`，記錄 impact、timeline、root cause、修復、驗證與 follow-up。

## Verification

- shell/parser 修改優先跑對應 `tests/*.sh` regression tests。
- dashboard 修改至少跑 `bun run build`，必要時再驗證 API response。
- UI 或 frontend 變更需要用瀏覽器/截圖檢查實際畫面。
- 回報時列出已跑過的測試，以及任何未執行的驗證。
