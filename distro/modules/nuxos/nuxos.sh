# nuxos: change this machine's settings, update NuxOS, or undo an update. update.nix checks it
# with shellcheck and puts `set -euo pipefail` in front.
profile=/nix/var/nix/profiles/system
update_lock=/run/nuxos-update.lock

# As the user, whose editor it is. The steps that need root ask sudo, which remembers the password
# for a few minutes.
edit() {
    local file flake installed answer partly=false
    ((EUID)) || { echo "Run this without sudo. It asks for the password itself." >&2; return 1; }
    # Applying a change would switch to the installed version, which may be the one that somebody
    # just left through the boot menu.
    if [[ ! $profile -ef /run/current-system ]]; then
        echo "A change can't be applied now, because the running version isn't the installed one. Wait for a running update, or restart. If that doesn't help, run: nuxos update
If you started an older version from the boot menu and want to stay on it, run: nuxos rollback" >&2
        return 1
    fi
    file=$(realpath -e "/etc/nixos/$1")
    flake=$(dirname "$(realpath /etc/nixos/flake.nix)")
    before=$(mktemp) # not local: the trap runs outside
    trap 'rm "$before"' EXIT
    cp "$file" "$before"
    open_editor "$file"
    if cmp -s "$file" "$before"; then
        echo "Nothing changed. To apply an earlier edit, run: sudo nixos-rebuild switch"
        return
    fi
    echo "Applying the settings. If an update is running, this waits for it."
    while true; do
        exec {running}<"$update_lock"
        flock "$running"
        installed=$(realpath "$profile") # only now, because an update may just have changed it
        # Without --no-reexec, a mistake would show its long error twice.
        if sudo nixos-rebuild switch --no-reexec --flake "$flake#nuxos"; then break; fi
        [[ $profile -ef $installed ]] || partly=true
        exec {running}<&- # an answer may take long, and the editor must not inherit the lock
        if $partly; then
            echo "Not fully applied. The error is above, and the system may already use some of the new settings."
        else
            echo "Not applied, and this changed nothing in the running system. The last lines of the error say why."
        fi
        read -rp "Edit again (e), undo the edit (u), or leave it for later (Enter)? " answer
        case $answer in
        e) open_editor "$file" ;;
        u)
            sudo cp "$before" "$file" || { trap - EXIT; echo "$file could not be written. Its old text is in $before"; return 1; }
            echo "The edit is undone."
            $partly || return 0 # otherwise the system has to go back too
            ;;
        *) echo "The edit stays in $file. Until it works, nuxos update may fail too."; return 1 ;;
        esac
    done
    echo "Done. The settings in $flake are applied."
}
# sudoedit refuses a file in a folder that the user can write to, such as their dotfiles. An editor
# that fails may have saved something, so `edit` goes on with what's in the file.
open_editor() { if [[ -w $1 ]]; then ${VISUAL:-${EDITOR:-nano}} "$1"; else sudoedit "$1"; fi || true; }

# An update starts this again as root, so sudo asks for the password once, and leaves root only for
# the caller's own Flatpak apps.
case $#:${1-} in
1:update | 1:rollback) ((EUID == 0)) || exec sudo "$0" "$1" ;;
1:edit | 2:edit) edit "${2-personal.nix}"; exit ;;
*)
    echo "usage: nuxos update         update the system and Flatpak apps
       nuxos rollback       go back to the version before, or stay on one started from the boot menu
       nuxos edit [FILE]    change personal.nix, or another file in /etc/nixos, and apply it" >&2
    exit 2
    ;;
esac

# Dux's update button and a terminal can start two at once.
exec {running}>"$update_lock"
if ! flock --nonblock "$running"; then
    echo "Another nuxos command is changing the system." >&2
    exit 1
fi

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
