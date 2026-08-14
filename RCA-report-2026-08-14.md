# RCA: opencli page channel 卡死，所有瀏覽器型 fetcher 停擺約 11 小時

## Impact

- 2026-08-13 22:28 至 2026-08-14 10:03（約 11.5 小時），所有走 `opencli browser` 的服務都停止更新：Codex、Copilot、Kimi、OpenCode、Ollama、Grok、Amp、ArliAI、Devin。
- macOS menu bar app 對這九個服務全部顯示 `extraction failed` / `fetch failed` 與 `stale` 標記。
- 不走 opencli 的服務不受影響：Antigravity（agy）、Z.ai、Claude Max/Team rate limits 全程正常。
- 沒有資料遺失。`write_error_json` 保留了前一次的 items，UI 顯示的是舊值加 stale 標記，不是空白。
- 修復過程中有一次非預期的 Chrome 重啟（見 Timeline 10:15），使用者未存的表單輸入可能遺失。

## Timeline (Asia/Taipei)

- 2026-08-13 22:27–22:28：九個 opencli 服務寫下最後一批成功 snapshot。
- 22:28 之後：每一輪 refresh 都寫入帶 `error` 的 snapshot，`last_attempt_at` 持續更新，`updated_at` 卡在 22:2x。
- 2026-08-14 09:54：使用者回報 app 疑似壞掉。
- 09:56：比對失敗清單，發現與「是否使用 `opencli browser`」完全吻合。
- 09:58：`opencli doctor` 回報 `[OK] Connectivity: connected`；但 `opencli browser default state` 與 `get url` 都 timeout（exit 124）且零輸出，`tab list` 正常回應。
- 09:59：`tab list` 顯示一個殘留的 `app.devin.ai/settings/usage` 分頁；`tab select 0` 回 `Page not found: 0 — stale page identity`。
- 10:01：`opencli browser default unbind` + `opencli daemon restart`，page channel 恢復。
- 10:03：`./fetch-ollama-usage.sh` 端到端成功，確認修復。
- 10:15：撰寫修復程式碼期間跑既有測試，測試 stub 掉 PATH 上的 `opencli` 使 probe 失敗，當時預設開啟的自動復原真的把 Chrome 關掉重開。
- 10:16：把 Chrome 重啟改為必須明確 opt-in，並補上 regression test。
- 10:21：九個 fetcher 全部重跑成功，snapshot 全部 clean；app 以新 binary 重新啟動。

## Root Cause

opencli 的 `default` browser session 綁在一個已經不存在的 page identity 上（殘留的 Devin 分頁，推測是 10 小時前 Devin fetch 因 `network --since 30s` timeout 中斷時留下的）。

在這個狀態下，daemon 仍然存活、extension 仍然連線，所以：

- window-scoped 指令（`tab list`）正常回應。
- page-scoped 指令（`open` / `get` / `state` / `extract` / `wait` / `eval`）全部阻塞到 caller timeout，且不回傳任何輸出、不回報錯誤。

真正讓故障持續 11 小時而非自我修復的，是健康檢查看不見這個故障模式：`_lib.sh` 的 `check_opencli()` 只解析 `opencli doctor` 的輸出，而 doctor 只驗證 daemon ↔ extension 那一段。doctor 印出 `Connectivity: connected`，`check_opencli` 就回傳 0，每個 fetcher 都判定健康、直接進入必然卡死的路徑，最後以 `data extraction failed (page layout may have changed)` 收場 — 一個把 channel 故障誤報成頁面改版的訊息。

沒有任何一層具備復原能力：卡死狀態只能靠人工 `unbind` + `daemon restart` 解除。

## Resolution

`_lib.sh`：

- 新增 `oc_timeout`：所有 opencli 呼叫都在硬性 timeout 下執行，卡死的呼叫不可能無限期佔住 fetch cycle 或共用鎖。
- 新增 `opencli_probe`：live page probe，帶 timeout 執行 `browser <session> eval 1` — 唯一會真正穿過 page channel 又不導航的指令。
- `check_opencli` 在 doctor 之後加跑 probe，probe 失敗回傳新錯誤碼 `4`（`browser page channel unresponsive`），不再單獨相信 doctor 的判定。
- 新增 `opencli_recover`：逐級復原，每一級都用 probe 驗證 —
  1. `unbind` + `daemon restart`（使用者無感）
  2. 重開 Chrome（會關掉使用者所有分頁）
- `retry_opencli` 在重試用完後觸發 `opencli_recover`，然後重新檢查。
- 復原期間持續 touch 序列化鎖（`_opencli_lock_touch`），避免慢速修復被別的 fetcher 當成 stale lock 搶走。

`Sources/main.swift`：

- keep-alive pinger 的 opencli 呼叫補上 timeout。原本無界的呼叫在 channel 卡死時會超過 60 秒 stale-lock 回收窗口 — 久到足以讓 fetcher 取得鎖，然後被這個 script 的 EXIT trap 刪掉**別人的**鎖，互斥失效。
- app 啟動 fetcher 時 export `OPENCLI_ALLOW_CHROME_RESTART=1`。

安全預設：Chrome 重啟預設關閉，必須明確 opt-in。光是 source `_lib.sh` 絕不能把使用者的瀏覽器關掉 — 測試會 stub 掉 `opencli`，probe 因此必然失敗，預設開啟的升級會在測試中重開真的瀏覽器（10:15 就發生過一次）。忘記 opt-in 的後果是降級成無害的 daemon restart，而不是嚇到使用者。

## Verification

- `tests/opencli-recover.sh`（新增）：8 個情境 — 卡死回傳 4、健康回傳 0、level 1 復原、level 2 升級、kill switch、預設 opt-in、cooldown、`retry_opencli` 整合、`OPENCLI_AUTO_RECOVER=0`。
- `./tests/run-all.sh`：19 passed / 0 failed。
- `./build.sh`：成功。
- 九個 opencli fetcher 全部實跑成功，snapshot 無 `error` 欄位，`updated_at` 皆為 2026-08-14T02:20–02:21Z。
- keep-alive script 在 `/bin/zsh -l -c` 下實測：正常取得 url 並釋放鎖。

## Follow-up

- 既有測試的 opencli mock 現在必須回應 health probe（`eval 1` → `1`）。新增會 stub `opencli` 的測試時要一併處理，否則 fetcher 會在健康檢查就退出。
- 當復原升級到重開 Chrome 時，整段修復可能超過 60 秒；同一輪其他排隊中的 fetcher 會等鎖逾時並寫下 `opencli automation window busy` snapshot。下一輪會自行恢復，但畫面上會短暫多出一批 busy 標記。
- Devin fetch 的 `network --since 30s` timeout 是這次留下殘留分頁的可能起點，值得單獨檢視它的失敗清理路徑。
- opencli 有新版可升（v1.8.4 → v1.8.6），尚未升級；升級前後都應確認 `tab list` 與 page-scoped 指令的行為是否一致。
