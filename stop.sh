#!/bin/bash
# Stop the token usage overlay
pkill -f "show-llm-usage" 2>/dev/null && echo "Stopped." || echo "Not running."
