# Antigravity（agy quota，服務 key：`gemini`）

> 服務 key 仍為 `gemini`、資料檔仍為 `.data/gemini-usage.json`，保留 SQLite 歷史連續性。目前資料來源是 Antigravity 的 `fetchAvailableModels` quota 資訊，不是 `agy models` 的模型清單。

## 概述

監測目標是 Google 的 **Antigravity CLI**（指令 `agy`）。agy 本身沒有 usage/quota 子指令；`agy models` 只回可用模型，而且 auth mode 未解析時可能回 static fallback list，因此不能直接當用量來源。

實際 quota 藏在 `fetchAvailableModels` response：部分 model 帶有 `quotaInfo.remainingFraction` 與 `quotaInfo.resetTime`。多個 model 常共用同一個 quota pool，fetcher 以 `(remainingFraction, resetTime)` 分組，摺成 Gemini / Claude / GPT-OSS 等 bucket 顯示。

---

## 取得用量原理

```
agy/Cockpit 本地 credential
  ↓ refresh_token
POST https://oauth2.googleapis.com/token
  ↓ access_token
POST https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels
  Authorization: Bearer <access token>
  User-Agent: antigravity/<version> <os>/<arch>
  ↓ models[*].quotaInfo.{remainingFraction,resetTime}
python3 分組、換算 percentage_used、寫入 .data/gemini-usage.json
```

三個要件缺一不可：

1. agy 或 Cockpit 登入後留下的 OAuth refresh token。
2. Antigravity 的 OAuth client ID / secret（存在 `.data/keys.env`）。
3. `User-Agent` 必須是 `antigravity/...` 格式；缺了即使 token 有效也可能得到 403。

refresh token 讀取順序：

1. `~/.gemini/antigravity-cli/antigravity-oauth-token` 的 `token.refresh_token`
2. `~/.antigravity_cockpit/credentials.json` 內第一個有 `refreshToken` 的 account

---

## keys.env 設定

`.data/keys.env` 需要：

```sh
GEMINI_OAUTH_CLIENT_ID=
GEMINI_OAUTH_CLIENT_SECRET=
```

這兩個值是 agy 配發 binary 內嵌的 OAuth client metadata，不是你的 Google 帳號密碼或 refresh token；仍建議放在 gitignored 的 `.data/keys.env`，避免誤觸 secret scanner。

可用下面指令列出 binary 內的候選字串（不要輸出到公開地方）：

```sh
rg -a -o '[0-9]+-[A-Za-z0-9_]+\.apps\.googleusercontent\.com' "$(command -v agy)" | sort -u
rg -a -o 'GOCSPX-[A-Za-z0-9_-]+' "$(command -v agy)" | sort -u
```

同一個 binary 可能含多組 Google OAuth client。若填錯 client，`fetchAvailableModels` 通常會回 `403 PERMISSION_DENIED`；請改用屬於 Antigravity client 的那組。

---

## 輸出 JSON

```json
{
  "plan": "Antigravity",
  "items": [
    {
      "label": "Claude / Gemini",
      "percentage_used": 12,
      "resets_at_epoch": 1780000000000
    },
    {
      "label": "GPT-OSS",
      "percentage_used": 0,
      "resets_at_epoch": 1780003600000
    }
  ],
  "updated_at": "2026-08-14T08:55:00Z"
}
```

欄位說明：

- `label`：共用同一 `(remainingFraction, resetTime)` 的 model vendor，依字母排列以 ` / ` 串接；無法辨識時為 `Other`。
- `percentage_used`：由 `1 - remainingFraction` 換算，四捨五入為整數。
- `resets_at_epoch`：**毫秒** epoch；UI 端會除以 1000。
- 沒有 `resetTime` 的內部 model（例如 `tab_*` / `chat_*`）不會進入 items。

---

## UI 顯示

走 generic service renderer，每個 quota pool 一行，依重置時間排序：

```
Claude / Gemini   88% left  ↻3h 20m
[████████░░░░░░░░░░░░░░░░░░░]
GPT-OSS          100% left  ↻5d 2h
[██████████░░░░░░░░░░░░░░░░░]
```

---

## 常見錯誤

| 錯誤 | 可能原因 |
|------|----------|
| `Set GEMINI_OAUTH_CLIENT_ID in .data/keys.env` | `.data/keys.env` 未填 client ID |
| `Set GEMINI_OAUTH_CLIENT_SECRET in .data/keys.env` | `.data/keys.env` 未填 client secret |
| `Antigravity credentials not found (run agy and sign in)` | 兩個 credential 路徑都找不到 refresh token |
| `OAuth token refresh failed` | refresh token 失效、client metadata 填錯、或網路問題 |
| `quota parse failed` | fetcher stderr 會保留更具體原因：API error（例如 `403 PERMISSION_DENIED`）、`no models in response`、或 `no quota buckets parsed` |

---

## 注意事項

- `fetchAvailableModels` 是 internal/undocumented endpoint，schema 可能隨時改變。
- `agy --help` 取不到版本時，fetcher 用 `1.1.12` 組 `User-Agent`；重點是前綴必須像真正的 Antigravity client。
- 這份文件描述的是目前 fetcher；舊文件或 worklog 中提到的 `retrieveUserQuota`、`agy models` 清單都不是目前實作。
