# Antigravity（agy model list）

> 服務 key 仍為 `gemini`、資料檔仍為 `.data/gemini-usage.json`，保留 SQLite 歷史連續性。但資料來源與 UI 已從「Gemini quota」改為「Antigravity CLI 可用模型清單」。

## 概述

監測目標是 Google 的 **Antigravity CLI**（指令 `agy`）——一個多模型 router，可選 Gemini / Claude / GPT-OSS 等模型。本工具列出 agy 目前可用的 **model family**（把 `-high`/`-medium`/`-low` effort 變體摺成一行）。

---

## 為什麼不是 quota

原本復現 Gemini CLI 的 `cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota` OAuth 流程取 quota。但實測發現：

- 帳號是 **free-tier**（Gemini Code Assist for individuals）。
- `retrieveUserQuota` 只回 4 個 legacy bucket：`gemini-2.5-flash` / `2.5-flash-lite` / `2.5-pro` / `3.1-flash-lite`，全部 100% 未用。
- 用 `modelId` 過濾 `gemini-3.6-flash` / `3.5-flash` / `3.1-pro` → **0 bucket**。Google 對這些模型在 free-tier 沒有開 quota bucket。
- 使用者實際透過 agy 用的 3.x 模型，計量/計費走 agy 後端，**不經過** Google 的 quota 端點；agy 本身也不暴露 usage API。

結論：**3.x 模型的實際用量無任何本地 API 可取得**。與其顯示無關的 legacy bucket 假裝是用量，改成誠實顯示 agy 可用模型清單。

---

## 取得原理

```
agy models
  ↓ 首行 "Fetching available models..."（無 tab，自動略過）
  ↓ 每行 modelId \t DisplayName（tab 分隔）
  ↓
python3:
  - 去掉 -(high|medium|low) effort 後綴 → family
  - 去掉 display 的 (High)/(Medium)/(Low)
  - first-seen 去重
  ↓
.data/gemini-usage.json
```

`agy` 不在 `PATH` → `write_error_json "agy CLI not found"`。

---

## 輸出 JSON

```json
{
  "plan": "Antigravity",
  "items": [
    { "label": "Gemini 3.6 Flash",            "source": "gemini-3.6-flash" },
    { "label": "Gemini 3.5 Flash",            "source": "gemini-3.5-flash" },
    { "label": "Gemini 3.1 Pro",              "source": "gemini-3.1-pro" },
    { "label": "Claude Sonnet 4.6 (Thinking)","source": "claude-sonnet-4-6" },
    { "label": "Claude Opus 4.6 (Thinking)",  "source": "claude-opus-4-6-thinking" },
    { "label": "GPT-OSS 120B",                "source": "gpt-oss-120b" }
  ],
  "updated_at": "2026-08-10T07:01:24Z"
}
```

---

## UI 顯示

純清單，**沒有進度條 / 百分比 / 倒數**（沒有 quota 資料，不偽造）：

```
Antigravity                              6 models · 2m
  Gemini 3.6 Flash
  Gemini 3.5 Flash
  Gemini 3.1 Pro
  Claude Sonnet 4.6 (Thinking)
  Claude Opus 4.6 (Thinking)
  GPT-OSS 120B
```

`sortValueForGemini` 恆回 `nil`（model list 無 reset time），排序時排在最後。

---

## 注意事項

- agy = **Antigravity CLI**（Google 官方），不是只跑 Gemini——清單含 Claude / GPT-OSS。
- `agy models` 每次會發網路請求（"Fetching..."），refreshDuration 維持 4s。
- 想恢復舊的 Gemini quota 監測：git history 有舊版 `fetch-gemini-usage.sh`（OAuth + retrieveUserQuota），但資料只有 legacy 2.5 bucket。

---

## 參考

- Antigravity：`agy install` 顯示 "Antigravity CLI"。
- 舊 quota 端點 `cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`（未公開文件，schema 隨時可能變）。
