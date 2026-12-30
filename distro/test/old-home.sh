#!/usr/bin/env bash
# old-home.sh: does Niri still start, with its shortcuts, in a home from the branch release after an update
# to this checkout? Updates never change the starter files in a home. This doesn't see homes from
# older releases. Not a flake check, because those can't fetch another NuxOS.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone -q --depth 1 --branch release "$(git -C "$here" remote get-url origin)" "$tmp/release"
build() { nix build --no-link --print-out-paths --impure -f "$here/old-home.nix" --argstr flake "path:$1" "${@:2}"; }
old=$(build "$tmp/release/distro" etc)/nuxos
new=$(build "$(realpath "$here/..")" etc)/nuxos
niri=$(build "$(realpath "$here/..")" niri)

export HOME=$tmp/home STATE_DIRECTORY=$tmp/state
mkdir "$HOME" "$STATE_DIRECTORY"
cp -rL --no-preserve=mode "$old/skel/." "$HOME"
bash "$here/../modules/nuxos/nuxos-skel.sh" "$new/skel" # the first login after the update
config=$HOME/.config/niri/config.kdl
# This computer's /etc has no NuxOS, so the files, which may include each other, name a copy instead.
cp -rL --no-preserve=mode "$new" "$tmp/etc"
find "$HOME" "$tmp/etc" -name '*.kdl' -exec sed -i "s|/etc/nuxos/|$tmp/etc/|" {} +
"$niri/bin/niri" validate -c "$config"

# Not `dms keybinds show niri`, which also shows the shortcuts in a file that config.kdl doesn't include.
opens_terminal() { # FILE: it has Mod+T, or a file that it includes does
    local file
    grep -q '^ *Mod+T ' "$1" && return
    while read -r file; do
        [[ $file == /* ]] || file=$(dirname "$1")/$file
        if [[ -e $file ]] && opens_terminal "$file"; then return; fi
    done < <(sed -n 's/^ *include .*"\(.*\)"$/\1/p' "$1")
    return 1
}
opens_terminal "$config" || { echo "Mod+T is gone." >&2; exit 1; }
