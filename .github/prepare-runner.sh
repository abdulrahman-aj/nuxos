#!/usr/bin/env bash
# Make a GitHub-hosted runner fit for the checks: a render node, which the VM suites need
# (distro/bench/run-suites.sh) and Mesa draws in software, and room for the Nix store.
set -eu
sudo modprobe vgem
sudo udevadm settle
sudo chmod 666 /dev/dri/renderD128
# 12 GB of the 13 to 25 that a job needs beyond what's free. It takes a while, so don't wait.
sudo rm -rf /usr/local/lib/android &>/dev/null &
# The nightly update checks a lock file it hasn't committed yet.
[[ -z ${LOCK-} ]] || jq . <<<"$LOCK" >distro/flake.lock
