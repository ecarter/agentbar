#!/bin/bash
# Checks that AgentBar never opens a stray menu bar copy: --help and unknown flags exit,
# a second menu bar launch exits while another copy holds the lock, and a copy that is not
# installed never asks macOS about launch at login.
# Usage: scripts/test-entry.sh [path/to/AgentBar]   (default .build/debug/AgentBar)
set -uo pipefail
cd "$(dirname "$0")/.."
bin=${1:-.build/debug/AgentBar}
state=$(mktemp -d)
export AGENTBAR_STATE=$state
pass=0 fail=0

# Runs the binary for at most 5s; a run still going after that means it started the menu bar.
run() {
  "$bin" "$@" >"$state/out" 2>&1 & local pid=$!
  for _ in $(seq 50); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
  if kill -0 $pid 2>/dev/null; then kill $pid; wait $pid 2>/dev/null; code=hung; else wait $pid; code=$?; fi
}
expect() {  # name, wanted exit code, text the output must contain
  if [[ "$code" == "$2" ]] && grep -q -- "$3" "$state/out"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL $1: exit $code (wanted $2)"; sed 's/^/  | /' "$state/out"; fi
}

run --help;          expect "--help"          0 "usage: AgentBar"
run -h;              expect "-h"              0 "usage: AgentBar"
run --nope;          expect "unknown flag"    2 "unknown option --nope"
run --dump --verbose; expect "unknown + known" 2 "unknown option --verbose"
# A copy that isn't installed must not ask SMAppService: asking moves the login item to it.
run --login-item;    expect "not installed"   0 "launch at login: not asked"

# Hold the lock the way a running copy would, then try to start a second one.
python3 -c 'import fcntl,os,sys,time
f=os.open(sys.argv[1],os.O_RDWR|os.O_CREAT); fcntl.flock(f,fcntl.LOCK_EX); print("held",flush=True); time.sleep(30)' \
  "$state/menubar.lock" >"$state/holder" & holder=$!
for _ in $(seq 50); do grep -q held "$state/holder" 2>/dev/null && break; sleep 0.1; done
run;                 expect "second copy"     0 "already running"
kill $holder; wait $holder 2>/dev/null

rm -rf "$state"
echo "entry checks: $pass passed, $fail failed"
[[ $fail == 0 ]]
