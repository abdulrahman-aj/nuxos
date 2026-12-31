#!/usr/bin/env bash
# nuxos-skel.sh SKELETON: offer starter files and links once at login, so updates reach existing
# homes too. List only what was copied or linked: a deleted entry stays deleted, and a skipped one
# is offered again once the way is clear. All logins of a user share one systemd, which runs this once.
cd "$1" || exit
list=$STATE_DIRECTORY/starter-files home=$(realpath ~)
# Beside a config that isn't based on ours, these would undo it: Niri reads the binds after what is
# in config.kdl, and Dux reads config.d over settings.json. Dux itself writes a settings.json too, so
# it's the user's own only if NuxOS never copied a file for Dux.
own=()
[[ -e ~/.config/niri/config.kdl ]] && ! grep -q '^include "/etc/nuxos/' ~/.config/niri/config.kdl &&
    own+=(-not -path '*/niri/dms/*')
[[ -e ~/.config/dms/settings.json ]] && ! grep -qs '^\.config/dms/' "$list" &&
    own+=(-not -path '*/dms/config.d/*')
find -L . -type f "${own[@]}" -printf '%P\n' | while read -r f; do
    grep -qsxF "$f" "$list" && continue
    # Neither the file nor a folder above it may be a link: it can lead into the user's dotfiles.
    [[ $(realpath -m "$home/$f") == "$home/$f" ]] || continue
    # Dux makes an empty one of each of its Niri files that it lacks. Any other empty file may be one
    # that a program of the user's is about to fill.
    [[ $f != */niri/dms/* ]] || find "$home/$f" -maxdepth 0 -type f -empty -delete 2>/dev/null
    # In place only once it's complete and on the disk, or half a file would pass for the user's own.
    # `none-fail` never replaces a file, not even one that the user's program wrote a moment ago.
    new=$home/$f.nuxos-new
    [[ -e $home/$f ]] || { install -Dvm644 "$f" "$new" && sync "$new" &&
        mv -T --update=none-fail "$new" "$home/$f"; } || rm -f "$new"
    # Also what an earlier login copied but couldn't add to the list.
    if cmp -s "$f" "$home/$f"; then echo "$f" >>"$list"; fi
done

# Link the guide so it follows the installed command. Claude looks in its own folder.
skill=${PWD%/*}/skills/nuxos
[[ -d $skill ]] || exit 0
for root in .agents .claude; do
    f=$root/skills/nuxos
    grep -qsxF "$f" "$list" && continue
    for parent in "$home/$root" "$home/$root/skills"; do
        [[ -L $parent || -e $parent/.git || ( -e $parent && ! -d $parent ) ]] && continue 2
    done
    [[ -e $home/$f || -L $home/$f ]] || { mkdir -p "$home/$root/skills" && ln -sT "$skill" "$home/$f"; }
    if [[ $home/$f -ef $skill ]]; then echo "$f" >>"$list"; fi
done
