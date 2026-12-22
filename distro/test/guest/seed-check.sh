#!/usr/bin/env bash
# seed-check.sh first|rebuild: check the seeded Niri entrypoint as the desktop user.
#   first:   owned by the user, mode 0644, writable; append a user edit Niri still accepts.
#   rebuild: rerun the skel copy (as the next login would) with the changed shipped
#            seed and show the user's edit is kept and the new seed is not copied over it.
set -u
f=~/.config/niri/config.kdl
case $1 in
first)
    echo "owner-mode=$(stat -c '%U:%G %a' "$f")"
    test -O "$f" && test -w "$f" && echo writable=yes || echo writable=no
    echo '// nuxos-user-edit' >>"$f" && niri validate -c "$f" >/dev/null 2>&1 && echo edit-valid=yes
    ;;
rebuild)
    echo "shipped-seed-is-new=$(grep -c nuxos-rebuilt-seed /etc/nuxos/skel/.config/niri/config.kdl)"
    systemctl --user restart nuxos-skel.service
    echo "skel-exit=$?"
    echo "user-edit-kept=$(grep -c nuxos-user-edit "$f")"
    echo "home-got-new-seed=$(grep -c nuxos-rebuilt-seed "$f")"
    ;;
esac
