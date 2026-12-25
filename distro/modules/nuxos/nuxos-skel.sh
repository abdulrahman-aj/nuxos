#!/usr/bin/env bash
# nuxos-skel.sh SKELETON: copy each starter file that the user doesn't have, like Arch's
# /etc/skel but at every login, for homes that already exist. A dangling link counts as theirs.
cd "$1" || exit
# Beside the user's own config, these would undo it: Niri reads the binds after what is in
# config.kdl, and Dux reads config.d over settings.json. Looked up first, before the loop copies ours.
own=()
[[ -e ~/.config/niri/config.kdl ]] && own+=(-not -path '*/niri/dms/*')
[[ -e ~/.config/dms/settings.json ]] && own+=(-not -path '*/dms/config.d/*')
find -L . -type f "${own[@]}" -printf '%P\n' | while read -r f; do
    [[ -e ~/$f || -L ~/$f ]] || install -Dvm644 "$f" ~/"$f"
done
