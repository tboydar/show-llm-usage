# show-llm-usage

A macOS floating overlay that shows live usage quotas for 12 LLM subscriptions — Claude, GitHub Copilot, OpenAI Codex, Z.ai, Kimi, Gemini/Antigravity, OpenCode, Ollama, Grok, Amp, ArliAI, and Devin — in one always-on-top window.

macOS 浮動視窗，一次看清 12 個 LLM 訂閱的用量配額。預設每 15 分鐘自動更新，也可在視窗內改成 3／5／10 分鐘、隨機 16–26 分鐘，或關閉自動更新。

![Usage overlay](docs/screenshots/overlay-main.png)

## Features

- Two-column, resizable floating overlay with per-service progress bars, reset countdowns, and stale-data indicators.
- Manual refresh controls for everything, Claude plans only, non-Claude services only, or one service at a time.
- Clickable usage rows open the corresponding provider dashboard in the browser.
- Local JSON snapshots plus SQLite history; when a fetch fails, the last good snapshot remains visible with an error note.
- Optional Turso/libsql mirror for usage history. Leave Turso unconfigured to store history locally. Fetchers still contact the providers you use.

## How it works

- **`Sources/main.swift`** — a single-file AppKit app (no Xcode project) that renders the overlay and reads JSON snapshots from `.data/`.
- **`fetch-*-usage.sh`** — one fetcher per service. Some use local CLI/auth state (Claude, Antigravity), some call HTTP APIs (Z.ai, Antigravity), and some drive your already-logged-in browser through `opencli` to read SPA quota pages, authenticated API responses, or network captures (Copilot, Codex, Kimi, OpenCode, Ollama, Grok, Amp, ArliAI, Devin).
- **`refresh-usage.sh` + `statusline-export.sh`** — refresh Claude Max/Team snapshots through tmux Claude CLI sessions and Claude Code statusline data.
- **SQLite history** — successful snapshots are logged to `.data/usage-history.db`. Recent rows are kept in full; older rows are downsampled to one row per service per day.
- **Optional Turso mirror** — `log_to_sqlite` also mirrors snapshots to a libsql/Turso database when `TURSO_DB_URL` and `TURSO_AUTH_TOKEN` are configured.

運作原理：AppKit 浮動視窗讀取 `.data/` 內的 JSON 快照；每個服務一支 fetch 腳本（CLI／API／opencli 驅動已登入瀏覽器）；快照寫入本機 SQLite 歷史，可選同步到 Turso。

## Requirements

Runtime:

- macOS with `swiftc` (Command Line Tools are enough; no Xcode project is used)
- `bash`, `zsh`, `curl`, `jq`, `python3`, `tmux`, `rg` (ripgrep)
- Google Chrome, `opencli`, and the opencli Browser Bridge extension for browser-driven fetchers
- The provider CLIs/accounts you want to monitor (Claude Code, Antigravity `agy`, etc.), already logged in

Test suite additionally uses `sqlite3`.

## Installation

Clone the repository anywhere; paths with spaces are supported. The Swift app resolves its app root (the checkout owning `refresh-usage.sh` and `.data/`) in this order:

1. `SHOW_LLM_USAGE_HOME`, if set (a leading `~` is expanded).
2. The running binary's directory, or its nearest ancestor containing `refresh-usage.sh` (so `.build/show-llm-usage` inside the checkout works, as does an `.app` bundle placed there).
3. `$HOME/cc/tool/show-llm-usage` as a compatibility fallback.

An explicit override is useful if you copy the binary outside the checkout, for example when packaging a `.app` or launching it from a custom plist. The shell scripts already resolve their own checkout from their location and share the same `.data/` directory.

```sh
git clone https://github.com/tboydar/show-llm-usage.git show-llm-usage
cd show-llm-usage

umask 077
mkdir -p .data
[ -f .data/keys.env ] || cp keys.env.example .data/keys.env
chmod 600 .data/keys.env
# Edit .data/keys.env and fill in only the integrations you use.

./run.sh
```

Useful commands:

```sh
./run.sh                 # build and launch the overlay in the background
./stop.sh                # stop the overlay
./install-autostart.sh   # optional: install a LaunchAgent for login autostart
.build/show-llm-usage --print-app-root  # diagnostic: print the .data/ owner (no window)
./tests/parse-opencode.sh  # offline parser check with a bundled fixture
./tests/run-all.sh --offline  # CI-equivalent offline suite (live browser e2e skipped)
```

## First-run configuration

1. **Browser-driven services:** start `opencli`, connect its Browser Bridge extension, and sign in to the provider sites in the Chrome profile controlled by opencli. This project does not store those cookies or passwords.
2. **Claude:** sign in to the Max and/or Team Claude CLI accounts used by `refresh-usage.sh`. Claude snapshots depend on Claude Code statusline data reaching `statusline-export.sh`; wire that script into your existing statusline command/pipeline. Team uses `CLAUDE_CONFIG_DIR=$HOME/.onr-claude-team`.
3. **Z.ai:** put `ZAI_API_KEY` in `.data/keys.env`.
4. **Antigravity:** put `GEMINI_OAUTH_CLIENT_ID` and `GEMINI_OAUTH_CLIENT_SECRET` in `.data/keys.env`; the fetcher reads the signed-in refresh token from agy/Cockpit's local credential files. See [`docs/services/gemini.md`](docs/services/gemini.md).
5. **OpenCode:** set `OPENCODE_WORKSPACE_URL` in `.data/keys.env` to your own OpenCode Go workspace URL. **Upgrading from an earlier checkout?** The shared default has been removed. Anyone who relied on it needs to add this setting. Without it the fetcher stops before opening a browser and preserves any previous snapshot.
6. **Turso (optional):** set `TURSO_DB_URL` and `TURSO_AUTH_TOKEN` in `.data/keys.env`; leave them empty for local-only mode.

See [`keys.env.example`](keys.env.example) for the variable names. The scripts source `.data/keys.env` as shell code. Keep it private and only add assignments you trust.

> **Live tests**  The full test suite includes a browser test (`tests/e2e-opencode-ollama.sh`) that can refresh snapshots and write to configured history stores. For offline checks use `./tests/run-all.sh --offline` (or set `SHOW_LLM_USAGE_OFFLINE=1`), which skips the live browser test and never launches fetchers. CI runs the macOS build, app-root checks, and offline suite on every pull request.

## Using the overlay

- Drag the window by empty background space; resize it from the window edges.
- Click empty background space to collapse it into a small dot; click the dot to expand again.
- `All` refreshes Claude plans and all services; `Plans` refreshes only Claude; `Svc` refreshes only non-Claude services.
- The `Auto` menu selects the automatic refresh cadence: Off, 3, 5, 10, 15 minutes, or random 16–26 minutes. The default is 15 minutes.
- Each service header has a small `↻` button for that service only.
- Underlined usage rows open the provider's usage/settings page.
- `×` quits the app.

## Project structure

```text
Sources/main.swift          AppKit overlay, data loading, sorting, drawing, UI actions
_lib.sh                     shared shell helpers: errors, SQLite/Turso, opencli locking/recovery
fetch-*-usage.sh            one usage fetcher per provider
refresh-usage.sh            Claude Max/Team refresh driver using tmux
statusline-export.sh        Claude statusline snapshot exporter
parse-*.py                  standalone parsers for OpenCode, Ollama, and retired Zyloo
keys.env.example            credential/config template for .data/keys.env
build.sh / run.sh / stop.sh local build and process helpers
install-autostart.sh        LaunchAgent installer
local.show-llm-usage.plist  LaunchAgent template
.github/workflows/ci.yml    macOS build, app-root check, and offline test suite
SERVICES.md                 service-by-service behavior and shared mechanisms
docs/services/              deeper per-service notes
docs/screenshots/           README images
tests/                      shell/python regression tests and fixtures
worklog/                    implementation notes
RCA-report-*.md             incident postmortems
```

`.data/` is intentionally gitignored and contains runtime snapshots, `keys.env`, SQLite history, and recovery stamp files.

## Read a cached result after a failed refresh

Suppose a provider reports 10% weekly usage at 09:00 UTC. A refresh at 09:15 fails. For snapshots handled by `write_error_json`, inspect these fields before treating the visible number as current.

| Field | Expected after the failure |
| --- | --- |
| `items` | The last successful 10% reading |
| `updated_at` | The original 09:00 timestamp |
| `last_attempt_at` | The 09:15 attempt |
| `error` | The reason the refresh failed |

At 09:20 the data is 20 minutes old, even though the last attempt was five minutes ago. The [freshness regression test](https://github.com/tboydar/show-llm-usage/blob/d96725ad2cb7dc80ab97dfa1790534fc430d2131/tests/error-snapshot-freshness.sh) checks that the original timestamp survives. The [history test](tests/usage-log-gate.sh) also checks that a failed snapshot with cached items adds no SQLite row. A gap in the history can therefore mean a missed observation, even when the overlay still has a value to show.

## Troubleshooting / FAQ

### The overlay opens but shows no data

Run one fetcher manually, for example `./fetch-zai-usage.sh` or `./fetch-copilot-usage.sh`, then inspect the corresponding `.data/*-usage.json`. Fetch failures preserve the previous snapshot and add an `error` field instead of deleting the old data.

Run `.build/show-llm-usage --print-app-root` and confirm it points at your checkout. If the binary was copied outside the checkout, set `SHOW_LLM_USAGE_HOME` to the checkout path (or reinstall there) so the overlay and the shell scripts read and write the same `.data/` directory.

### Browser-driven services report opencli errors

Check that the opencli daemon is running and the Browser Bridge extension is connected. The shared browser automation window is serialized through `/tmp/opencli-fetch.lock.d`; a busy lock means another fetcher is using it. Recovery behavior and advanced environment variables are documented in [`SERVICES.md`](SERVICES.md#共用機制).

### Claude never updates

Confirm both Claude accounts can run interactively in tmux, and that your Claude Code statusline actually invokes `statusline-export.sh` with the statusline JSON on stdin. `refresh-usage.sh` retries with a longer wait when the snapshot mtime does not change.

### Can I monitor only some services?

Yes. Empty or missing credentials simply make that service's fetch fail with an explanatory error snapshot; other services continue to work. The current service list is compiled into `Sources/main.swift`, so removing entries from the UI requires a code change and rebuild.

## Documentation

- [`SERVICES.md`](SERVICES.md) — per-service monitoring details (fetch method, fields, caveats) and shared recovery/history mechanisms
- [`docs/services/`](docs/services/) — service documentation index and deeper dives for selected services
- [`RCA-report-*.md`](.) — root-cause analyses of past incidents
- [`tests/`](tests/) — regression suite, run with `./tests/run-all.sh`

Most detailed service docs are written in Traditional Chinese.

## Privacy

- Runtime data stays in `.data/` (gitignored). Credentials are read from `.data/keys.env` and must not be committed.
- Browser-driven fetchers reuse your existing logged-in browser session through opencli; this repository does not copy cookies into its data files.
- The overlay shows service names, percentages, reset times, and credit balances — no account emails.
- `keys.env.example` lists the only credential-bearing integrations (Z.ai, Antigravity OAuth client metadata, optional Turso).

## Disclaimer

This tool reads quota information from your own logged-in accounts for personal monitoring. It is not affiliated with, endorsed by, or supported by any of the monitored providers. Automated access may be subject to each provider's terms of service — use at your own risk.

## License

[MIT](LICENSE)
