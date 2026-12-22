# nuxos: update NuxOS with one command. update.nix checks it with shellcheck and puts
# `set -euo pipefail` in front. It starts itself again as root, so sudo asks for the password
# once, and leaves root only for the caller's own Flatpak apps.
if [[ $* != update ]]; then
    echo "usage: nuxos update    update the system and Flatpak apps" >&2
    exit 2
fi
((EUID == 0)) || exec sudo "$0" update

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT # or Ctrl+C would stop one step and start the next
status=0
results=() # printed last, together
fail() { status=1 results+=("$1"); }

update_system() {
    local flake old new changed profile=/nix/var/nix/profiles/system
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
    # The lock stays new even if the switch fails, because the installed system is new then too:
    # with the old lock, the next nixos-rebuild would quietly go back. cp keeps the file's owner.
    cp "$tmp/new.lock" "$flake/flake.lock"
    old=$(realpath /run/current-system)
    new=$(realpath "$tmp/system")
    if [[ $(realpath /run/current-system "$profile" | uniq) == "$new" ]]; then
        results+=("System: already up to date.")
    elif nixos-rebuild switch --store-path "$new" --diff; then
        changed=$(nix store diff-closures "$old" "$new" | grep -c →) || true # grep fails on 0
        results+=("System: updated. Packages changed, listed above: $changed.")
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
update_flatpaks
printf '\n'
printf '%s\n' "${results[@]}"
if ! [[ /run/booted-system/kernel -ef /run/current-system/kernel &&
    /run/booted-system/kernel-modules -ef /run/current-system/kernel-modules ]]; then
    echo "Restart to use the new kernel."
fi
exit "$status"
