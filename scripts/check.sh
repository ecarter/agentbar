#!/bin/bash
# Runs the tests, the agentbar-run checks and the launch-flag checks, then renders every menu state to design/render/.
set -uo pipefail
cd "$(dirname "$0")/.."
if ! out=$(swift test 2>&1); then
  echo "$out" | sed 's/\x1b\[[0-9;]*m//g' | grep -E 'error:|✘' | head -20
  echo "FAILED: build or tests"
  exit 1
fi
echo "$out" | grep 'tests in'
swift build -q || { echo "FAILED: build"; exit 1; }
scripts/test-wrapper.sh || exit 1
scripts/test-entry.sh || exit 1
mkdir -p design/render
.build/debug/AgentBar --render design/render
