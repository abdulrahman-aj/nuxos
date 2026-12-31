#!/usr/bin/env bash
# For 30 seconds after a start or a resume, logind ignores the lid, so that a monitor that was plugged
# in meanwhile can be found. A lid that is still closed then suspends. Until that, this locks the
# session and turns the screen off, which Niri itself only does beside an external monitor.
ignored() { # The lid is closed, there's no external monitor, and logind isn't suspending.
    [[ $(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager \
        LidClosed Docked PreparingForSleep) == $'b true\nb false\nb false' ]]
}
# logind can hear of the lid after Niri does, and a resume can report a close and an open at once.
sleep 0.3
ignored || exit 0
if [[ $(dms ipc call settings get lockBeforeSuspend) == true ]]; then
    dms ipc call lock lock
    # Or whoever opens the lid soon could see the desktop before the lock screen.
    for _ in {1..20}; do
        [[ $(dms ipc call lock isLocked) == true ]] && break
        sleep 0.05
    done
fi
ignored || exit 0
niri msg action power-off-monitors
# Niri may have run the lid-open action a moment before this one.
ignored || niri msg action power-on-monitors
