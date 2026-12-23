# Start NuxOS's desktop on any screen that a driver or the firmware gives us.
#
# Niri draws only on a card that Mesa has a driver for: it refuses Mesa's software renderer. No
# NVIDIA card has one here, because the ISO blocks nouveau, and neither do most virtual machines.
# One such card is enough for a black screen, even beside a card that works: the firmware's
# picture is on the screen people look at, and Niri either draws nothing or draws elsewhere and
# reports no error. So unless every card works, Niri runs as the only window of cage, which draws
# without a driver. Once Niri can too (niri-wm/niri#3959), all of this is just niri-session.
for card in /dev/dri/card*; do
    draws-in-hardware "$card" && continue
    echo "live session: $card has no driver to draw with, so Niri runs in cage"
    # As a session, Niri ignores the compositor it is started in, except on WSL.
    WSL_DISTRO_NAME=none exec cage -d -- niri-session
done
exec niri-session
