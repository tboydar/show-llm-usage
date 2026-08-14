# 2026-04-08 SQLite Usage History + Error Display + UI Improvements

## Problem

1. **Codex data schema mismatch** — JSON file had `used_percentage`/`resets_info` but Swift expected `remaining`/`resets_at`, causing all values to show as 0%
2. **Silent fetch failures** — when opencli was disconnected or extraction failed, the UI just showed stale data with no indication of why
3. **No fetch history** — each fetch overwrites the JSON file, making it impossible to debug past issues
4. **Fixed window height** — Gemini section content was clipped when many models were displayed
5. **Unresponsive buttons** — close/refresh buttons had tiny 20x20 hit area, no hover or click feedback

## Architecture

```mermaid
%%{init: {'theme': 'dark'}}%%
flowchart TD
    subgraph "Fetch Scripts (6)"
        F1["fetch-codex-usage.sh"]
        F2["fetch-copilot-usage.sh"]
        F3["fetch-kimi-usage.sh"]
        F4["fetch-zai-usage.sh"]
        F5["fetch-gemini-usage.sh"]
        F6["fetch-minimax-usage.sh"]
    end

    LIB["_lib.sh<br/>write_error_json<br/>log_to_sqlite<br/>check_opencli"]

    F1 & F2 & F3 & F4 & F5 & F6 -->|source| LIB

    subgraph "On Success"
        S1["Write JSON<br/>(clear error field)"]
        S2["log_to_sqlite"]
    end

    subgraph "On Known Error"
        E1["write_error_json<br/>(preserve old items)"]
        E2["log_to_sqlite"]
    end

    LIB --> S1 --> S2
    LIB --> E1 --> E2

    S2 & E2 --> DB[".data/usage-history.db<br/>SQLite (30-day retention)"]

    subgraph "Swift UI"
        UI1["loadError() → show warning"]
        UI2["loadXxxUsage() → try file, then SQLite fallback"]
        UI3["dataAgeString() → show age if stale"]
    end

    DB --> UI2
    S1 & E1 --> UI1
    S1 --> UI3

    style DB fill:#005580,stroke:#66ccff,color:#fff
    style LIB fill:#4a0080,stroke:#9966ff,color:#fff
    style E1 fill:#8b4500,stroke:#ffa500,color:#fff
```

## Error Detection Coverage

| Error | Services | Message |
|-------|----------|---------|
| Daemon not running | codex, copilot, kimi | `opencli daemon not running` |
| Extension disconnected | codex, copilot, kimi | `browser extension disconnected` |
| Page scraping failed | codex, copilot, kimi | `data extraction failed (page layout may have changed)` |
| API key missing | zai, minimax | `XXX_API_KEY not set` |
| API request failed | zai, gemini, minimax | `API request failed` |
| OAuth creds missing | gemini | `OAuth credentials not found` |
| Token refresh failed | gemini | `OAuth token refresh failed` |

## SQLite Schema

```sql
CREATE TABLE usage_log (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  service    TEXT NOT NULL,        -- 'codex','copilot','gemini'...
  raw_json   TEXT NOT NULL,        -- full JSON snapshot
  fetched_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ','now'))
);
-- Auto-purge records older than 30 days
```

## Data Fallback Flow

```mermaid
%%{init: {'theme': 'dark'}}%%
flowchart LR
    A["loadXxxUsage()"] --> B{"JSON file<br/>has data?"}
    B -->|Yes| C["Return data<br/>+ age if stale"]
    B -->|No| D{"SQLite has<br/>last good record?"}
    D -->|Yes| E["Return data<br/>+ fetchedAt age"]
    D -->|No| F["Show 'no data'"]

    style C fill:#006400,stroke:#00ff00,color:#fff
    style E fill:#8b4500,stroke:#ffa500,color:#fff
    style F fill:#8b0000,stroke:#ff6666,color:#fff
```

## UI Improvements

### Dynamic Window Height
- Window height auto-adjusts based on content (min 200px, max screen - 40px)
- Anchored at top-right corner — expands/contracts downward
- Recalculates on every `rebuildUI()` cycle (3s timer)

### HoverButton
- Hit area: 20x20 → **28x28** with circular `cornerRadius`
- **Hover**: background highlight + white tint + pointer cursor
- **Click**: brighter flash on mouseDown, restore on mouseUp
- Applied to both close (×) and refresh (↻) buttons

### Codex Schema Fix
- `loadCodexUsage()` now supports both `remaining`/`resets_at` AND `used_percentage`/`resets_info`
- Prevents showing 0% when page language or format changes

## Changes

| File | Change |
|------|--------|
| `_lib.sh` | New shared helper: `write_error_json`, `log_to_sqlite`, `check_opencli`, `opencli_error_msg` |
| `fetch-*.sh` (×6) | Source `_lib.sh`, write error JSON on known failures, log to SQLite on success/failure |
| `Sources/main.swift` | `HoverButton` class, `loadError()`, `loadLastGoodSnapshot()`, `dataAgeString()`, dynamic height, SQLite fallback in all loaders, error display in all service sections |

## Commit

`d899b1d` — `feat: add SQLite usage history, error display, dynamic window height + hover buttons`
