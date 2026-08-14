#!/bin/bash
# Fetch Antigravity (agy) quota via Google's internal Code Assist API.
#
# agy exposes no usage command — `agy models` returns a static fallback list
# when its auth mode is unresolved, which is why this used to report models
# instead of usage. The quota lives in the fetchAvailableModels response:
# each model carries quotaInfo.{remainingFraction, resetTime}.
#
# Three things the endpoint requires, all of them easy to miss:
#   1. An OAuth access token minted from agy's own refresh token.
#   2. The Antigravity OAuth client (a plain Google token is 403 PERMISSION_DENIED).
#   3. A `User-Agent: antigravity/...` header. Without it the call is 403 even
#      with a perfectly valid token — the API gates on client identity.
#
# Models share a handful of quota pools, so 24 models collapse into 2-3 buckets
# keyed by (remainingFraction, resetTime). Entries without a resetTime are
# internal (tab_*/chat_*) and are dropped.
#
# Output: .data/gemini-usage.json  (Z.ai-style items: percentage_used + resets_at_epoch)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
DATA_DIR="${SCRIPT_DIR}/.data"
mkdir -p "$DATA_DIR"
EXPORT_FILE="${DATA_DIR}/gemini-usage.json"
SERVICE="gemini"

# Antigravity's OAuth client, read out of the agy binary (strings on the
# binary; see docs/services/gemini.md). Same client the Cockpit extension
# uses; the secret ships inside a distributed binary, so it is a public
# client identifier rather than a credential of ours. Kept in .data/keys.env
# so secret scanners stay quiet.
CLIENT_ID="${GEMINI_OAUTH_CLIENT_ID:?Set GEMINI_OAUTH_CLIENT_ID in .data/keys.env}"
CLIENT_SECRET="${GEMINI_OAUTH_CLIENT_SECRET:?Set GEMINI_OAUTH_CLIENT_SECRET in .data/keys.env}"
API_URL="https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels"

AGY_TOKEN_FILE="$HOME/.gemini/antigravity-cli/antigravity-oauth-token"
COCKPIT_CREDS="$HOME/.antigravity_cockpit/credentials.json"

# Prefer agy's own credentials; fall back to the Cockpit extension's store.
REFRESH_TOKEN=$(python3 - "$AGY_TOKEN_FILE" "$COCKPIT_CREDS" <<'PY'
import json, sys
agy, cockpit = sys.argv[1], sys.argv[2]
try:
    with open(agy) as f:
        tok = (json.load(f).get('token') or {}).get('refresh_token')
    if tok:
        print(tok); raise SystemExit
except (OSError, ValueError, AttributeError):
    pass
try:
    with open(cockpit) as f:
        accounts = json.load(f).get('accounts') or {}
    for acct in accounts.values():
        if acct.get('refreshToken'):
            print(acct['refreshToken']); raise SystemExit
except (OSError, ValueError, AttributeError):
    pass
PY
)

if [ -z "$REFRESH_TOKEN" ]; then
  msg="Antigravity credentials not found (run agy and sign in)"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

ACCESS_TOKEN=$(curl -s --max-time 15 -X POST \
  -d "client_id=$CLIENT_ID" \
  -d "client_secret=$CLIENT_SECRET" \
  -d "refresh_token=$REFRESH_TOKEN" \
  -d "grant_type=refresh_token" \
  "https://oauth2.googleapis.com/token" \
  | python3 -c "import sys,json;print(json.load(sys.stdin).get('access_token',''))" 2>/dev/null)

if [ -z "$ACCESS_TOKEN" ]; then
  msg="OAuth token refresh failed"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

# Version only has to look like a real client; the API checks the prefix.
AGY_VERSION=$(agy --help 2>&1 | rg -o "Antigravity CLI [0-9.]+" | rg -o "[0-9.]+" | head -1)
[ -z "$AGY_VERSION" ] && AGY_VERSION="1.1.12"
USER_AGENT="antigravity/${AGY_VERSION} $(uname -s | tr '[:upper:]' '[:lower:]')/$(uname -m)"

RESPONSE=$(curl -s --max-time 25 -X POST "$API_URL" \
  -H "Authorization: Bearer $ACCESS_TOKEN" \
  -H "User-Agent: $USER_AGENT" \
  -H "Content-Type: application/json" \
  -d '{}')

if [ -z "$RESPONSE" ]; then
  msg="empty response from fetchAvailableModels"
  echo "Error: $msg" >&2
  write_error_json "$EXPORT_FILE" "$msg"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

# Response goes through a temp file: `python3 - <<'PY'` already claims stdin
# for the script itself, so a pipe here would arrive empty.
RESP_FILE=$(mktemp /tmp/agy-quota.XXXXXX.json)
trap 'rm -f "$RESP_FILE"' EXIT
printf '%s' "$RESPONSE" > "$RESP_FILE"

python3 - "$EXPORT_FILE" "$RESP_FILE" <<'PY'
import json, sys, datetime

export_file, resp_file = sys.argv[1], sys.argv[2]
with open(resp_file) as f:
    data = json.load(f)

if 'error' in data:
    err = data['error']
    print(f"Error: API {err.get('code')} {err.get('status')}", file=sys.stderr)
    sys.exit(1)

models = data.get('models') or {}
if not models:
    print('Error: no models in response', file=sys.stderr)
    sys.exit(1)


def vendor(model_id):
    """Group models by who serves them, for the bucket label."""
    if model_id.startswith('gemini'):
        return 'Gemini'
    if model_id.startswith('claude'):
        return 'Claude'
    if model_id.startswith('gpt'):
        return 'GPT-OSS'
    return None


# Models sharing a (remainingFraction, resetTime) pair share one quota pool.
buckets = {}
for model_id, info in models.items():
    quota = info.get('quotaInfo') or {}
    fraction = quota.get('remainingFraction')
    reset = quota.get('resetTime')
    # No resetTime means an internal model (tab_*/chat_*) with no user quota.
    if not isinstance(fraction, (int, float)) or not reset:
        continue
    key = (round(float(fraction), 6), reset)
    buckets.setdefault(key, set())
    v = vendor(model_id)
    if v:
        buckets[key].add(v)

items = []
for (fraction, reset), vendors in buckets.items():
    try:
        dt = datetime.datetime.strptime(reset, '%Y-%m-%dT%H:%M:%SZ').replace(
            tzinfo=datetime.timezone.utc)
    except ValueError:
        continue
    label = ' / '.join(sorted(vendors)) if vendors else 'Other'
    items.append({
        'label': label,
        'percentage_used': round((1 - fraction) * 100),
        'resets_at_epoch': int(dt.timestamp() * 1000),
    })

if not items:
    print('Error: no quota buckets parsed', file=sys.stderr)
    sys.exit(1)

items.sort(key=lambda i: i['resets_at_epoch'])

result = {
    'plan': 'Antigravity',
    'items': items,
    'updated_at': datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
}
with open(export_file, 'w') as f:
    json.dump(result, f, indent=2)

for item in items:
    print(f"  {item['label']}: {100 - item['percentage_used']}% left")
PY

status=$?
if [ $status -ne 0 ]; then
  write_error_json "$EXPORT_FILE" "quota parse failed"
  log_to_sqlite "$SERVICE" "$EXPORT_FILE"
  exit 1
fi

log_to_sqlite "$SERVICE" "$EXPORT_FILE"
