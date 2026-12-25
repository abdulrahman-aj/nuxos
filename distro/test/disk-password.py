# Encrypt a disk, start from it, and unlock it as a user would: look at the screen and type.
import os
import time
from PIL import Image

PASSWORD = "crazy-yak"
KEYS = {"z": "y", "y": "z", "-": "slash"}  # what a German keyboard has on the US key


def box():
    """Whether the middle of the screen shows the field, a wide even bar, and the top left no text."""
    machine.screenshot("prompt")
    screen = Image.open(os.path.join(machine.out_dir, "prompt.png")).convert("L")
    w, h = screen.size
    if max(screen.crop((0, 0, w // 3, h // 8)).getdata()) > 60:
        return False
    middle = screen.crop((w * 2 // 5, h // 4, w * 3 // 5, h * 3 // 4))
    rows = [middle.crop((0, y, middle.width, y + 1)).getextrema() for y in range(middle.height)]
    return sum(30 < low and high - low < 20 for low, high in rows) >= 8


machine.wait_for_unit("multi-user.target")
machine.succeed(
    f"echo -n {PASSWORD} | cryptsetup luksFormat -q --iter-time=1 /dev/vdb -",
    f"echo -n {PASSWORD} | cryptsetup open /dev/vdb cryptroot -",
    "mkfs.ext4 /dev/mapper/cryptroot",
    f"{ENCRYPTED}/bin/switch-to-configuration boot >&2; sync")
machine.crash()
machine.start()

with subtest("The box shows as soon as the system asks for the password"):
    # The question, and the keyboard, which may start later: what's typed before is lost.
    machine.wait_for_console_text(r"(?s)^(?=.*Forward Password Requests to Plymouth\.)(?=.*input: AT .*keyboard)")
    asked = time.monotonic()
    while not box():
        assert time.monotonic() - asked < 5, "no password box after 5 seconds"

with subtest("The password typed on the user's keyboard layout unlocks the disk"):
    for key in PASSWORD:
        machine.send_key(KEYS.get(key, key))
    machine.send_key("ret")
    machine.wait_for_console_text("Failed to activate|Finished Cryptography Setup")
    assert "Failed to activate" not in machine.get_console_log(), "the password was refused"
    machine.wait_for_unit("multi-user.target")
    machine.succeed("findmnt -no SOURCE / | grep -x /dev/mapper/cryptroot")
