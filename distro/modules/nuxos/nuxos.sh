# nuxos: update NuxOS, or go back to the version before, with one command. update.nix checks it
# with shellcheck and puts `set -euo pipefail` in front. It starts itself again as root, so sudo
# asks for the password once, and leaves root only for the caller's own Flatpak apps.
if [[ $* != update && $* != rollback ]]; then
    echo "usage: nuxos update      update the system and Flatpak apps
       nuxos rollback    go back to the previous version of the system, or keep
                         the older one that you started from the boot menu" >&2
    exit 2
fi
((EUID == 0)) || exec sudo "$0" "$1"

# Dux's update button and a terminal can start two at once.
exec {busy}>/run/nuxos-update.lock
if ! flock --nonblock "$busy"; then
    echo "Another nuxos update or rollback is running." >&2
    exit 1
fi

tmp=$(mktemp -d)
staged=
trap 'rm -rf "$tmp" ${staged:+"$staged"}' EXIT
trap 'exit 130' INT # or Ctrl+C would stop one step and start the next
trap 'exit 129' HUP # or a closed terminal could leave the files above behind
status=0
results=() # printed last, together
fail() { status=1 results+=("$1"); }

# /etc/nixos may be a link into someone's dotfiles.
flake=$(dirname "$(realpath /etc/nixos/flake.nix)")

# Every system installed gets a number, as in the boot menu. Going back installs the older one
# again under a new number: 1 is A, 2 is B, 3 is A. So whatever comes after the oldest number of
# the system in use, and is another one, was left.
profile=/nix/var/nix/profiles/system
numbers() { printf '%s\n' "$profile"-*-link | sed 's/.*-\([0-9]*\)-link$/\1/' | sort -rn; }
installed=$(readlink "$profile" | sed 's/.*-\([0-9]*\)-link$/\1/')
running= # stays empty after `nixos-rebuild test`, or when its number was deleted
for n in "$installed" $(numbers); do
    for system in "$profile-$n-link"{,/specialisation/*}; do
        if [[ ! $running && $system -ef /run/current-system ]]; then running=$n; fi
    done
done

# oldest NUMBER: the first number of the same system.
oldest() {
    local n found=$1
    for n in $(numbers); do
        if [[ $profile-$n-link -ef $profile-$1-link ]]; then found=$n; fi
    done
    echo "$found"
}

# Whether a system was installed since the computer started. If not, and another one is running,
# the user started that one from the boot menu. btime follows later corrections of the clock,
# which the times of files made during the start don't.
installed_now() { (($(stat -c %Y "$profile") >= $(awk '/^btime/ {print $2}' /proc/stat))); }

# The date of the NuxOS that a system was built from. 0 if the system has no lock, which the
# host's flake.nix puts there.
release() {
    jq '.nodes[.nodes[.root].inputs.nuxos].locked.lastModified // 0' "$1/etc/nuxos/flake.lock" 2>/dev/null || echo 0
}

# has_left NEW USING: whether the user had the system NEW, or its NuxOS, and went back from it to
# number USING.
has_left() {
    local n new using first
    [[ ! $1 -ef $profile-$2-link ]] || return 1
    new=$(release "$1") using=$(release "$profile-$2-link") first=$(oldest "$2")
    for n in $(numbers); do
        if ((new > using)); then
            # By date, because it isn't the same system if /etc/nixos changed since.
            (($(release "$profile-$n-link") != new)) || return 0
        elif ((n > first)) && [[ $1 -ef $profile-$n-link ]]; then
            return 0
        fi
    done
    return 1
}

# Beside the old lock, with its owner, to be renamed later: a full disk stops everything here.
stage_lock() {
    lock=$(realpath "$flake/flake.lock")
    staged=$(mktemp "$lock.XXXXXX") && cp -p --attributes-only "$lock" "$staged" && cat "$1" >"$staged"
}

update_system() {
    local old new before using source dir changed switched=true
    # Up to the switch, everything works on a copy of the lock. The empty cache is for being
    # offline: Nix would take a cached version for the latest, with only a warning.
    if ! { cp "$flake/flake.lock" "$tmp/old.lock" &&
        XDG_CACHE_HOME=$tmp/cache nix flake update --flake "$flake" --output-lock-file "$tmp/new.lock"; }; then
        fail "System: not updated, because the new version could not be downloaded. Nothing changed."
        return
    fi
    # Built from a copy with the new lock, because each system keeps the lock it finds there, for
    # `nuxos rollback`. Nix makes the copy, as it leaves out what a Git repository doesn't track.
    # Without the empty registry it would download one, which a path doesn't need.
    # `nuxos` is the name that every host keeps, whatever its hostname (templates/host).
    if ! { nix flake prefetch --flake-registry "" --json "$flake" >"$tmp/flake.json" &&
        source=$(jq -r .storePath "$tmp/flake.json") && dir=$(jq -r '.locked.dir // ""' "$tmp/flake.json") &&
        cp -r "$source" "$tmp/source" && cp --remove-destination "$tmp/new.lock" "$tmp/source/$dir/flake.lock" &&
        nix build "path:$tmp/source?dir=$dir#nixosConfigurations.nuxos.config.system.build.toplevel" \
            --out-link "$tmp/system" --no-write-lock-file; }; then
        fail "System: not updated, because the new version could not be built. Nothing changed."
        return
    fi
    if ! cmp "$flake/flake.lock" "$tmp/old.lock"; then
        fail "System: not updated, because $flake/flake.lock was edited meanwhile. Run this again."
        return
    fi
    new=$(realpath "$tmp/system")
    using=$installed
    installed_now || using=${running:-$installed}
    if has_left "$new" "$using"; then
        results+=("System: not updated, because that would bring back the version that you left. The next NuxOS update installs as usual.")
        [[ $using == "$installed" ]] ||
            results+=("After a restart, the version that you left starts again. To stay on this one, run: nuxos rollback")
        return
    fi
    if ! stage_lock "$tmp/new.lock"; then
        fail "System: not updated, because $lock could not be written. Nothing changed."
        return
    fi
    old=$(realpath /run/current-system)
    before=$(realpath /run/current-system /nix/var/nix/profiles/system | uniq)
    # The lock goes with the installed system, also when switching fails: with the old lock and the
    # new system, the next nixos-rebuild would quietly go back. So Ctrl+C or a closed terminal
    # can't stop this part.
    trap '' INT HUP
    if [[ $before != "$new" ]]; then
        nixos-rebuild switch --store-path "$new" --diff || switched=false
    fi
    if [[ $profile -ef $new ]]; then mv "$staged" "$lock"; fi
    trap 'exit 130' INT
    trap 'exit 129' HUP

    if [[ $before == "$new" ]]; then
        results+=("System: already up to date.")
    elif $switched; then
        changed=$(nix store diff-closures "$old" "$new" | grep -c →) || true # grep fails on 0
        results+=("System: updated. Packages changed, listed above: $changed.")
    elif [[ ! $profile -ef $new ]]; then
        fail "System: not updated, because the new version could not be installed. The error is above. Nothing changed."
    else
        fail "System: the new version is installed, but switching to it failed. The error is above. The boot menu still has the previous version."
    fi
}

# Only for the next start: going back while everything runs could break the session, and most
# versions have a kernel of their own, which needs a restart anyway.
rollback_system() {
    local n first date target='' own_lock
    if [[ ! $running ]]; then
        fail "System: not rolled back, because the running version isn't in the boot menu. Start one from the menu and run this again."
        return
    elif [[ $running != "$installed" ]]; then
        if installed_now && (($(oldest "$installed") < running)); then
            results+=("System: already rolled back. Restart to use the previous version.")
            return
        fi
        target=$running
    else
        first=$(oldest "$running")
        for n in $(numbers); do
            if ((n < first)); then target=$n && break; fi
        done
        if [[ ! $target ]]; then
            fail "System: not rolled back, because there is no earlier version."
            return
        fi
    fi
    own_lock=$profile-$target-link/etc/nuxos/flake.lock
    if [[ -e $own_lock ]] && ! stage_lock "$own_lock"; then
        fail "System: not rolled back, because $lock could not be written. Nothing changed."
        return
    fi
    # The new number goes last: if this is cut off before, running it again finds the same version.
    trap '' INT HUP
    if ! "$profile-$target-link/bin/switch-to-configuration" boot; then
        fail "System: not rolled back, because the boot menu could not be changed. The error is above."
        return
    elif ! { { [[ ! $staged ]] || mv "$staged" "$lock"; } && nix-env -p "$profile" --set "$(realpath "$profile-$target-link")"; }; then
        fail "System: not rolled back completely. The error is above. Run this again."
        return
    fi
    if [[ $target == "$running" ]]; then
        results+=("System: the running version stays, also after a restart.")
    else
        date=$(date -d "@$(stat -c %Y "$profile-$target-link")" +%F)
        results+=("System: rolled back to the version installed on $date. Restart to use it.")
    fi
    results+=("Your own settings in /etc/nixos, Flatpak apps and firmware stay as they are.")
    [[ $staged ]] || fail "This version has no copy of its flake.lock, so nixos-rebuild would bring back the one that you left."
}

update_flatpaks() {
    command -v flatpak >/dev/null || return 0 # a host may turn Flatpak off
    local ok=true
    try_flatpaks --system || ok=false
    [[ -z ${SUDO_USER-} ]] || try_flatpaks --user sudo -u "$SUDO_USER" || ok=false
    if $ok; then results+=("Flatpak apps: up to date."); else fail "Flatpak apps: not all updated. The error is above."; fi
}

# try_flatpaks --system|--user [COMMAND...]: COMMAND runs flatpak as someone else. Listing the
# updates fails when a remote can't be reached, where `flatpak update` only warns.
try_flatpaks() {
    "${@:2}" flatpak remote-ls "$1" --updates && "${@:2}" flatpak update "$1" --assumeyes --noninteractive
}

if [[ $1 == rollback ]]; then
    rollback_system
    printf '\n'
    printf '%s\n' "${results[@]}"
    exit "$status"
fi
update_system
exec {busy}>&- # or a helper that Flatpak leaves behind would keep the lock
update_flatpaks
printf '\n'
printf '%s\n' "${results[@]}"
if ! [[ /run/booted-system/kernel -ef /run/current-system/kernel &&
    /run/booted-system/kernel-modules -ef /run/current-system/kernel-modules ]]; then
    echo "Restart to use the new kernel."
fi
# Only a hint, because firmware should never change unnoticed, and `fwupdmgr update` without a
# terminal installs it without asking. Also without a terminal, fwupdmgr leaves out firmware that
# needs a step by hand, so `script` gives it one. fwupd usually isn't running, and if D-Bus starts it
# for fwupdmgr, that fails when it takes more than 25 seconds.
if ((status == 0)) && timeout --foreground 60 systemctl start fwupd &>/dev/null &&
    timeout --foreground 30 script -ec "fwupdmgr get-updates --no-metadata-check --no-unreported-check" \
        /dev/null </dev/null &>/dev/null; then
    echo "Firmware updates are available. To install them: fwupdmgr update"
fi
exit "$status"
