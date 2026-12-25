#!/usr/bin/env bash
# Fail unless the branch release has the NuxOS that installer/flake.lock pins. Machines follow
# release, so an ISO with a newer NuxOS would take them back to an older one at their first
# update. Run this before building an ISO too, after `git fetch origin`.
set -euo pipefail
cd "$(dirname "$0")/.."
pin=$(jq -r '.nodes[.nodes.root.inputs.nuxos].locked.rev' installer/flake.lock)
release=$(git rev-parse --verify --quiet origin/release) || {
    echo "There is no origin/release. Run the workflow \"Weekly update\", which creates it, then \`git fetch origin\`." >&2
    exit 1
}
if ! git merge-base --is-ancestor "$pin" "$release" 2>/dev/null; then
    cat >&2 <<END
installer/flake.lock pins NuxOS $pin, which the branch release (${release:0:12}) doesn't have.
Machines installed from this ISO would go back to an older NuxOS at their first update.
Run \`nix flake update nuxos\` in installer/, which pins the newest release. If the installer needs
something newer, wait until the workflow "Weekly update" has published it, or start that by hand.
END
    exit 1
fi
echo "release has the pinned NuxOS, $pin."
