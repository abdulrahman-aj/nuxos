#!/bin/sh
# agents.sh: in the current environment, resolve and run each agent CLI. Prints one
# "NAME: exit=N" (or "NAME: not found") line per agent and exits 1 if any agent failed.
# POSIX sh and builtins only: the environment may lack bash and coreutils.
fail=0
for a in claude codex; do
    p=$(command -v "$a") || { echo "$a: not found"; fail=1; continue; }
    v=$("$a" --version 2>&1)
    s=$?
    [ "$s" -eq 0 ] || fail=1
    echo "$a: exit=$s $p $(printf '%s\n' "$v" | { read -r l; echo "$l"; })"
done
echo "PATH=$PATH"
exit "$fail"
