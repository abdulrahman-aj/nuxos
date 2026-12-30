# Encrypt a disk, start from it, and unlock it as a user would: look at the screen and type.
import os
import time
from PIL import Image

PASSWORD = "crazy-yak"
KEYS = {"z": "y", "y": "z", "-": "slash"}  # what a German keyboard has on the US key
ENTRIES = "/boot/loader/entries/*.conf"


def box(name):
    """Size of the screen if the middle shows the field, a wide even bar, and the top left no text."""
    machine.screenshot(name)
    screen = Image.open(os.path.join(machine.out_dir, f"{name}.png")).convert("L")
    w, h = screen.size
    if max(screen.crop((0, 0, w // 3, h // 8)).getdata()) > 60:
        return None
    # At each scale the field stays the same width even on a wider screen.
    middle = screen.crop((w // 2 - 100, h // 4, w // 2 + 100, h * 3 // 4))
    rows = [middle.crop((0, y, middle.width, y + 1)).getextrema() for y in range(middle.height)]
    if sum(30 < low and high - low < 20 for low, high in rows) >= 8:
        return screen.size


def until(test, timeout):
    end = time.monotonic() + timeout
    while not (answer := test()) and time.monotonic() < end:
        time.sleep(0.2)
    return answer


def wait_for_question(agent):
    """The question, and the keyboard, which may start later: what's typed before is lost."""
    machine.wait_for_console_text(rf"(?s)^(?=.*Started {agent}\.)(?=.*input: AT .*keyboard)")


def said(text):
    return machine.get_console_log().count(text)


def answer(password):
    """Type on the user's keyboard layout. Returns whether the password was accepted."""
    refused, accepted = said("Failed to activate"), said("Finished Cryptography Setup")
    for key in password:
        machine.send_key(KEYS.get(key, key))
    machine.send_key("ret")
    assert until(lambda: said("Failed to activate") > refused or said("Finished Cryptography Setup") > accepted, 60), \
        "no reaction to a password"
    return said("Finished Cryptography Setup") > accepted


def check_started():
    machine.wait_for_unit("multi-user.target")
    machine.succeed("findmnt -no SOURCE / | grep -x /dev/mapper/cryptroot")


machine.wait_for_unit("multi-user.target")
machine.succeed(
    f"echo -n {PASSWORD} | cryptsetup luksFormat -q --iter-time=1 /dev/vdb -",
    f"echo -n {PASSWORD} | cryptsetup open /dev/vdb cryptroot -",
    "mkfs.ext4 /dev/mapper/cryptroot",
    f"{ENCRYPTED}/bin/switch-to-configuration boot >&2",
    f"sed -i 's/^options .*/& plymouth.enable=0/' {ENTRIES}; sync")
machine.crash()
machine.start()

with subtest("Without Plymouth, three wrong passwords open the emergency screen, and Enter asks again"):
    wait_for_question("Dispatch Password Requests to Console")
    assert not any([answer("wrong") for _ in range(3)])
    machine.wait_for_console_text("Started Emergency Shell")  # said even if its screen then fails

    def asked_again():
        return said("Started Dispatch Password Requests to Console.") > 1

    for _ in range(6):  # the screen comes a little later, and drops what was typed before
        machine.send_key("ret")
        if until(asked_again, 5):
            break
    assert asked_again(), "no emergency screen that answers to Enter"
    # The first keys may come before the prompt. systemd tried the last password again, so two are left.
    assert any(answer(PASSWORD) for _ in range(2)), "the password was refused"
    check_started()

# Override the default on the last start to exercise the prompt at the original resolution too.
for name, mode in [("default", ""), ("small", " video=efifb:1024x768")]:
    machine.succeed(f"sed -i 's/ plymouth.enable=0//; s/^options .*/&{mode}/' {ENTRIES}; sync")
    machine.crash()
    machine.start()
    with subtest(f"The box shows as soon as the system asks ({name})"):
        wait_for_question("Forward Password Requests to Plymouth")
        size = until(lambda: box(name), 5)
        assert size, "no password box after 5 seconds"
        if mode:
            assert size == (1024, 768), size
        else:
            assert size[0] > 1024 and size[1] > 768, f"still at {size}"

    with subtest("The password typed on the user's keyboard layout unlocks the disk"):
        assert answer(PASSWORD), "the password was refused"
        check_started()
