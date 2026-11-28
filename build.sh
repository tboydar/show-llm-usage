#!/bin/bash
# Build the LLM usage floating overlay app
set -e
cd "$(dirname "$0")"
mkdir -p .build
mkdir -p .build/ModuleCache
swiftc Sources/main.swift -framework AppKit -module-cache-path .build/ModuleCache -O -o .build/show-llm-usage
echo "Build successful: .build/show-llm-usage"
