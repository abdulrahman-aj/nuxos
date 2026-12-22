#!/usr/bin/env bash
# Build every check of the flake except the VM suites, which need the internet and a GPU, so
# that distro/bench/run-suites.sh runs them outside the Nix sandbox.
set -euo pipefail
# shellcheck disable=SC2016 # ${name} is Nix
nix eval --raw ./distro#checks.x86_64-linux --apply 'checks: toString (map
    (name: "./distro#checks.x86_64-linux.${name}")
    (builtins.attrNames (removeAttrs checks [ "cases" "desktop" "desktop-negative" "distro" "distro-negative" ])))' |
    xargs nix build --no-link -L
