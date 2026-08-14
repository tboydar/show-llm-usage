#!/bin/bash
# Install LaunchAgent for auto-start on login.
# Renders local.show-llm-usage.plist with this checkout's absolute path.
set -e
cd "$(dirname "$0")"
REPO_DIR="$(pwd)"
./build.sh
sed "s|__REPO_DIR__|${REPO_DIR}|g" local.show-llm-usage.plist > ~/Library/LaunchAgents/local.show-llm-usage.plist
launchctl load ~/Library/LaunchAgents/local.show-llm-usage.plist
echo "Installed! Will auto-start on login."
