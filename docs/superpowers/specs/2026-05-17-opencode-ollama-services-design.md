# Design: Add opencode + ollama usage services

Date: 2026-05-17
Status: Approved design — pending spec review

## Goal

Add two new login-gated AI services to the LLM usage monitor:

- **opencode** — the user's "OpenCode Go" subscription (opencode.ai workspace)
- **ollama** — the user's "Ollama Pro" plan (ollama.com Cloud Usage)

Both surface usage quotas only through authenticated web dashboards, so both
are scraped via `opencli` browser automation, consistent with the existing
Copilot / Codex / Kimi services.

## Observed dashboard content

Captured live via opencli on 2026-05-17.

### opencode — `https://opencode.ai/workspace/wrk_01KEGE2R3CATGQ0AYVX3FZ6VRF/go`

Plan label on page: "OpenCode Go". Three quota windows, page in Traditional
Chinese:

| Window      | Page label   | Value | Reset text                  |
|-------------|--------------|-------|-----------------------------|
| Rolling 5h  | 滾動使用量    | `0%`  | 重置時間： 5 小時 0 分鐘     |
| Weekly      | 每週使用量    | `0%`  | 重置時間： 19 小時 25 分鐘   |
| Monthly     | 每月使用量    | `0%`  | 重置時間： 15 天 23 小時     |

Percentages are integers. Reset is a **relative duration**, not a wall-clock date.

### ollama — `https://ollama.com/settings`

Plan label on page: "Pro". Two quota windows, page in English:

| Window  | Page label    | Value        | Reset text             |
|---------|---------------|--------------|------------------------|
| Session | Session usage | `0.8% used`  | Resets in 25 minutes   |
| Weekly  | Weekly usage  | `3.8% used`  | Resets in 19 hours     |

Percentages are **decimals**. Reset is a relative duration.

## Reuse: the existing generic pipeline

`Sources/main.swift` already has a generic, config-driven path for services
whose JSON is a list of percentage items:

- `parseGenericItems()` — its "Kimi branch" accepts
  `items[] = { label, used_percentage, resets_info }`.
- `parseResetSeconds()` — converts a reset string to seconds. Its regex already
  handles both Chinese (`天` / `小時` / `分鐘`) and English
  (`days` / `hours` / `minutes`) units, so both new services parse with **no
  change**.
- `drawSimpleService()` — generic renderer already used by Z.ai and Kimi.
  Sorts items by reset time ascending (shortest window first).

Consequence: **no new Swift parsing code**. The Swift change is purely
configuration plus two render calls.

## Architecture

### Testability-driven split

The existing Copilot/Codex/Kimi scripts run extraction logic *inside* the
browser JS, which cannot be unit-tested. The new services move parsing out:

```
opencli (browser)   →  raw page innerText
  parse-<svc>.py    →  pure text → JSON   (unit-testable, no browser)
  fetch-<svc>.sh    →  thin glue: scrape → parse → write → log
```

- **Browser JS** does one dumb thing: return `document.body.innerText`.
- **Parser** (`parse-opencode.py`, `parse-ollama.py`) is a pure function:
  stdin = page text, stdout = final JSON. No network, no browser, no clock
  dependency beyond `updated_at`.
- **Fetch script** is glue only.

This keeps each unit small, single-purpose, and independently testable.

### New files

| File | Purpose |
|------|---------|
| `fetch-opencode-usage.sh` | opencli scrape glue for opencode |
| `fetch-ollama-usage.sh`   | opencli scrape glue for ollama |
| `parse-opencode.py`       | opencode page text → JSON (pure) |
| `parse-ollama.py`         | ollama page text → JSON (pure) |
| `tests/parse-opencode.sh` | unit test for `parse-opencode.py` |
| `tests/parse-ollama.sh`   | unit test for `parse-ollama.py` |
| `tests/e2e-opencode-ollama.sh` | e2e test: real fetch → valid JSON |
| `tests/run-all.sh`        | runs every script in `tests/` |
| `tests/fixtures/opencode-page.txt` | captured opencode page text |
| `tests/fixtures/ollama-page.txt`   | captured ollama page text |

### Modified files

**`_lib.sh`** — fix the opencli session bug (see below) by adding an
`oc_browser()` wrapper and routing `opencli_goto` through it.

**`Sources/main.swift`** — add two `ServiceConfig` entries and two
`drawSimpleService(...)` render calls after the Gemini section.

**`SERVICES.md`** — document the two new services; bump the service count
from 7 to 9.

## opencli session bug

opencli was upgraded to v1.7.22, which now **requires** a `<session>`
positional argument: `opencli browser <session> <command>`. `_lib.sh`'s
`opencli_goto` calls `opencli browser eval` / `get url` / `open` with no
session, so it currently fails. (Copilot/Codex/Kimi survive only because the
UI falls back to stale SQLite snapshots.)

Fix — add to `_lib.sh`:

```bash
# opencli v1.7.x requires an explicit browser session name.
oc_browser() { opencli browser "${OPENCLI_SESSION:-default}" "$@"; }
```

Route `opencli_goto` through `oc_browser`. New fetch scripts use `oc_browser`
for every opencli browser call. Fixing `opencli_goto` also restores
navigation for the existing three opencli services as a side effect.

**Phase 2 (follow-up, out of scope here):** migrate the inline
`opencli browser eval` calls inside `fetch-codex-usage.sh`,
`fetch-copilot-usage.sh`, `fetch-kimi-usage.sh` to `oc_browser`. Tracked, not
done in this change — the priority is landing the new services cleanly.

## JSON contract

Both services emit the existing generic "Kimi" schema:

```json
{
  "plan": "Go",
  "items": [
    { "label": "5h",      "used_percentage": 0, "resets_info": "5 小時 0 分鐘" },
    { "label": "Weekly",  "used_percentage": 0, "resets_info": "19 小時 25 分鐘" },
    { "label": "Monthly", "used_percentage": 0, "resets_info": "15 天 23 小時" }
  ],
  "updated_at": "2026-05-17T03:00:00Z"
}
```

- `used_percentage` is an **integer**. ollama's decimals are rounded
  (`round(0.8) → 1`) in `parse-ollama.py`, because Swift reads the field as
  `Int`. Acceptable: the UI only ever displays integer percentages.
- `resets_info` is the cleaned relative-duration string (prefixes like
  「重置時間：」 and "Resets in" stripped). Swift's `parseResetSeconds` turns
  it into a live countdown; `drawSimpleService` shows `↻<info>  <wall-clock>`.
- `plan` is `"Go"` for opencode, `"Pro"` for ollama.
- On extraction failure the fetch script calls `write_error_json` and keeps
  the previous good file — same contract as `fetch-codex-usage.sh`.

## ServiceConfig entries

```swift
ServiceConfig(key: "opencode", displayName: "OpenCode",
              color: <amber/gold>,
              fetchScriptName: "fetch-opencode-usage.sh",
              dataFileName: "opencode-usage.json", refreshDuration: 12),
ServiceConfig(key: "ollama", displayName: "Ollama",
              color: <light slate/white>,
              fetchScriptName: "fetch-ollama-usage.sh",
              dataFileName: "ollama-usage.json", refreshDuration: 12),
```

Colors are chosen distinct from the six existing services; exact RGB picked
during implementation.

## UI placement

Both render **at the bottom**, after the Gemini section, in this order:
opencode, then ollama. Each is one line:

```swift
y = drawSimpleService(services[serviceIndex("opencode")], startY: y, pad: pad, w: w)
separator(at: y); y -= 12
y = drawSimpleService(services[serviceIndex("ollama")], startY: y, pad: pad, w: w)
separator(at: y); y -= 12
```

The window already auto-resizes to fit content, so no layout constants change.

## Serialization

opencode and ollama use opencli, so both must take the shared `opencli_lock`
(`opencli_lock_or_error`) before touching the automation window — exactly as
Copilot/Codex/Kimi do. This prevents the five opencli scripts from fighting
over the single automation window.

## Data flow

```
fetch-<svc>-usage.sh
  → opencli_lock_or_error          (serialize)
  → retry_opencli                  (connectivity check)
  → oc_browser open <url>          (navigate, reuse window)
  → oc_browser eval "innerText"    (grab page text)
  → parse-<svc>.py                 (text → JSON)
  → write .data/<svc>-usage.json
  → log_to_sqlite                  (30-day history + Turso mirror)
```

The UI's `drawSimpleService` reads the JSON (or the SQLite fallback) and
renders sorted items with progress bars.

## Error handling

- opencli not connected → `retry_opencli` fails → `write_error_json`, keep old
  file, `log_to_sqlite`, exit 1. UI shows `⚠ <msg>` + last good data.
- Automation window busy → `opencli_lock_or_error` writes the busy error and
  exits; next scheduled refresh retries.
- Page layout changed / parser finds 0 items → parser exits non-zero; fetch
  script keeps the previous good JSON (never overwrite good data with empty),
  same guard as `fetch-codex-usage.sh`.
- ollama decimal percentage that fails to parse → treated as 0, item still
  emitted so the UI shows the row rather than vanishing.

## Testing

### Unit tests (no browser, no network)

`tests/parse-opencode.sh` and `tests/parse-ollama.sh` feed fixture page text
into the parser and assert the JSON output. Cases:

- **Happy path** — captured fixture → expected item count (3 for opencode,
  2 for ollama), each `used_percentage` numeric, each `resets_info` non-empty.
- **Decimal rounding** (ollama) — `0.8% used` → `used_percentage == 1`.
- **Zero usage** — `0%` → `used_percentage == 0`, row still present.
- **Missing reset text** — item still emitted, `resets_info` empty/absent.
- **Garbage page** (e.g. a login redirect) → parser exits non-zero, emits no
  partial JSON.

Fixtures in `tests/fixtures/` are the real page text captured during design.

### E2E test

`tests/e2e-opencode-ollama.sh` runs the real `fetch-opencode-usage.sh` and
`fetch-ollama-usage.sh`, then asserts:

- `.data/opencode-usage.json` and `.data/ollama-usage.json` exist and are
  valid JSON.
- `items` is non-empty; every item has an integer `used_percentage` in
  `0..100` and a non-empty `resets_info`.
- No `error` key present.

If `opencli doctor` reports the daemon/extension is not connected, the e2e
test **skips** (exit 0 with a SKIP message) rather than failing — it depends
on a live browser session.

### Test runner

`tests/run-all.sh` executes every `tests/*.sh` and reports pass/fail counts.
Replaces the current ad-hoc single-file layout.

### Build verification

`build.sh` must still compile cleanly (`swiftc Sources/main.swift`). The Swift
change is config-only, but the build is the gate that the new `ServiceConfig`
entries and render calls are well-formed.

## Scope boundaries

In scope: the two new services end-to-end, the `_lib.sh` `oc_browser` fix
needed to make them work, tests, and docs.

Out of scope: migrating the three existing opencli scripts' inline
`opencli browser eval` calls to `oc_browser` (Phase 2), and any redesign of
the Copilot/Codex special-cased rendering.

## Implementation note (2026-05-17)

The spec assumed the window's existing auto-resize would absorb two more
services. It does not: nine services exceed the screen height, so OpenCode
and Ollama were clipped off the bottom. Resolved by wrapping the document
view in an `NSScrollView` — the window is now capped at the screen height
and scrolls. `rebuildUI` tracks `contentHeight` (full document) separately
from `windowHeight` (capped window); `buildCollapsedUI`, `toggleCollapse`,
and `DraggableWindow.mouseUp` were updated for the new view hierarchy. The
keep-alive timer's inline `opencli browser` calls were also given the
`default` session argument (same v1.7.22 fix as `opencli_goto`).
