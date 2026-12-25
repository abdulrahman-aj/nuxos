#!/usr/bin/env bash
# Run update-lock.sh and publish.sh against a bare repository, with a stub for `nix flake update`.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export GIT_CONFIG_GLOBAL=$tmp/gitconfig GIT_CONFIG_SYSTEM=/dev/null GITHUB_OUTPUT=$tmp/output PATH=$tmp/bin:$PATH
git config --global user.name test
git config --global user.email test@localhost
git config --global init.defaultBranch main
mkdir bin
printf '#!/bin/sh\ncat "%s" >distro/flake.lock\n' "$tmp/newest" >bin/nix
chmod +x bin/nix
git init -q --bare origin.git
git clone -q origin.git dev 2>/dev/null

lock() { jq -n --arg rev "$1" '{nodes: {nixpkgs: {locked: {rev: $rev}}}}'; }
newest() { lock "$1" >newest; }
merge_pr() { # FILE CONTENT: what an ordinary merge does to main
    git -C dev pull -q origin main 2>/dev/null || true
    mkdir -p "$(dirname "dev/$1")"
    echo "$2" >"dev/$1"
    git -C dev add -A && git -C dev commit -qm "$1" && git -C dev push -q origin HEAD:main
}
start() { # EVENT: the job "lock". Its checkout stays, as the commit that gets checked.
    rm -rf run output && touch output && git clone -q origin.git run
    (cd run && GITHUB_EVENT_NAME=$1 "$here/update-lock.sh" && git checkout -q .)
    LOCK=$(sed -n 's/^lock=//p' output)
    export LOCK
}
publish() { (cd run && "$here/publish.sh") &>log; }
at() { git -C origin.git rev-parse "$1"; }
content() { git -C origin.git show "release:$1"; }
ok() { echo "ok: $1"; }
trap 'echo "failed at line $LINENO"; cat log 2>/dev/null' ERR

lock a >old && merge_pr distro/flake.lock "$(cat old)"
newest b
start schedule
publish
[[ $(at main) == "$(at release)" && $(content distro/flake.lock) == "$(cat newest)" ]]
ok "the first run creates release, with the new packages, and main gets them too"

start workflow_dispatch
[[ -z $LOCK ]]
ok "nothing new to publish ends the run"

merge_pr feature 1
start schedule
[[ -z $LOCK ]]
ok "a scheduled run waits until the released packages are 4 days old"
start workflow_dispatch
publish
[[ $(at main) == "$(at release)" && $(at release) == "$(git -C dev rev-parse HEAD)" ]]
ok "a change to main alone is published as it is"

newest c
start workflow_dispatch
merge_pr feature 2
publish
[[ $(content feature) == 1 && $(content distro/flake.lock) == "$(cat newest)" ]]
[[ $(git -C origin.git show main:feature) == 2 && $(git -C origin.git show main:distro/flake.lock) == "$(cat newest)" ]]
ok "when main moves during the run, release gets only what was tested, and main keeps both"
start workflow_dispatch
publish
[[ $(at main) == "$(at release)" && $(content feature) == 2 ]]
ok "the next run publishes the rest"

newest d
merge_pr feature 3
KEEP_PACKAGES=true start workflow_dispatch
publish
[[ $(content feature) == 3 && $(content distro/flake.lock) == "$(lock c)" ]]
ok "a run told to keep the packages publishes only main"

start workflow_dispatch
merge_pr distro/flake.lock "$(lock e)"
before=$(at release)
if publish; then false; fi
[[ $(at release) == "$before" ]]
ok "when main's lock file changed too, nothing is published"
