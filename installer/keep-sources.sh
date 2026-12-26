#!/usr/bin/env bash
# keep-sources.sh DIRECTORY: keep the source of everything this checkout's ISO is built from.
# A directory can hold the sources of several ISOs, and a second run copies only what is new.
set -euo pipefail
to="file://$(realpath -m "$1")?compression=zstd"
cd "$(dirname "$0")"
# Every download that the build names by its hash: archives, Git checkouts, patches. jq -e fails if
# it finds none, as after a change of Nix's format.
nix derivation show -r "$(nix eval --raw .#iso.drvPath)" |
    jq -er '.derivations | to_entries[] | select(any(.value.outputs[]; has("hash"))) | "/nix/store/" + .key' |
    xargs nix-store --query --outputs | sort -u |
    nix copy --from https://cache.nixos.org --to "$to" --stdin
# nixpkgs, NuxOS and this repository: the build instructions and our patches.
nix flake archive --to "$to"
