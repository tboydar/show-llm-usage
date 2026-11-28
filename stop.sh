#!/bin/bash
# Stop the LLM usage overlay
pkill -f "show-llm-usage" 2>/dev/null && echo "Stopped." || echo "Not running."
