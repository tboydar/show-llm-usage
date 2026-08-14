#!/bin/bash
# Push the current .data/*-usage.json + claude-rate-limits-*.json snapshots
# to Turso. Useful after first install or when cloud is missing rows.
#
# Usage: ./turso-backfill.sh

set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/_lib.sh"

if [ -z "$TURSO_DB_URL" ] || [ -z "$TURSO_AUTH_TOKEN" ]; then
  echo "Error: Turso creds missing in .data/keys.env" >&2
  exit 1
fi

DATA_DIR="${SCRIPT_DIR}/.data"

# Non-Claude services: file name == service key
for f in "$DATA_DIR"/*-usage.json; do
  [ -f "$f" ] || continue
  base=$(basename "$f")
  service="${base%-usage.json}"
  echo "→ pushing $service"
  log_to_turso "$service" "$f"
done

# Claude rate-limit snapshots: keyed as claude-<plan>
for f in "$DATA_DIR"/claude-rate-limits-*.json; do
  [ -f "$f" ] || continue
  base=$(basename "$f")
  plan="${base#claude-rate-limits-}"
  plan="${plan%.json}"
  service="claude-${plan}"
  echo "→ pushing $service"
  log_to_turso "$service" "$f"
done

# log_to_turso normally backgrounds; here we keep it synchronous because the
# script is a one-shot and we want to surface errors before exit.
wait
echo "Done."
