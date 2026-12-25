# nuxos: update NuxOS with one command. update.nix checks it with shellcheck and puts
# `set -euo pipefail` in front. It starts itself again as root, so sudo asks for the password
# once, and leaves root only for the caller's own Flatpak apps.
if [[ $* != update ]]; then
    echo "usage: nuxos update    update the system and Flatpak apps, and offer new firmware" >&2
    exit 2
fi
((EUID == 0)) || exec sudo "$0" update

# Dux's update button and a terminal can start two at once.
exec {running}>/run/nuxos-update.lock
if ! flock --nonblock "$running"; then
    echo "Another nuxos update is running." >&2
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

update_system() {
    local flake lock old new before installed changed switched=true
    # /etc/nixos may be a link into someone's dotfiles.
    flake=$(dirname "$(realpath /etc/nixos/flake.nix)")
    # Up to the switch, everything works on a copy of the lock. The empty cache is for being
    # offline: Nix would take a cached version for the latest, with only a warning.
    if ! { cp "$flake/flake.lock" "$tmp/old.lock" &&
        XDG_CACHE_HOME=$tmp/cache nix flake update --flake "$flake" --output-lock-file "$tmp/new.lock"; }; then
        fail "System: not updated, because the new version could not be downloaded. Nothing changed."
        return
    fi
    # `nuxos` is the name that every host keeps, whatever its hostname (templates/host).
    if ! nix build "$flake#nixosConfigurations.nuxos.config.system.build.toplevel" --out-link "$tmp/system" \
        --reference-lock-file "$tmp/new.lock" --no-write-lock-file; then
        fail "System: not updated, because the new version could not be built. Nothing changed."
        return
    fi
    if ! cmp "$flake/flake.lock" "$tmp/old.lock"; then
        fail "System: not updated, because $flake/flake.lock was edited meanwhile. Run this again."
        return
    fi
    # Beside the old lock, with its owner, to be renamed later: a full disk stops the update here.
    lock=$(realpath "$flake/flake.lock")
    if ! { staged=$(mktemp "$lock.XXXXXX") && cp -p --attributes-only "$lock" "$staged" && cat "$tmp/new.lock" >"$staged"; }; then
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

update_system
exec {running}>&- # or a helper that Flatpak leaves behind would keep the lock
update_flatpaks
printf '\n'
printf '%s\n' "${results[@]}"
if ! [[ /run/booted-system/kernel -ef /run/current-system/kernel &&
    /run/booted-system/kernel-modules -ef /run/current-system/kernel-modules ]]; then
    echo "Restart to use the new kernel."
fi

# Firmware comes last, because installing a boot loader deletes the firmware that waits on the ESP
# for a restart. After an error, that error stays the last thing on the screen. fwupdmgr leaves out
# firmware that needs a step by hand unless it runs on a terminal, so `script` gives it one.
if ((status == 0)) && [[ -t 0 && -t 1 ]] &&
    script -qec "fwupdmgr get-updates --no-metadata-check --no-unreported-check" /dev/null </dev/null &>/dev/null; then
    printf '\n'
    while read -rsn1 -t 0.1; do :; done # keys pressed before the question are no answer to it
    read -rp "There is new firmware for this computer or its devices. Look at it now? [y/N] " answer || echo
    if [[ ${answer,,} == @(y|yes) ]]; then
        # It asks about each device. firmware-questions.c makes only a typed y a yes there, too.
        LD_PRELOAD=$FIRMWARE_QUESTIONS fwupdmgr update --no-metadata-check || {
            status=1
            echo "Firmware: not all updated. The error is above. The next nuxos update offers it again."
        }
        capsules=("$(bootctl --print-esp-path 2>/dev/null || true)"/EFI/nixos/fw/*.cap)
        if [[ -e ${capsules[0]} ]]; then
            echo "Restart before the next update or rebuild, which would delete the firmware that waits for the restart."
        fi
    fi
fi
exit "$status"
