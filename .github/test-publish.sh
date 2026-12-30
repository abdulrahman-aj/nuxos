#!/usr/bin/env bash
# Run the nightly and approval scripts against a bare repository, with a stub for `nix flake update`.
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
start() { # The job "lock". Its checkout stays, as the commit that gets checked.
    rm -rf run output && touch output && git clone -q origin.git run
    (cd run && "$here/update-lock.sh" && git checkout -q .)
    LOCK=$(sed -n 's/^lock=//p' output)
    export LOCK
}
publish() { [[ $LOCK ]] && (cd run && "$here/publish.sh") &>log; }
approve() { (cd run && git fetch -q --tags origin && "$here/approve.sh" "$1") &>log; }
at() { git -C origin.git rev-parse "$1"; }
content() { git -C origin.git show "testing:$1"; }
ok() { echo "ok: $1"; }
trap 'echo "failed at line $LINENO"; cat log 2>/dev/null' ERR

lock a >old && merge_pr distro/flake.lock "$(cat old)"
original=$(at main)
git -C origin.git branch release "$original"
newest b
start
publish
first=$(at testing)
[[ $(at release) == "$original" && $(at main) == "$first" && $(content distro/flake.lock) == "$(cat newest)" ]]
ok "the first run creates testing and updates main, leaving release alone"

start
[[ -z $LOCK ]]
ok "nothing new for testing ends the run even while release is behind"

merge_pr feature 1
start
publish
[[ $(at main) == "$(at testing)" && $(at testing) == "$(git -C dev rev-parse HEAD)" ]]
ok "the next night publishes a change to main alone"

newest c
start
merge_pr feature 2
untested=$(at main)
publish
tested=$(at testing)
[[ $(content feature) == 1 && $(content distro/flake.lock) == "$(cat newest)" ]]
[[ $(git -C origin.git show main:feature) == 2 && $(git -C origin.git show main:distro/flake.lock) == "$(cat newest)" ]]
ok "when main moves during the run, testing gets only what was tested, and main keeps both"
start
publish
latest=$(at testing)
[[ $(at main) == "$latest" && $(content feature) == 2 && $(at release) == "$original" ]]
ok "the next run publishes the rest"

if approve "$untested"; then false; fi
[[ $(at release) == "$original" ]]
ok "a merged change in testing's history was never itself tested"

approve "$tested"
[[ $(at release) == "$tested" && $(at testing) == "$latest" ]]
ok "approval picks the version that ran on a machine even after testing moved on"
approve "$latest"
[[ $(at release) == "$latest" ]]
ok "approval can also release the newest version"
if approve "$tested"; then false; fi
[[ $(at release) == "$latest" ]]
ok "even a tested version cannot take release backwards"

newest d
merge_pr feature 3
before=$(at main)
start
printf '%s\n' '#!/bin/sh' "[ \"\$1\" != refs/heads/testing ]" >origin.git/hooks/update
chmod +x origin.git/hooks/update
if publish; then false; fi
rm origin.git/hooks/update
rejected=$(git -C run rev-parse HEAD)
[[ $(at main) == "$before" && $(at testing) == "$latest" ]]
[[ -z $(git -C origin.git tag --list "tested/$rejected") ]]
ok "a rejected push leaves neither a package update nor a version that can be approved"

git -C run push -q origin "$rejected:refs/tags/tested/$rejected"
if approve "$rejected"; then false; fi
[[ $(at release) == "$latest" ]]
ok "a tag alone cannot release a version outside testing"

KEEP_PACKAGES=true start
publish
[[ $(content feature) == 3 && $(content distro/flake.lock) == "$(lock c)" ]]
ok "a run told to keep the packages publishes only main"

start
merge_pr distro/flake.lock "$(lock e)"
before=$(at testing)
if publish; then false; fi
[[ $(at testing) == "$before" && $(at release) == "$latest" ]]
ok "when main's lock file changed too, nothing is published"
