#!/bin/bash
# Runs one probe variant through `open` (so it starts like a real app) and prints its report.
#   probe.sh <store|exceptions> checks <label> [port]
#   probe.sh <store|exceptions> control <launchctl args...>
set -euo pipefail
cd "$(dirname "$0")"
variant=$1; shift
base=${AGENTBAR_BUNDLE_ID:-$(tr -d '[:space:]' < ../../.bundle-id 2>/dev/null || true)}
id="${base:-com.example.agentbar}.sandboxprobe.$variant"
report="$HOME/Library/Containers/$id/Data/report.txt"
rm -f "$report"
open -W -n "build/$variant/SandboxProbe.app" --args "$@"
cat "$report"
