# RCA: Web 仍顯示已停用的 Zyloo

## Impact

- `dar-llm-usage.pages.dev` 的首頁、`/api/usage` 與 `/api/usage.txt` 仍顯示已停止更新的 Zyloo。
- Zyloo 只剩沒有用量內容的歷史最新 row；其他服務與 API 可正常使用。
- 未修改或刪除 Turso 資料。

## Timeline (Asia/Taipei)

- 2026-08-12 01:32：確認 production 為 `v20260721.1`，四個 endpoint 可用，但 snapshot 與文字 API 仍包含 Zyloo。
- 01:33：將 Zyloo 加入 dashboard 的 hidden service set，完成紅綠燈測試與 build。
- 02:27：從目前 production runtime baseline 建立乾淨副本，部署 `v20260811.1`。
- 02:29：完成主網域、immutable deployment、DOM 與截圖驗證。

## Root Cause

Zyloo producer 已從 macOS app 的 service refresh 清單移除，最後一筆 Turso row 停在 2026-08-09；但 dashboard 會永久讀取各 service 的歷史最新有效 row。Zyloo 未列入 `HIDDEN_SERVICES`，因此 snapshot API 仍傳回空資料，首頁也繼續建立空卡片。

## Resolution

- 將 `zyloo` 加入 `src/lib/services.ts` 的 `HIDDEN_SERVICES`。
- 新增 visibility regression assertion。
- 因 production runtime 超前於 Git `HEAD`，從乾淨臨時副本重建既有 runtime patch，再套用 Zyloo 隱藏規則，避免舊功能回歸。
- 部署版本：`v20260811.1`。
- Deployment：`https://cc3c7bf5.dar-llm-usage.pages.dev`。

## Verification

- `bun test tests/services-visibility.test.ts`：2 passed。
- `bun run build`：成功。
- 主網域與 immutable deployment 的 `/`、`/api/usage`、`/api/usage-history`、`/api/usage.txt`：全部 HTTP 200。
- `/api/usage` models、`/api/usage-history` series 與 `/api/usage.txt` headings 均沒有 Zyloo 或 MiniMax。
- 首頁版本為 `v20260811.1`，既有 `監控服務`、`sevenDayResetMinutes`、`maxLineGapSec` runtime markers 仍存在。
- Chrome headless 實際渲染 13 張服務卡；沒有 Zyloo 或 MiniMax，畫面與趨勢區正常。

## Follow-up

- 將 production runtime patch 整理進 Git commit，避免 production 長期超前於 `HEAD`。
- 停用 service 時，同時檢查 producer refresh 清單與 dashboard visibility set；不以刪除 Turso 歷史資料作為停用方式。
