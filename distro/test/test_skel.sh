#!/usr/bin/env bash
# test_skel.sh SCRIPT: a home without files gets the starter files, and nothing of the user's changes.
set -eu
script=$(realpath "$1") tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
skel=$tmp/skel root=$tmp/home
login() { HOME=$root bash "$script" "$skel"; }
fail() { echo "FAIL: $*" >&2; exit 1; }
config=.config/niri/config.kdl binds=.config/niri/dms/binds.kdl lock=.config/dms/config.d/00-nuxos-lock.json
mkdir "$root"
for f in .bash_profile "$config" "$binds" "$lock"; do install -Dm444 <(echo starter) "$skel/$f"; done

login
diff -r "$skel" "$root" || fail "a new home doesn't get every starter file"
[[ -w $root/$config && ! -L $root/$config ]] || fail "the user can't edit the copy"

echo mine >"$root/$config"
ln -sf /nonexistent "$root/.bash_profile"
rm "$root/$binds" "$root/$lock"
echo '{ "acLockTimeout": 0 }' >"$root/.config/dms/settings.json"
login
[[ $(<"$root/$config") == mine ]] || fail "the user's file was replaced"
[[ $(readlink "$root/.bash_profile") == /nonexistent ]] || fail "the user's link was replaced"
[[ ! -e $root/$lock ]] || fail "the user's lock settings were overridden"
[[ ! -e $root/$binds ]] || fail "the binds in the user's config.kdl were overridden"
echo ok
