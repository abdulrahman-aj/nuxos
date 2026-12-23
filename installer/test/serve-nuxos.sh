#!/usr/bin/env bash
# serve-nuxos.sh SRV: what the VM tests need from the build host. SRV/nuxos.git is a bare clone of
# the NuxOS repository that has the commit flake.lock pins. Push it there from a checkout:
#   git -C NUXOS_CHECKOUT push ssh://HOST/SRV/nuxos.git REV:refs/heads/pinned
#
# Puts that commit's source in the Nix store, where Nix finds it by its hash, because it can't
# download it while the repository is private. Makes two commits on top of it. The branch release
# writes /etc/nuxos-fixture, so an installed host has a newer NuxOS to update to, and its system
# shows which one it runs. The branch small has no desktop, for quicker test installs.
#
# Then starts three user units, which VMs reach as 10.0.2.2 (QEMU user networking):
#   nuxos-file-server  SRV over HTTP on port 8419
#   nuxos-github       the repository as GitHub would serve it, on port 8443 (github.py)
#   nuxos-store-cache  this host's Nix store as a binary cache on port 8420, with the signatures
#                      its paths came with, so that test installs download less
set -euo pipefail
srv=$(realpath -m "$1")
repo=$srv/nuxos.git
here=$(realpath "$(dirname "$0")")

[ -d "$repo" ] || git init -q --bare "$repo"
rev=$(nix eval --raw --impure --expr "(builtins.fromJSON (builtins.readFile $here/../flake.lock)).nodes.nuxos.locked.rev")
git -C "$repo" cat-file -e "$rev" || { echo "push $rev to $repo first, as described in $0" >&2; exit 1; }
source=$(nix eval --raw --impure --expr "\"\${builtins.fetchGit { url = \"file://$repo\"; rev = \"$rev\"; allRefs = true; }}\"")
nix-store --add-root "$srv/nuxos-source" --realise "$source" >/dev/null

# on REV BRANCH MODULE: make BRANCH a commit on REV that has MODULE as NuxOS's module.
on() {
  local old='nixosModules.default = ./modules/nuxos;' flake blob next
  git -C "$repo" rev-parse -q --verify "$2^" 2>/dev/null | grep -qx "$1" && return # made before
  flake=$(git -C "$repo" show "$1:distro/flake.nix")
  [[ $flake == *"$old"* ]] || { echo "distro/flake.nix has no '$old' to change" >&2; exit 1; }
  blob=$(git -C "$repo" hash-object -w --stdin <<<"${flake/"$old"/"nixosModules.default = $3;"}")
  export GIT_INDEX_FILE=$srv/index
  git -C "$repo" read-tree "$1"
  git -C "$repo" update-index --cacheinfo "100644,$blob,distro/flake.nix"
  next=$(git -C "$repo" -c user.name=fixture -c user.email=fixture@localhost \
    commit-tree "$(git -C "$repo" write-tree)" -p "$1" -m "fixture: $2, for the installer's tests")
  rm "$GIT_INDEX_FILE"
  git -C "$repo" update-ref "refs/heads/$2" "$next"
  echo "$2 = $next (on $1)"
}

on "$rev" release '{ imports = [ ./modules/nuxos ]; environment.etc.nuxos-fixture.text = "newer"; }'
# What the session check and the host template need, and swap, without the template's apps.
on "$rev" small '{ pkgs, ... }: {
        imports = [ ./modules/nuxos/swap.nix ];
        nixpkgs.overlays = [ (_: prev: nixpkgs.lib.genAttrs
          [ "firefox" "bazaar" "loupe" "celluloid" "gnome-text-editor" "gnome-calculator" "neovim" ] (_: prev.emptyDirectory)) ];
        boot.kernelPackages = pkgs.linuxPackages_latest;
        console.useXkbConfig = true;
        nix.settings.experimental-features = [ "nix-command" "flakes" ];
        environment.etc.nuxos-small.text = "";
        documentation.enable = false;
      }'

unit() { systemctl --user is-active -q "$1" || systemd-run --user --collect --unit "$1" -p WorkingDirectory="$srv" "${@:2}"; }

unit nuxos-file-server python3 -m http.server --bind 127.0.0.1 8419
[ -e "$srv/github.pem" ] || openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 -subj /CN=nuxos-tests \
  -addext subjectAltName=DNS:github.com,DNS:api.github.com -keyout "$srv/github.key" -out "$srv/github.pem" 2>/dev/null
unit nuxos-github python3 "$here/github.py" "$repo"

# harmonia, because nix-serve-ng took over 40 seconds for a path with many files (nixpkgs' source).
if ! systemctl --user is-active -q nuxos-store-cache; then
  nix build --inputs-from "$here/.." nixpkgs#harmonia -o "$srv/harmonia"
  echo 'bind = "127.0.0.1:8420"' >"$srv/harmonia.toml"
  unit nuxos-store-cache --setenv CONFIG_FILE="$srv/harmonia.toml" "$srv/harmonia/bin/harmonia-cache"
fi
