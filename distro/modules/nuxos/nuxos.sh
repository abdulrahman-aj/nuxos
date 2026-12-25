# nuxos: update NuxOS, or undo that. update.nix checks it with shellcheck and puts
# `set -euo pipefail` in front. It starts itself again as root, so sudo asks for the password
# once, and leaves root only for the caller's own Flatpak apps.
if [[ $* != update && $* != rollback ]]; then
    echo "usage: nuxos update      update the system and Flatpak apps
       nuxos rollback    go back to the version before, or stay on one started from the boot menu" >&2
    exit 2
fi
((EUID == 0)) || exec sudo "$0" "$1"

# Dux's update button and a terminal can start two at once.
exec {running}>/run/nuxos-update.lock
if ! flock --nonblock "$running"; then
    echo "Another nuxos update or rollback is running." >&2
    exit 1
fi

profile=/nix/var/nix/profiles/system
left=/var/lib/nuxos/left # what the user went back from: NuxOS revisions and systems, one on each line
rolled_back=/run/nuxos-rolled-back # the system that `nuxos rollback` chose for the next start
tmp=$(mktemp -d)
staged=
trap 'rm -rf "$tmp" "$left.new" ${staged:+"$staged"}' EXIT
trap 'exit 130' INT # or Ctrl+C would stop one step and start the next
trap 'exit 129' HUP # or a closed terminal could leave the files above behind
status=0
results=() # printed last, together
fail() { status=1 results+=("$1"); }

# /etc/nixos may be a link into someone's dotfiles.
flake=$(dirname "$(realpath /etc/nixos/flake.nix)")
lock=$(realpath "$flake/flake.lock")

# Beside the old lock, with its owner, to be renamed later: a full disk stops everything here.
stage_lock() { staged=$(mktemp "$lock.XXXXXX") && cp -p --attributes-only "$lock" "$staged" && cat "$1" >"$staged"; }

# The NuxOS revision that a lock names. Nothing if the host's input has no revision or another name.
revision() { jq -r '.nodes[.nodes[.root].inputs.nuxos].locked.rev // empty' "$1" 2>/dev/null || true; }
# A system's lines in the list. The user's own changes make another system of the same revision.
lines() { realpath "$1" && revision "$1/etc/nuxos/flake.lock"; }
was_left() { grep -qsxFf - "$left"; } # any of the lines it reads

update_system() {
    local old new before installed changed latest locked source dir switched=true
    # Up to the switch, everything works on a copy of the lock. The empty cache is for being
    # offline: Nix would take a cached version for the latest, with only a warning.
    if ! { cp "$flake/flake.lock" "$tmp/old.lock" &&
        XDG_CACHE_HOME=$tmp/cache nix flake update --flake "$flake" --output-lock-file "$tmp/new.lock"; }; then
        fail "System: not updated, because the new version could not be downloaded. Nothing changed."
        return
    fi
    latest=$(revision "$tmp/new.lock") locked=$(revision "$tmp/old.lock")
    if [[ $latest != "$locked" ]] && was_left <<<"$latest"; then
        results+=("System: not updated, because the newest NuxOS is the version that you went back from. The next one installs as usual.")
        return
    elif [[ $latest && $latest == "$locked" && ! $profile -ef /run/current-system ]]; then
        # After an update that failed at the boot menu, a restart wouldn't start the installed one.
        if ! "$profile/bin/switch-to-configuration" boot; then
            fail "System: the installed version isn't the running one, and the boot menu could not be set to start it. The error is above."
            return
        fi
        results+=("System: not updated. There is no newer NuxOS, and the running version isn't the installed one, which starts after a restart."
            "If you started an older version from the boot menu and want to stay on it, run: nuxos rollback")
        return
    fi
    # Built from a copy with the new lock, because each system keeps the lock it finds there. Nix
    # makes the copy, without files that Git doesn't track, and would download a registry for it.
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
    if ! stage_lock "$tmp/new.lock"; then
        fail "System: not updated, because $lock could not be written. Nothing changed."
        return
    fi
    old=$(realpath /run/current-system)
    new=$(realpath "$tmp/system")
    before=$(realpath /run/current-system /nix/var/nix/profiles/system | uniq)
    # The lock goes with the installed system, also when switching fails: with the old lock and the
    # new system, the next nixos-rebuild would quietly go back. So Ctrl+C or a closed terminal
    # can't stop this part.
    trap '' INT HUP
    if [[ $before != "$new" ]]; then
        nixos-rebuild switch --store-path "$new" --diff || switched=false
    fi
    installed=$(realpath /nix/var/nix/profiles/system)
    if [[ $installed == "$new" ]]; then mv "$staged" "$lock"; fi
    trap 'exit 130' INT
    trap 'exit 129' HUP

    if [[ $before == "$new" ]]; then
        results+=("System: already up to date.")
    elif $switched; then
        changed=$(nix store diff-closures "$old" "$new" | grep -c →) || true # grep fails on 0
        results+=("System: updated. Packages changed, listed above: $changed.")
    elif [[ $installed != "$new" ]]; then
        fail "System: not updated, because the new version could not be installed. The error is above. Nothing changed."
    else
        fail "System: the new version is installed, but switching to it failed. The error is above. The boot menu still has the previous version."
    fi
}

# Only for the next start, because going back while everything runs could break the session.
rollback_system() {
    local link number target='' older=false
    if [[ $rolled_back -ef $profile && ! $profile -ef /run/current-system ]]; then
        results+=("System: already rolled back. Restart to use the previous version.")
        return
    fi
    # From the newest: the running version, if it was started from the boot menu. Otherwise the
    # first one older than the installed version that wasn't left before.
    for link in $(printf '%s\n' "$profile"-*-link | sort -rV); do
        if [[ $link -ef $profile ]]; then
            older=true
        elif [[ $link -ef /run/current-system ]] || { $older && [[ $profile -ef /run/current-system ]] &&
            ! lines "$link" | was_left; }; then
            target=$link number=${link##*system-}
            break
        fi
    done
    if [[ ! $target ]]; then
        fail "System: not rolled back, because there is no earlier version that you haven't left before, or the running one isn't in the boot menu. To choose one yourself, start it from the boot menu and run this there."
        return
    fi
    # The new list has the installed version, if it's newer than the target, but not the target.
    if ! { stage_lock "$target/etc/nuxos/flake.lock" && install -d "${left%/*}" && touch "$left" &&
        { cat "$left" && { ! $older || lines "$profile"; }; } |
        awk 'NR == FNR { seen[$0]++; next } !seen[$0]++' <(lines "$target") - >"$left.new" && chmod a+r "$left.new"; }; then
        fail "System: not rolled back. The error is above. Nothing changed."
        return
    fi
    # The profile goes last: if this is cut off before, running it again does the same.
    trap '' INT HUP
    if ! { "$target/bin/switch-to-configuration" boot && mv "$left.new" "$left" && mv "$staged" "$lock" &&
        ln -sfn "$(realpath "$target")" "$rolled_back" && nix-env -p "$profile" --switch-generation "${number%-link}"; }; then
        fail "System: not rolled back, or only partly. The error is above. Run this again."
        return
    elif [[ $target -ef /run/current-system ]]; then
        results+=("System: the running version stays, also after a restart.")
    else
        results+=("System: rolled back to the version installed on $(date -d "@$(stat -c %Y "$target")" +%F). Restart to use it.")
    fi
    results+=("Your own settings in /etc/nixos, Flatpak apps and firmware stay as they are.")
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
    printf '%s\n' '' "${results[@]}"
    exit "$status"
fi
update_system
exec {running}>&- # or a helper that Flatpak leaves behind would keep the lock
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
