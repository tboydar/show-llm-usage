#!/bin/bash
# Build and launch the token usage overlay
set -e
cd "$(dirname "$0")"
./build.sh
echo "Launching Claude Token Usage overlay..."
.build/show-llm-usage &
disown
echo "Running in background. PID: $!"
