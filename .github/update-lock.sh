#!/usr/bin/env bash
# Put distro/flake.lock in this step's "lock" output, on one line, with the newest packages unless
# KEEP_PACKAGES is true. The output stays empty, which ends the run, when release already has
# everything or a scheduled run isn't needed.
set -euo pipefail
# The age of its packages, because a run with KEEP_PACKAGES publishes without newer ones. 0: no release yet
released=$(git log -1 --format=%ct origin/release -- distro/flake.lock 2>/dev/null || echo 0)
if [[ $GITHUB_EVENT_NAME == schedule ]] && (($(date +%s) - released < 4 * 86400)); then
    echo "The packages in release are less than 4 days old."
    exit
fi
[[ ${KEEP_PACKAGES-} == true ]] || nix flake update --flake ./distro
if git diff --quiet origin/release 2>/dev/null; then
    echo "release already has everything."
    exit
fi
echo "lock=$(jq -c . distro/flake.lock)" >>"$GITHUB_OUTPUT"
