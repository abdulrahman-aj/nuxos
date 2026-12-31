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
fi
# The lid may have been opened again meanwhile.
[[ $(logind LidClosed) == "b true" ]] && niri msg action power-off-monitors
