#!/usr/bin/env bash
# build-cost.sh OUTDIR REV: build cost of the system at REV, each in its own empty store so
# nothing on the host can make it look cheaper:
#   cold:        REV into an empty store.
#   incremental: baseline-run6 into a second store, then REV on top of it.
# Needs about 15 GB under OUTDIR; delete OUTDIR/*-store afterwards (chmod -R u+w first).
set -eu
out=$(realpath -m "$1") rev=$2
here=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'git -C "$here" worktree remove --force "$tmp/rev"; git -C "$here" worktree remove --force "$tmp/base" 2>/dev/null; rm -rf "$tmp"' EXIT
git -C "$here" worktree add -q --detach "$tmp/rev" "$rev"
git -C "$here" worktree add -q --detach "$tmp/base" baseline-run6
top=nixosConfigurations.nux.config.system.build.toplevel
git -C "$tmp/rev" log --oneline -1 >"$out/rev.txt"
"$here/bench/timed.sh" "$out/cold.log" nix build -L --no-link --store "$out/cold-store" "$tmp/rev#$top"
nix build --no-link --store "$out/inc-store" "$tmp/base#$top"
"$here/bench/timed.sh" "$out/incremental.log" nix build -L --no-link --store "$out/inc-store" "$tmp/rev#$top"
# Counts come from nix's plan, not from "copying path" lines, which also include the
# nixpkgs source that evaluation fetches into an empty store.
for f in cold incremental; do
    plan() { awk -v w="$1" '$1 == "these" && $3 == w {n = $2} $1 == "this" && $2 "s" == w {n = 1} END {print n + 0}' "$out/$f.log"; }
    echo "$f: $(tail -1 "$out/$f.log"), built $(plan derivations), fetched $(plan paths)"
done | tee "$out/summary.txt"
