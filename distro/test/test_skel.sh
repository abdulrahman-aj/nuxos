#!/usr/bin/env bash
# shellcheck disable=SC2329 # setup_* functions are called by name from run
# test_skel.sh SCRIPT: run nuxos-skel.sh against scratch homes and check it places starter
# files only where nothing of the user's is in the way, and always exits 0.
# Run: bash test/test_skel.sh modules/nuxos/nuxos-skel.sh (also the flake's skel check).
set -u
race_bin=
script=$(realpath "$1")
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export NUXOS_SKEL=$root/skel
mkdir -p "$NUXOS_SKEL/.config/niri"
echo seed-config >"$NUXOS_SKEL/.config/niri/config.kdl"
echo seed-profile >"$NUXOS_SKEL/.bash_profile"
mkdir -p "$NUXOS_SKEL/.config/dms/config.d"
echo '{ "acLockTimeout": 600, "batteryLockTimeout": 600, "lockBeforeSuspend": true }' >"$NUXOS_SKEL/.config/dms/config.d/00-nuxos-lock.json"
fails=0

# check NAME TEST...: record whether the test command succeeds.
check() {
    local name=$1
    shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; fails=$((fails + 1)); fi
}

# run CASE: run the script in a new home prepared by setup_CASE; leaves $home and $status.
run() {
    home=$root/$1
    mkdir -p "$home"
    "setup_$1"
    HOME=$home PATH=${race_bin:+$race_bin:}$PATH bash "$script" >"$root/$1.log" 2>&1
    status=$?
}

setup_fresh() { :; }
run fresh
check "fresh: exit 0" test "$status" -eq 0
check "fresh: config.kdl copied" grep -qx seed-config "$home/.config/niri/config.kdl"
check "fresh: .bash_profile copied" grep -qx seed-profile "$home/.bash_profile"
check "fresh: config.kdl is a writable 644 file" test "$(stat -c '%a' "$home/.config/niri/config.kdl")" = 644
check "fresh: config.kdl is not a link" test ! -L "$home/.config/niri/config.kdl"

# Stow folds ~/.config/niri into a link to the dotfiles package when only it provides that directory.
setup_stow() {
    mkdir -p "$home/dotfiles/home/.config/niri" "$home/.config"
    echo mine >"$home/dotfiles/home/.config/niri/overrides.kdl"
    ln -s ../dotfiles/home/.config/niri "$home/.config/niri"
}
run stow
check "stow-folded dir: exit 0" test "$status" -eq 0
check "stow-folded dir: nothing written into the dotfiles" test ! -e "$home/dotfiles/home/.config/niri/config.kdl"
check "stow-folded dir: link kept" test -L "$home/.config/niri"
check "stow-folded dir: skip logged" grep -q 'skip ~/.config/niri/config.kdl' "$root/stow.log"

setup_dangling() {
    mkdir -p "$home/.config/niri"
    ln -s /nonexistent/config.kdl "$home/.config/niri/config.kdl"
}
run dangling
check "dangling leaf link: exit 0" test "$status" -eq 0
check "dangling leaf link: kept as is" test "$(readlink "$home/.config/niri/config.kdl")" = /nonexistent/config.kdl
check "dangling leaf link: nothing created at its target" test ! -e /nonexistent/config.kdl

setup_existing() {
    mkdir -p "$home/.config/niri"
    echo edited >"$home/.config/niri/config.kdl"
}
run existing
check "existing file: exit 0" test "$status" -eq 0
check "existing file: unchanged" grep -qx edited "$home/.config/niri/config.kdl"

# A file where a directory belongs: skipped, not an error.
setup_filedir() { echo x >"$home/.config"; }
run filedir
check "file in place of a parent dir: exit 0" test "$status" -eq 0
check "file in place of a parent dir: unchanged" grep -qx x "$home/.config"

# A concurrent writer (first-login setup, a dotfile sync) creates config.kdl between the
# script's checks and its copy. Deterministic: a mkdir wrapper first in PATH writes the
# user's file as soon as the script creates ~/.config/niri, just before the copy.
race_bin=$root/race-bin
mkdir -p "$race_bin"
cat >"$race_bin/mkdir" <<EOS
#!$(command -v bash)
$(command -v mkdir) "\$@" || exit
for d in "\$@"; do
    [[ \$d == */.config/niri ]] && { set -o noclobber; echo user-edit >"\$d/config.kdl"; } 2>/dev/null
done
exit 0
EOS
chmod +x "$race_bin/mkdir"
setup_race() { :; }
run race
race_bin=
check "concurrent create: exit 0" test "$status" -eq 0
check "concurrent create: the user's file kept" grep -qx user-edit "$home/.config/niri/config.kdl"
check "concurrent create: logged as a skip" grep -q 'skip ~/.config/niri/config.kdl' "$root/race.log"
check "concurrent create: .bash_profile still copied" grep -qx seed-profile "$home/.bash_profile"

setup_profile() { echo 'export MINE=1' >"$home/.profile"; }
setup_bash_login() { echo 'export MINE=1' >"$home/.bash_login"; }
for f in .profile .bash_login; do
    run "${f#.}"
    check "existing $f: exit 0" test "$status" -eq 0
    check "existing $f: no .bash_profile to shadow it" test ! -e "$home/.bash_profile"
    check "existing $f: config.kdl still copied" grep -qx seed-config "$home/.config/niri/config.kdl"
done

# Dux settings from before NuxOS: a lock timeout in settings.json, another in a config.d file
# that Dux reads before the starter, and something unrelated.
setup_dux() {
    mkdir -p "$home/.config/dms/config.d"
    echo '{ "acLockTimeout": 60, "popupTransparency": 0.8 }' >"$home/.config/dms/settings.json"
    echo '{ "batteryLockTimeout": 0 }' >"$home/.config/dms/config.d/00-mine.json"
}
# What Dux ends up with: settings.json, then config.d in order, later files winning.
dux_reads() { jq -s -r "add | [.acLockTimeout, .batteryLockTimeout, .lockBeforeSuspend] | @tsv" "$home"/.config/dms/{settings,config.d/*}.json; }
run dux
check "Dux settings: the user's lock choices win, the other defaults apply" test "$(dux_reads)" = $'60\t0\ttrue'
setup_broken_dux() { mkdir -p "$home/.config/dms"; echo '{ "acLockTimeout": 60,' >"$home/.config/dms/settings.json"; }
run broken_dux
check "unreadable Dux settings: exit 0" test "$status" -eq 0
check "unreadable Dux settings: nothing that could override them" test ! -e "$home/.config/dms/config.d/00-nuxos-lock.json"

echo "$fails failed"
exit $((fails > 0))
