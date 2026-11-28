#!/bin/bash
# Build and launch the LLM usage overlay
set -e
cd "$(dirname "$0")"
./build.sh
echo "Launching LLM usage overlay..."
.build/show-llm-usage &
disown
echo "Running in background. PID: $!"
