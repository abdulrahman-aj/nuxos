#!/usr/bin/env bash
# timed.sh LOG CMD...: run CMD from the flake directory, log output, append exit code and wall time.
log=$1; shift
cd "$(dirname "$0")/.." || exit 1
start=$(date +%s)
"$@" >"$log" 2>&1
rc=$?
echo "EXIT $rc WALL $(($(date +%s) - start))s" >>"$log"
exit $rc
