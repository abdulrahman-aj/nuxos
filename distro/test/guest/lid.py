"""A laptop's lid: reads 1 (closed) or 0 (open) per line."""
import sys

from evdev import UInput, ecodes as e

lid = UInput({e.EV_SW: [e.SW_LID]}, name="Lid Switch")
for line in sys.stdin:
    lid.write(e.EV_SW, e.SW_LID, int(line))
    lid.syn()
