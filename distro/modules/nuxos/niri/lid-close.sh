#!/usr/bin/env bash
# For 30 seconds after a start or a resume, logind ignores the lid, so that a monitor that was plugged
# in meanwhile can be found. A lid that is still closed then suspends. Until that, this locks the
# session and turns the screen off, which Niri itself only does beside an external monitor.
logind() {
    busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager "$@"
}
# logind can hear of the lid after Niri does, and a resume can report a close and an open at once.
sleep 0.3
[[ $(logind LidClosed Docked PreparingForSleep) == $'b true\nb false\nb false' ]] || exit 0
if [[ $(dms ipc call settings get lockBeforeSuspend) == true ]]; then
    dms ipc call lock lock
    # Wait until the lock screen covers the desktop, or whoever opens the lid soon would see it.
    for _ in {1..20}; do
        [[ $(dms ipc call lock status) =~ \"sessionLockSecure\":\ *true ]] && break
        sleep 0.05
    done
fi
niri msg action power-off-monitors
# The lid may have been opened, or a monitor found, since the first look.
[[ $(logind LidClosed Docked) == $'b true\nb false' ]] || niri msg action power-on-monitors
