"""Print the widgets Calamares shows, read from the accessibility tree, as JSON: role, name
(or typed text), screen position (centre and size) and states. Runs as root in the live session with the Python,
pygobject and typelib the ISO already has."""
import json

import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi  # noqa: E402

found = []
# Calamares is an X program, and Xwayland tells it that its window is at 0,0. Niri centres each
# window, maximized or not, in the space that the bar leaves of the 1920x1080 screen.
CENTRE = 960, 561
move = 0, 0


def walk(node, window=False):
    global move
    states = {s.value_nick for s in node.get_state_set().get_states()}
    if "showing" not in states and node.get_role() != Atspi.Role.APPLICATION:
        return
    if part := node.get_component_iface():
        e = part.get_extents(Atspi.CoordType.SCREEN)
        if window and node.get_name():  # a list that pops up is one without a title, and is where its parent says
            move = CENTRE[0] - e.x - e.width // 2, CENTRE[1] - e.y - e.height // 2
        text = node.get_text_iface()
        found.append({"role": node.get_role_name(), "name": node.get_name() or (text and Atspi.Text.get_text(text, 0, -1)) or "", "x": move[0] + e.x + e.width // 2, "y": move[1] + e.y + e.height // 2,
                      "w": e.width, "h": e.height, "states": sorted(states)})
    for i in range(min(node.get_child_count(), 200)):  # keyboard lists hold hundreds
        if child := node.get_child_at_index(i):
            walk(child)


desktop = Atspi.get_desktop(0)
for i in range(desktop.get_child_count()):
    app = desktop.get_child_at_index(i)
    if app and "calamares" in (app.get_name() or "").lower():
        for j in range(app.get_child_count()):
            walk(app.get_child_at_index(j), window=True)
print(json.dumps(found))
