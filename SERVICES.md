# LLM Usage Monitor — 服務說明

本工具監測以下 12 個 AI 服務的用量配額。自動更新預設每 15 分鐘一次；UI 可切換 3／5／10／15 分鐘、隨機 16–26 分鐘，或關閉自動更新。

---

## Claude（Max / Team）

**用途**：Anthropic 官方 Claude CLI，主力 AI 助理。目前監測兩個帳號／訂閱方案；Pro 已於 2026-08-10 停用。

| 方案 | 設定路徑 | 說明 |
|------|----------|------|
| Max  | 預設 `~/.claude` | 個人最高方案 |
| Team | `~/.onr-claude-team` | 團隊帳號 |

**監測方式**：`refresh-usage.sh` 透過 tmux 開啟 Claude CLI 互動 session，送出最小 prompt 觸發 response；使用者的 statusline pipeline 需把 statusline JSON 送進 `statusline-export.sh`，由它寫入 `.data/claude-rate-limits-{plan}.json`，完成後關閉 session。預設等待 28 秒；若 JSON mtime 未更新，會用較長等待 retry 一次。

**顯示欄位**：
- `5h`：5 小時滾動視窗的使用百分比，右側顯示重置時間（HH:mm）和倒數
- `7d`：7 天滾動視窗的使用百分比，右側顯示倒數
- 兩者都有進度條，顏色依剩餘量變化（綠→橙→紅）

**資料檔**：`.data/claude-rate-limits-{max,team}.json`（已停用的 Pro session 會直接略過，不寫入快照）

---

## GitHub Copilot

**用途**：GitHub AI 程式碼助理，使用 Premium Request Unit（PRU）計費，Pro+ 方案每月 1,500 PRU。

**監測方式**：透過 `opencli` 瀏覽器自動化，導航至 `github.com/settings/billing/ai_usage`，等待 `[data-testid="credit-usage-card"]` 出現後，以 JavaScript 抓取用量的卡片文字並解析：
- 新版用量：`X / Y AI credits` 格式
- 舊版用量：`X of Y included` 格式
- 重置：`Resets in N days on DATE` 格式
- 超額費用：`$X.XX / $0.00 budget` 格式

需要 opencli daemon 執行 + Browser Bridge 擴充套件連線。序列化鎖確保不與其他 opencli fetch 同時執行。

**顯示欄位**：主列 `PRU  已用/總量 used  ↻N天 (重置日期)`；若卡片含多個用量區段，parser 會保存在 `items[]`，但目前 UI 只顯示 primary row

**資料檔**：`.data/copilot-usage.json`

---

## OpenAI Codex

**用途**：OpenAI Codex 雲端 AI coding agent。ChatGPT Pro 代理式用量以**每週**視窗為主（Codex / Work / agents 共用）；5h（`secondary_window`）僅在 API 有回才顯示（2026-07 起 Pro 常為 null）。另有 Spark 獨立配額與 credits 積分。

**監測方式**：透過 `opencli` 開到已登入的 `chatgpt.com/#settings/Usage`，在頁面 context 取 `/api/auth/session` 的 access token，再打 `/backend-api/wham/usage`；primary/secondary windows、additional rate limits 與 credits 會映射成 `items[]`。API 失敗才 fallback 爬 analytics 頁文字，此時才使用 `X% 還剩` / `X% remaining` 與 `重設時間` 等 regex。

**顯示欄位**：
- 主要行（Weekly / 可選 5h / Spark）：`標籤  剩餘% left  ↻重置時間`
- 積分：`Credits  161`（絕對點數，非百分比）

**資料檔**：`.data/codex-usage.json`

---

## Z.ai（智譜 AI / GLM）

**用途**：中國 AI 平台智譜的 API 服務，提供 Token 配額（5h 滾動視窗與 7d 每週視窗）和 Tools 呼叫配額（月度）。

**監測方式**：直接呼叫 REST API：
```
GET https://api.z.ai/api/monitor/usage/quota/limit
Authorization: Bearer $ZAI_API_KEY
```
回傳的 `limits[]` 陣列包含 `TOKENS_LIMIT`（Token 用量）和 `TIME_LIMIT`（工具呼叫次數）兩種類型。

**顯示欄位**：
- `5h Token`：5 小時 Token 視窗剩餘百分比 + 倒數
- `7d Token`：7 天 Token 視窗剩餘百分比 + 倒數
- `Monthly Tools`：工具呼叫用量剩餘百分比 + 倒數
- 依重置時間排序，最快到期的在最上面

**資料檔**：`.data/zai-usage.json`（API key 存於 `.data/keys.env`）

---

## MiniMax（已停用 2026-08-10）

> 訂閱已取消，從 `services[]` 移除，UI 不再顯示、不再 fetch。`fetch-minimax-usage.sh` 與本節保留供日後恢復；Swift 端的 parse / draw 程式碼已刪除，恢復時需重寫。

**用途**：MiniMax 多模態 AI 平台，提供文字（M* 系列）、語音、圖像、影片（Hailuo）、音樂等多種模型配額。

**監測方式**：呼叫官方 `mmx` CLI：
```
mmx quota show --output json --non-interactive --no-color --quiet
```
回傳 `model_remains[]` 包含每個 model 的每日/每週配額使用量。

**顯示欄位**：
- 主要行（MiniMax-M*）：`5h  已用/總量  剩餘% left  ↻倒數`
- 有使用的 model：各自一行，格式 `名稱  已用/總量  剩餘% left`
  - Hailuo-F / Hailuo（影片）
  - speech（語音）
  - image（圖像）
  - cp-vlm / cp-search（coding plan 輔助配額）
- 閒置 model（used=0）：摺疊為兩行摘要
  - 非音樂類（Hailuo、speech、image、cp-*）
  - 音樂類（music-2.5、music-2.6、cover、lyrics）

**資料檔**：`.data/minimax-usage.json`

---

## Kimi（月之暗面）

**用途**：Kimi Code AI coding 助理，有週配額和頻率限制兩種視窗。

**監測方式**：透過 `opencli` 瀏覽器自動化，導航至 `kimi.com/code/console`，以 JavaScript 抓取頁面文字。每個配額在頁面上是連續三行：

```
本週用量          ← 標題（label）
56%              ← 已用百分比
1d 1h 30min後重置  ← 重置資訊
```

- 先找含「重置 / reset」的行，往上找百分比行
- 再從百分比行往上找第一個「非百分比、非重置」的行當 label
- 方案名稱：掃描正規化後的行，找剛好等於「会员 / 會員」的行，取上一行

**顯示欄位**：`標籤  剩餘% left  ↻重置資訊`，依重置時間排序（最快到期優先）

> 曾有 bug：label 直接取重置行的上一行，結果抓到百分比本身，UI 顯示成「56%: 44% left」。回歸測試見 `tests/parse-kimi-label.sh`。

**資料檔**：`.data/kimi-usage.json`

---

## Antigravity（服務 key：`gemini`）

**用途**：Google Antigravity CLI（`agy`）的多模型配額。服務 key 與資料檔沿用 `gemini`，保留 SQLite 歷史連續性。

**監測方式**：`fetch-gemini-usage.sh` 使用 agy/Cockpit 本地 credential 內的 refresh token 換取 Google OAuth access token，再呼叫：

```
POST https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels
Authorization: Bearer <access token>
User-Agent: antigravity/<version> <os>/<arch>
```

`fetchAvailableModels` 回傳的每個 model 可能帶有 `quotaInfo.remainingFraction` 與 `quotaInfo.resetTime`。fetcher 把相同 `(remainingFraction, resetTime)` 的 model 視為共用同一個 quota pool，合併成 Gemini / Claude / GPT-OSS 等 bucket；沒有 `resetTime` 的內部 model（例如 `tab_*` / `chat_*`）會略過。

需要的設定：
- `GEMINI_OAUTH_CLIENT_ID` / `GEMINI_OAUTH_CLIENT_SECRET`：從 agy binary 內嵌字串取得，存於 `.data/keys.env`
- refresh token：優先讀 `~/.gemini/antigravity-cli/antigravity-oauth-token`，fallback 讀 `~/.antigravity_cockpit/credentials.json`

**顯示欄位**：每個共用 quota pool 一行，`bucket名  剩餘% left  ↻倒數`，依重置時間排序。

**資料檔**：`.data/gemini-usage.json`

---

## OpenCode

**用途**：OpenCode Go 訂閱方案，低成本編碼模型。有滾動（5h）、每週、每月三種配額視窗。

**監測方式**：透過 `opencli` 瀏覽器自動化，導航至 opencode workspace 頁面，以 JavaScript 抓取頁面 `innerText`。workspace URL 是帳號專屬；預設值在 `fetch-opencode-usage.sh`，可用 `OPENCODE_WORKSPACE_URL` 覆寫。解析邏輯不在瀏覽器內，而在獨立的 `parse-opencode.py`（純函式：頁面文字 → JSON，可單元測試）：
- 三個區塊 `滾動使用量` / `每週使用量` / `每月使用量`，各取 `X%` 用量百分比
- 重置時間取 `重置時間：` 後的相對時長字串

需要 opencli daemon 執行 + Browser Bridge 擴充套件連線，共用序列化鎖。

**顯示欄位**：每個視窗一行，`標籤  剩餘% left  ↻重置時間`，依重置時間排序（最快到期優先）。標籤為 `5h` / `Weekly` / `Monthly`。

**資料檔**：`.data/opencode-usage.json`

---

## Ollama

**用途**：Ollama Pro 方案的 Cloud Usage，雲端模型與網頁搜尋等功能計入 Session 與 Weekly 兩種配額視窗。

**監測方式**：透過 `opencli` 瀏覽器自動化，導航至 `ollama.com/settings`，抓取頁面 `innerText`，交由獨立的 `parse-ollama.py` 解析：
- `Session usage` / `Weekly usage` 兩區塊，各取 `X.X% used`（小數，四捨五入為整數）
- 重置時間取 `Resets in` 後的相對時長

> 注意：頁面 `innerText` 會把視窗黏在一起（如 `Resets in 25 minutesWeekly usage`），parser 以下一個視窗標籤切段避免誤讀。

需要 opencli daemon 執行 + Browser Bridge 擴充套件連線，共用序列化鎖。

**顯示欄位**：每個視窗一行，`標籤  剩餘% left  ↻重置時間`。標籤為 `Session` / `Weekly`。

**資料檔**：`.data/ollama-usage.json`

---

## Grok（xAI / SuperGrok）

**用途**：xAI Grok 消費端訂閱（SuperGrok / SuperGrok Heavy），追蹤訂閱用量配額（Free credits）。

**監測方式**：透過 `opencli` 瀏覽器自動化，導航至 `grok.com/?_s=usage`（此 deep-link 會開啟「設定 → Usage」彈窗），抓取頁面 `innerText` 解析：
- 方案：比對 `Free credits with XXX` 取得方案名（如 SuperGrok Heavy）
- 用量：比對 `N% used`
- 重置：比對 `Resets <日期>`

> 注意：Usage 面板只在彈窗開啟時存在於 DOM。fetch 腳本會先導航到 `grok.com/`，再跳轉 `?_s=usage`，強制 SPA 重新觸發彈窗，確保每次都抓得到。

> 為何不用 API：xAI Management API 量的是 `api.x.ai` 的**美元花費**（需另開 Management 金鑰 + team_id），不是訂閱配額；`grok` CLI（Grok Build TUI）無 usage 子指令。登入後的網頁是唯一的訂閱用量來源。

需要 opencli daemon 執行 + Browser Bridge 擴充套件連線，共用序列化鎖。

**顯示欄位**：每個配額一行，`標籤  剩餘% left  ↻重置資訊`。

**資料檔**：`.data/grok-usage.json`

---

## Amp（Sourcegraph）

**用途**：Sourcegraph Amp 訂閱方案（如 Megawatt），追蹤 Agent 與 Orb 兩種用量配額的剩餘百分比，以及預付 Credits 餘額。

**監測方式**：透過 `opencli` 瀏覽器自動化，導航至 `ampcode.com/settings`，以 JavaScript 抓取頁面 `innerText` 解析：
- 方案：比對 `Subscription` 標題下一行（如 Megawatt）
- 配額：比對 `Agent Usage` / `Orb Usage` 標題下的 `N%`（頁面顯示 remaining）
- 重置：比對 `usage resets <日期>`
- 餘額：比對 `Add Credits & Billing` 下的 `$X`

需要 opencli daemon 執行 + Browser Bridge 擴充套件連線，共用序列化鎖。

**顯示欄位**：每個配額一行，`標籤  剩餘% left  ↻重置資訊`。方案行顯示方案名與 Credits 餘額。

**資料檔**：`.data/amp-usage.json`

---

## ArliAI

**用途**：ArliAI 統一模型閘道月費訂閱（如 PRO）。ArliAI 為定額訂閱制，頁面無 token 配額或百分比，因此以「訂閱倒數條」呈現：條隨續約日接近而遞減，續約當下歸位 100%。

**監測方式**：透過 `opencli` 瀏覽器自動化，導航至 `arliai.com/account`，以 JavaScript 抓取訂閱表格：
- 方案：比對 `CURRENT PLAN` 列（如 PRO）
- 續約日：比對 `RENEWAL DATE` 列（如 9/9/2026）

剩餘百分比 = 距續約天數 ÷ 30（月週期）× 100。

需要 opencli daemon 執行 + Browser Bridge 擴充套件連線，共用序列化鎖。

**顯示欄位**：單一倒數行，`Subscription  剩餘% left  ↻續約倒數`。

**資料檔**：`.data/arlai-usage.json`

---

## Devin

**用途**：Devin organization 的訂閱用量，追蹤 Daily 與 Weekly quota，以及目前方案 slug。

**監測方式**：透過 `opencli` 導航至 `app.devin.ai/settings/usage`，再讀取該分頁最近 30 秒的 network capture：
- quota：URL 含 `/billing/quota/usage` 的最後一筆 response
- subscription：`https://app.devin.ai/api/billing/subscription` 的最後一筆 response

若 `hide_daily_quota` 為 true，Daily 不會列入 items；Weekly 一律保留。百分比會 clamp 在 0–100。

需要 opencli daemon 執行 + Browser Bridge 擴充套件連線，且瀏覽器已登入 Devin，共用序列化鎖。

**顯示欄位**：`Daily` / `Weekly` 各行，`標籤  剩餘% left  ↻倒數`。

**資料檔**：`.data/devin-usage.json`

---

## 已停用但保留的 fetcher

- MiniMax：見上方「MiniMax（已停用 2026-08-10）」。
- Zyloo：`fetch-zyloo-usage.sh`、`parse-zyloo.py` 與 regression fixture 仍保留，但未列入 `Sources/main.swift` 的 `services[]`，UI 不顯示、自動 refresh 也不會執行。

---

## 共用機制

### 序列化鎖（opencli 服務）
Copilot、Codex、Kimi、OpenCode、Ollama、Grok、Amp、ArliAI、Devin 都使用 opencli 瀏覽器自動化，共用同一個自動化視窗。`_lib.sh` 的 `opencli_lock` 以 `mkdir /tmp/opencli-fetch.lock.d` 作為原子鎖，確保這些 fetch 不同時搶佔視窗，超過 60 秒視為 stale lock 自動清除。

### 健康檢查與自動復原（opencli 服務）

`opencli doctor` 只驗證 daemon ↔ extension 這一段。當 session 綁到已死的 page identity 時，doctor 依然回報 `Connectivity: connected`，但所有 page-scoped 指令（`open` / `get` / `state` / `extract` / `eval`）都會卡到 caller timeout 且零輸出 — 每個 fetcher 都以為健康、直接衝進去卡死。2026-08-14 的 11 小時全服務停擺就是這個故障模式（見 `RCA-report-2026-08-14.md`）。

因此 `check_opencli` 在 doctor 之後會多做一次 **live page probe**（`opencli_probe`：帶 timeout 執行 `browser <session> eval 1`，這是唯一會真正穿過 page channel 又不導航的指令）。probe 失敗回傳新的錯誤碼 `4`（`browser page channel unresponsive`）。

`retry_opencli` 的重試用完後會呼叫 `opencli_recover`，逐級升級並在每一級用 probe 驗證：

1. `browser <session> unbind` + `daemon restart` — 使用者無感。
2. 重開 Chrome — 會關閉目前 Chrome 視窗；Chrome 通常可還原分頁，但未保存的表單輸入可能遺失。

所有 opencli 呼叫都經 `oc_timeout` 包住 timeout，復原期間會持續 touch 序列化鎖，避免慢速修復被別的 fetcher 當成 stale lock 搶走。

環境變數：

| 變數 | 預設 | 用途 |
|------|------|------|
| `OPENCLI_ALLOW_CHROME_RESTART` | `0` | 是否允許升級到重開 Chrome。**預設關閉**：光是 source `_lib.sh`（例如 stub 掉 `opencli` 的測試）絕不能把使用者的瀏覽器關掉。overlay app 啟動 fetcher 時會 export `1`，因為那是無人值守路徑。 |
| `OPENCLI_CHROME_RESTART_COOLDOWN` | `900` | 兩次重開 Chrome 的最短間隔（秒）。失敗的重啟一樣消耗冷卻，避免壞掉的 Chrome 每輪都被重開。 |
| `OPENCLI_AUTO_RECOVER` | `1` | 設 `0` 可完全停用自動復原，只回報錯誤碼。 |
| `OPENCLI_PROBE_TIMEOUT` | `15` | live probe 的 timeout（秒）。 |
| `OPENCLI_SESSION` | `default` | opencli browser session 名稱；一般不需要改。 |

### SQLite 歷史紀錄（fallback）
每次 fetch 成功後，`log_to_sqlite` 會將 JSON 寫入 `.data/usage-history.db`。`prune_maybe` 最多每天執行一次：最近 2 天保留完整列；超過 2 天的資料改成每個 service、每個曆日只保留最早一筆，不再採用舊版固定 30 天刪除。當 JSON 檔無法取得時，UI 會從 DB 讀取最近一筆無錯誤的紀錄並顯示為「stale」資料，避免畫面空白。

### JSON 快取（mtime-based）
`JSONFileCache` 以檔案修改時間（mtime）為 key，只在檔案更新時重新解析，避免每 3 秒 rebuild UI 都做 I/O + JSON parse。

### 自動重新整理
- 啟動時：立即 refresh 所有服務
- 之後依 UI 的 `Auto` 設定排程：3／5／10／15 分鐘或隨機 16–26 分鐘；預設 15 分鐘，設為 Off 則不自動 refresh
- keep-alive：每 20 秒 ping opencli automation window，防止 browser extension idle 斷線
