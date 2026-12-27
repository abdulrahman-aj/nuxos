"""Checks that disks.damage() accepts what an install does beside Windows, and reports each
kind of loss it is there to catch."""
import errno
import os
import shutil
import subprocess
import sys
import tempfile
from unittest import mock

import disks

BOOTLOADER = b"systemd-boot"


def main():
    tmp = tempfile.mkdtemp()
    before, after = f"{tmp}/before", f"{tmp}/after"
    disks.make("windows", before)
    recovery, esp, _, c, _ = disks.table(before)
    failed = 0

    def esp_write(path, data):
        with open(f"{tmp}/file", "wb") as f:
            f.write(data)
        at = f"{after}@@{esp['start'] * 512}"
        subprocess.run(["mmd", "-D", "s", "-i", at, "::/" + os.path.dirname(path)], capture_output=True)
        subprocess.run(["mcopy", "-o", "-i", at, f"{tmp}/file", f"::/{path}"], check=True)

    def poke(at):
        with open(after, "r+b") as f:
            f.seek(at)
            f.write(b"x")

    def install():
        """What a good install changes: two partitions, and systemd-boot on the ESP."""
        subprocess.run(["sfdisk", "-q", "--append", after], check=True, text=True,
                       input=f"size=2GiB, type={disks.XBOOTLDR}\ntype={disks.LINUX}\n")
        esp_write("EFI/systemd/systemd-bootx64.efi", BOOTLOADER)
        esp_write("EFI/Boot/bootx64.efi", BOOTLOADER)

    cases = [
        ("a good install", lambda: None, None),
        ("a byte in the middle of C:", lambda: poke((c["start"] + c["size"] // 2) * 512), "bytes changed"),
        ("the last byte of Recovery", lambda: poke((recovery["start"] + recovery["size"]) * 512 - 1), "bytes changed"),
        ("a deleted partition", lambda: subprocess.run(["sfdisk", "-q", "--delete", after, "4"], check=True), "entry changed or gone"),
        ("a renamed partition", lambda: subprocess.run(["sfdisk", "-q", "--part-label", after, "4", "x"], check=True), "entry changed or gone"),
        ("a changed Windows loader", lambda: esp_write("EFI/Microsoft/Boot/bootmgfw.efi", b"x"), "bootmgfw.efi changed"),
        ("a deleted Windows file", lambda: subprocess.run(["mdel", "-i", f"{after}@@{esp['start'] * 512}", "::/EFI/Microsoft/Boot/BCD"], check=True), "bcd gone"),
        ("a fallback loader that isn't systemd-boot", lambda: esp_write("EFI/Boot/bootx64.efi", b"x"), "bootx64.efi changed"),
    ]
    for name, change, want in cases:
        disks.copy(before, after)
        install()
        change()
        found = disks.damage(before, after)
        ok = not found if want is None else len(found) == 1 and want in found[0]
        print(f"{'ok  ' if ok else 'FAIL'} {name}: {found}")
        failed += not ok
    disks.copy(before, after)
    for name, change, want in [("a copy", lambda: None, True), ("one byte in free space", lambda: poke(20 * disks.GIB), False)]:
        change()
        ok = disks.identical(before, after) == want
        print(f"{'ok  ' if ok else 'FAIL'} identical, {name}")
        failed += not ok

    def raises(what, *args):
        try:
            what(*args)
            return False
        except OSError:
            return True

    def refuse(fd, pos, whence):
        raise OSError(errno.EINVAL, "Invalid argument")

    disks.make("blank", f"{tmp}/blank")
    with open(after, "r+b") as f:  # its copy at the end of the disk stays
        f.write(bytes(disks.MIB))
    with mock.patch("os.lseek", refuse):
        refused = raises(disks.same_bytes, before, after, 0, disks.SIZE)
    for name, ok in [("a refused seek isn't the end of the data", refused),
                     ("a partition table that can't be read is an error", raises(disks.table, after)),
                     ("a blank disk has no partitions", disks.table(f"{tmp}/blank") == [])]:
        print(f"{'ok  ' if ok else 'FAIL'} {name}")
        failed += not ok
    shutil.rmtree(tmp)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
