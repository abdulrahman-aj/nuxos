#!/usr/bin/env bash
# qt-env.sh: the Qt theme other Qt apps get from NuxOS: user services (the user manager's
# environment) and apps Niri spawns (launcher, binds). Not the Dux shell: Dux's own launcher
# sets gtk3 for its Quickshell when the variable is unset. Run as the desktop user.
echo "manager: $(systemctl --user show-environment | sed -n 's/^QT_QPA_PLATFORMTHEME=//p')"
out=/tmp/nuxos/qt-spawned
mkdir -p /tmp/nuxos && rm -f "$out"
niri msg action spawn -- sh -c "printf '%s\n' \"\${QT_QPA_PLATFORMTHEME-unset}\" >$out.tmp && mv $out.tmp $out"
for _ in $(seq 20); do [[ -s $out ]] && break; sleep 0.5; done
echo "spawned: $(cat "$out" 2>/dev/null)"
