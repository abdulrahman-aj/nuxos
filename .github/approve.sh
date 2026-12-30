#!/usr/bin/env bash
# Most ancestors of testing were never themselves published. Only publish.sh tags the ones that were.
set -euo pipefail
if [[ ! $1 =~ ^[0-9a-f]{40}$ || $(git show-ref --verify --hash "refs/tags/tested/$1" 2>/dev/null) != "$1" ]] ||
    ! git merge-base --is-ancestor "$1" origin/testing; then
    echo "Give the full commit of a version published to testing." >&2
    exit 1
fi
# A normal push refuses to go backwards, even if another approval just finished.
git push origin "$1:refs/heads/release"
