#!/usr/bin/env bash
# loc.sh REV GROUP...: line counts for the report's size inventory. Each GROUP is one argument
# of space-separated paths; files are read from git blobs at REV, so untracked files and local
# edits don't count.
set -eu
rev=$1
shift
for group in "$@"; do
    # shellcheck disable=SC2086 # a group is a list of paths
    n=$(git ls-tree -r --name-only "$rev" -- $group |
        while read -r f; do git cat-file blob "$rev:$f" | wc -l; done | awk '{s += $1} END {print s + 0}')
    printf '%s\t%s\n' "$n" "$group"
done
