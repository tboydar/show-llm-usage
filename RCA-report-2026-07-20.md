# RCA: Web MiniMax 隱藏部署回歸

## Impact

- `dar-llm-usage.pages.dev` 在第一次 hotfix deployment 後短暫退回舊版服務排序、摘要標籤與趨勢斷線處理。
- MiniMax 隱藏本身有效，四個 production endpoint 持續可用；未修改或刪除 Turso 資料。

## Timeline (Asia/Taipei)

- 20:39：從 dashboard `HEAD` 建立乾淨副本，部署 `v20260720.1`。
- 20:41：production 驗證發現 MiniMax 已隱藏，但部署前 runtime markers 消失。
- 20:42：以部署前 runtime baseline 重建乾淨副本，保留 MiniMax 隱藏修正。
- 20:43：部署 `v20260720.2`。
- 20:44：主網域與 immutable deployment 驗證完成。

## Root Cause

dashboard 先前曾從 dirty worktree 部署，production runtime 比 Git `HEAD` 新；第一次 hotfix 依標準流程從 `HEAD` 建立乾淨副本，因此未包含已在線上的未提交排序與趨勢修正。Cloudflare deployment 的 source hash 仍顯示 `8659f0c`，無法單靠 commit hash 辨識先前的 dirty runtime baseline。

## Resolution

- 保留部署前 deployment `a7ae2b1f-433d-475a-9a9c-123ede2c08fa` 作為回復點。
- 從 `HEAD` 重建乾淨副本，只重新套用部署前已在線上的 runtime patch，以及 `minimax` 隱藏規則。
- 重新測試、build，部署 `v20260720.2`：`b4da6587-4a30-40a4-984d-9dbdd309db4d`。

## Verification

- `/`、`/api/usage`、`/api/usage-history`、`/api/usage.txt`：HTTP 200。
- 首頁版本：`v20260720.2`。
- MiniMax：主卡片、趨勢圖例與三個 API 均不存在。
- 既有 runtime markers：`監控服務`、`sevenDayResetMinutes`、`maxLineGapSec` 均存在。
- `bun test`：2 passed；`bun run build`：成功；browser console：無錯誤。

## Follow-up

- 將目前 production runtime 變更整理、測試、commit 並 push，避免 production 長期超前於 Git `HEAD`。
- 部署前除記錄 commit hash，另比對 production version 與關鍵 runtime markers。
- dirty deployment 必須保留完整 patch manifest，讓乾淨 hotfix 能重建實際 production baseline。
