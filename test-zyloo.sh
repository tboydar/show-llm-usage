#!/bin/bash
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/_lib.sh"
opencli_goto "https://zyloo.io/dashboard/billing/subscription"
sleep 5
oc_browser eval 'document.body.innerText'
