#!/usr/bin/env bash
# Publish what passed the checks, this checkout of main with $LOCK as its lock file: add the
# lock file to main and point testing at the exact version we checked.
set -euo pipefail
jq . <<<"$LOCK" >distro/flake.lock
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
rev=$(jq -r .nodes.nixpkgs.locked.rev distro/flake.lock)
git diff --quiet || git commit -m "Update packages to nixos-unstable ${rev:0:12}" distro/flake.lock
tested=$(git rev-parse HEAD)

# If main moved since the checks started, this makes a merge commit, which the next run checks.
# Push together so a rejected update cannot leave a tag for a version we never published.
git fetch origin main
git checkout --detach FETCH_HEAD
git merge --no-edit "$tested"
git push --atomic origin HEAD:refs/heads/main "$tested:refs/heads/testing" "$tested:refs/tags/tested/$tested"
