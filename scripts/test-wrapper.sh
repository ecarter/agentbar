#!/bin/bash
# Runs agentbar-run for real against throwaway commands and checks its exit status and run log.
# Prints FAILED and exits 1 if any check fails. Usage: scripts/test-wrapper.sh [path to agentbar-run]
set -u
cd "$(dirname "$0")/.."
bin="${1:-.build/debug/agentbar-run}"
[[ -x "$bin" ]] || { echo "FAILED: no $bin (swift build first)"; exit 1; }
export AGENTBAR_STATE
AGENTBAR_STATE=$(mktemp -d)
trap 'rm -rf "$AGENTBAR_STATE"' EXIT
fails=0
pass=0

check() {  # check <name> <command...>
  local name=$1; shift
  if "$@"; then pass=$((pass + 1)); else echo "FAIL: $name"; fails=$((fails + 1)); fi
}
has() { grep -q -- "$2" "$AGENTBAR_STATE/$1.jsonl" 2>/dev/null; }
lines() { [[ $(wc -l < "$AGENTBAR_STATE/$1.jsonl" 2>/dev/null) -eq $2 ]]; }
wait_start() { for _ in $(seq 40); do has "$1" '"event":"start"' && return; sleep 0.05; done; }

"$bin" t.ok -- /bin/sh -c 'exit 0'; rc=$?
check "exit 0 passes through" test $rc -eq 0
check "exit 0 logged" has t.ok '"event":"end","exit":0'
check "one start, one end" lines t.ok 2

"$bin" t.fail -- /bin/sh -c 'exit 3'; rc=$?
check "exit 3 passes through" test $rc -eq 3
check "exit 3 logged" has t.fail '"exit":3'

out=$("$bin" t.out -- /bin/sh -c 'echo "$AGENTBAR_LABEL"')
check "stdout passes through, label exported" test "$out" = t.out

"$bin" t.result -- /bin/sh -c 'printf "6 frames · 2.1 GB\nwarn\nhttp://localhost:8080/renders\n" > "$AGENTBAR_RESULT"'
check "result text logged" has t.result '"result":"6 frames · 2.1 GB"'
check "result level logged" has t.result '"level":"warn"'
check "result link logged" has t.result '"link":"http://localhost:8080/renders"'
check "result file removed" test ! -e "$AGENTBAR_STATE/t.result.result"

# A non-interactive sh can't trap a signal it was started with ignored, so this also proves the
# job gets SIGTERM at its default even though the wrapper ignores it.
"$bin" t.term -- /bin/sh -c "trap 'touch $AGENTBAR_STATE/got-term; exit 0' TERM; while :; do sleep 0.05; done" &
pid=$!
wait_start t.term; sleep 0.3
kill -TERM $pid; wait $pid; rc=$?
check "SIGTERM reaches the job" test -e "$AGENTBAR_STATE/got-term"
check "job's own exit after TERM" test $rc -eq 0

"$bin" t.killed -- /bin/sleep 30 &
pid=$!
wait_start t.killed; sleep 0.3
kill -TERM $pid; wait $pid; rc=$?
check "wrapper dies of the job's signal" test $rc -eq 143
check "signal logged" has t.killed '"signal":15'
check "sleep is gone" bash -c '! pgrep -f "^/bin/sleep 30$" >/dev/null'

"$bin" t.missing -- /no/such/command; rc=$?
check "missing command exits 127" test $rc -eq 127
check "missing command logged" has t.missing '"exit":127'

"$bin" t.lost -- /bin/sleep 31 &
pid=$!
wait_start t.lost; sleep 0.3
kill -KILL $pid; wait $pid 2>/dev/null
pkill -f '^/bin/sleep 31$'
check "SIGKILL leaves a start with no end" lines t.lost 1

if [[ $fails -gt 0 ]]; then echo "FAILED: $fails of $((pass + fails)) wrapper checks"; exit 1; fi
echo "wrapper: $pass checks passed"
