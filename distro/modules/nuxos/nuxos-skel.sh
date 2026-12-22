#!/usr/bin/env bash
# nuxos-skel: copy NuxOS's starter files from the skeleton into $HOME at each login, like
# Arch's /etc/skel but for homes that already exist. A file is placed only where nothing
# of the user's is in the way: never over an existing file or link (dangling included),
# never through a symlinked directory (Stow folds whole directories into links), and
# ~/.bash_profile only when Bash has no login file yet. Anything skipped is logged; the
# unit never fails, because a skipped starter file is not an error.
skel=${NUXOS_SKEL:-/etc/nuxos/skel}
home=${HOME:?}

exists() { [[ -e $1 || -L $1 ]]; }

# Echo why REL can't be placed, or nothing if it can.
blocker() {
    local rel=$1 path=$home part
    local -a parts
    IFS=/ read -ra parts <<<"$rel"
    for part in "${parts[@]:0:${#parts[@]}-1}"; do
        path+=/$part
        if [[ -L $path ]]; then echo "$path is a symlink"; return; fi
        if [[ -e $path && ! -d $path ]]; then echo "$path is not a directory"; return; fi
    done
    exists "$home/$rel" && { echo "it exists"; return; }
    if [[ $rel == .bash_profile ]]; then
        # Bash reads only the first of these; a new .bash_profile would shadow the others.
        for f in .bash_login .profile; do
            exists "$home/$f" && { echo "$f already sets up login shells"; return; }
        done
    fi
}

while IFS= read -r -d '' rel; do
    why=$(blocker "$rel")
    if [[ -n $why ]]; then
        echo "skip ~/$rel: $why"
        continue
    fi
    # The checks above and this write are separate steps, so something else may create the
    # file in between (first-login setup, a dotfile sync). none-fail creates the destination
    # exclusively and fails instead of replacing it; that lost race is a skip too.
    if mkdir -p "$(dirname "$home/$rel")" &&
        cp -LT --update=none-fail --no-preserve=mode,ownership "$skel/$rel" "$home/$rel" 2>/dev/null; then
        echo "copied ~/$rel"
    elif exists "$home/$rel"; then
        echo "skip ~/$rel: created by something else meanwhile"
    else
        echo "skip ~/$rel: copy failed"
    fi
done < <(cd "$skel" && find -L . -type f -printf '%P\0')
exit 0
