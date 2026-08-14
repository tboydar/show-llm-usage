# RCA Report - 2026-07-08

## Summary

On 2026-07-08, `https://dar-llm-usage.pages.dev/` showed no usage data and the frontend displayed `Failed to load usage data. Retrying...`.

The dashboard data pipeline was not empty. The production APIs were failing with HTTP 500 because the deployed SQL called `json_extract(raw_json, '$.error')` against one malformed Turso row whose `raw_json` was an empty string.

The production fix was deployed as dashboard version `v20260708.1`.

## Impact

- Affected service: `dar-llm-usage` Cloudflare Pages dashboard.
- User-facing impact: dashboard cards and history chart could not load usage data.
- API impact:
  - `/api/usage` returned HTTP 500.
  - `/api/usage-history` returned HTTP 500.
- Data impact: no confirmed data loss. Valid usage rows continued to exist in Turso.

## Detection

The issue was reported by the user on 2026-07-08 after the dashboard showed no data.

Direct API checks confirmed:

```json
{"error":"Failed to fetch usage data","detail":"Turso error: ... SQLite error: malformed JSON ..."}
```

## Timeline

- 2026-07-07T03:46:53Z: malformed Turso row was present in `usage_log`.
- 2026-07-08T02:47:58Z: production `/api/usage` confirmed returning HTTP 500.
- 2026-07-08T02:47:58Z: production `/api/usage-history` confirmed returning HTTP 500.
- 2026-07-08T02:48:49Z: Turso still had valid latest `claude-team` data, proving the incident was query failure rather than no data.
- 2026-07-08T10:51:59+08:00: clean deployment build started from a temporary copy.
- 2026-07-08T10:52:00+08:00: build completed successfully.
- 2026-07-08T10:52:10+08:00: Cloudflare Pages deployment completed.
- 2026-07-08T10:52+08:00: production `/api/usage`, `/api/usage-history`, and `/api/usage.txt` verified HTTP 200.

## Root Cause

The production dashboard SQL filtered failed snapshots with:

```sql
json_extract(raw_json, '$.error') IS NULL
```

SQLite raises `malformed JSON` when `json_extract` is called on invalid JSON. Turso contained one invalid row:

| id | service | fetched_at | host | raw_json length |
| --- | --- | --- | --- | --- |
| 35727 | claude-team | 2026-07-07T03:46:53Z | `<hostname>.local` | 0 |

Because the query scanned that row, the full API request failed before it could return valid data.

## Contributing Factors

- The dashboard query assumed every `raw_json` value was valid JSON.
- Turso did not enforce `json_valid(raw_json)` at write time.
- The regression test previously covered top-level `"error"` snapshots but not malformed JSON.
- A local fix existed but had not yet been deployed to Cloudflare Pages.
- `dar-llm-usage/` had unrelated uncommitted changes, so deployment required an isolated clean-copy flow to avoid publishing unrelated UI/docs changes.

## Resolution

The dashboard queries were updated to filter valid JSON before calling `json_extract`:

```sql
json_valid(raw_json) = 1
AND json_extract(raw_json, '$.error') IS NULL
```

Files fixed:

- `dar-llm-usage/src/lib/services.ts`
- `dar-llm-usage/src/pages/api/usage-history.ts`

The fix was deployed from a temporary clean copy based on dashboard `HEAD`, with only the two API query changes applied. This avoided deploying unrelated dirty worktree changes.

Production deployment:

- Version: `v20260708.1`
- Deployment URL: `https://1f4a0d0e.dar-llm-usage.pages.dev`
- Main URL: `https://dar-llm-usage.pages.dev/`

## Verification

Local verification:

```sh
bash tests/usage-snapshot-filter.sh
bun run build
```

Production verification:

- `https://dar-llm-usage.pages.dev/api/usage` returned HTTP 200.
- `https://dar-llm-usage.pages.dev/api/usage-history` returned HTTP 200.
- `https://dar-llm-usage.pages.dev/api/usage.txt` returned HTTP 200.
- Homepage version showed `v20260708.1`.

## Current State

Resolved. Production now skips malformed `raw_json` rows and returns valid usage data.

The malformed Turso row still exists. It was intentionally not deleted or updated because remote DB mutation is irreversible and requires explicit confirmation.

## Follow-Up Actions

- Add or keep regression coverage for malformed JSON rows in dashboard snapshot/history queries.
- Consider adding a Turso-side constraint or write-path guard so `usage_log.raw_json` must be valid JSON.
- Keep using clean-copy deployments when `dar-llm-usage/` has unrelated dirty files.
- Add lightweight production checks after each dashboard deploy:
  - `/api/usage`
  - `/api/usage-history`
  - `/api/usage.txt`
  - homepage version tag
- Decide whether to safely update or delete Turso row `id=35727` after backing it up.
