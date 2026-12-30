#!/usr/bin/env bash
# Put distro/flake.lock in this step's "lock" output, on one line, with the newest packages unless
# KEEP_PACKAGES is true. An empty output ends the run when testing already has everything.
set -euo pipefail
[[ ${KEEP_PACKAGES-} == true ]] || nix flake update --flake ./distro
if git diff --quiet origin/testing 2>/dev/null; then
    echo "testing already has everything."
    exit
fi
echo "lock=$(jq -c . distro/flake.lock)" >>"$GITHUB_OUTPUT"
