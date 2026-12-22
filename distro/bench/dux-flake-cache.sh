#!/usr/bin/env bash
# For each Dux flake's default package, report whether its output is in the Dux
# or NixOS cache: with the flake's own nixpkgs lock, and with nixpkgs following ours.
set -u
ours=github:NixOS/nixpkgs/278fc0985ac9e8660f513971a9192699f0b63dd1
for repo in dux-shell dux-greeter dux-files dux-calendar dux-search; do
    for mode in own-lock follows-26.11; do
        args=()
        [[ $mode == follows-26.11 ]] && args=(--override-input nixpkgs "$ours")
        out=$(nix eval --raw "${args[@]}" "github:duxlabs-dev/$repo#packages.x86_64-linux.default.outPath" 2>/dev/null) || { echo "$repo $mode eval-failed"; continue; }
        where=none
        nix path-info --store https://nix-cache.duxlabs.dev "$out" >/dev/null 2>&1 && where=dux-cache
        nix path-info --store https://cache.nixos.org "$out" >/dev/null 2>&1 && where="$where+nixos-cache"
        echo "$repo $mode $where $out"
    done
done
