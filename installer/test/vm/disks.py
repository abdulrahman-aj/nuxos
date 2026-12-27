"""Disk fixtures for the VM scenarios, and the check that an install left earlier data alone.

A fixture is a sparse raw image. No root needed: filesystems are built in files beside it
(not in /tmp, a tmpfs that other jobs can fill) and copied into place.
"""
import contextlib
import errno
import hashlib
import json
import math
import os
import shutil
import subprocess
import tempfile
import time

MIB, GIB = 1 << 20, 1 << 30
ESP = "C12A7328-F81F-11D2-BA4B-00A0C93EC93B"
XBOOTLDR = "BC13C2FF-59E6-4262-A352-B275FD6F7172"
MSR = "E3C9E316-0B5C-4DB8-817D-F92DF00215AE"
MSDATA = "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"
RECOVERY = "DE94BBA4-06D1-4D40-A16A-BFD50179D6AC"
LINUX = "0FC63DAF-8483-4772-8E79-3D69D8477DE4"

# Windows' boot files, and its boot manager as the firmware's fallback loader too: a content of
# one path is a copy of that file. The installer knows Windows's by its maker's name in UTF-16.
WINDOWS = {"EFI/Microsoft/Boot/bootmgfw.efi": "Microsoft Corporation".encode("utf-16-le") * 60000, "EFI/Microsoft/Boot/bootmgr.efi": 2500000,
           "EFI/Microsoft/Boot/BCD": 32768, "EFI/Microsoft/Boot/Fonts/segoe_slboot.ttf": 25000000,
           "EFI/Microsoft/Recovery/BCD": 32768, "EFI/Boot/bootx64.efi": "EFI/Microsoft/Boot/bootmgfw.efi"}

# Partitions as (MiB, type, name, filesystem, {path: size or content}). A type of None is a
# gap, and one of two digits makes the disk MBR.
esp = (100, ESP, "EFI system partition", "vfat", WINDOWS)
msr = (16, MSR, "Microsoft reserved partition", None, {})
c = (12 * 1024, MSDATA, "Basic data partition", "ntfs", {})
recovery = (600, RECOVERY, "Recovery", "ntfs", {})
oem = (300, RECOVERY, "OEM", "ntfs", {})
SIZE = 48 * GIB
# Of the kinds that have another: on each side of what the installer asks for.
SIZES = {"too-small": 30 * GIB - MIB, "just-enough": 30 * GIB}
KINDS = {
    "blank": None,
    # Its recovery partition comes before the ESP, and a shrunk C: leaves free space in the
    # middle of the disk...
    "windows": [recovery, esp, msr, c, (35 * 1024, None), oem],
    # ...or free space that runs to the disk's end, which isn't 4 KiB aligned. A Linux that uses
    # systemd-boot shares this ESP.
    "windows-end": [(100, ESP, "EFI system partition", "vfat", {**WINDOWS, "arch/vmlinuz-linux": 14000000,
                     "loader/entries/arch.conf": b"title Arch Linux\nlinux /arch/vmlinuz-linux\noptions root=LABEL=arch rw\n"}), msr, c],
    # A second disk, bootable by itself.
    "other": [esp, c],
    "data": [c],
    # Another system's XBOOTLDR. One disk may hold only one.
    "xbootldr": [esp, (1024, XBOOTLDR, "other-boot", "vfat", {})],
    # A NixOS with its kernels on the ESP, the NixOS default.
    "nixos": [(1024, ESP, "ESP", "vfat", {"EFI/nixos/kernel.efi": 14000000, "loader/entries/nixos-generation-1.conf": 300}),
              (8 * 1024, LINUX, "nixos", "ext4", {})],
    # A Linux that starts only from the loader the firmware falls back to, as with Limine.
    "fallback-only": [(100, ESP, "ESP", "vfat", {"EFI/BOOT/BOOTX64.EFI": 400000, "limine.conf": 300}), (8 * 1024, LINUX, "other", "ext4", {})],
    # An ext4 that a crash left unfinished, with an ESP's type by mistake.
    "not-an-esp": [(1024, ESP, "data", "dirty ext4", {"file": 1000})],
    # What an older installer, whose nuxos-boot had 1 GiB instead of 2, left in 31 GiB when it stopped
    # before it made filesystems...
    "unfinished": [esp, (1024, XBOOTLDR, "nuxos-boot", None, {}), (30 * 1024, LINUX, "nuxos-root", None, {}), oem],
    # ...and an old NuxOS whose boot partition now holds someone's data, with a Linux type. Its root is
    # large enough for Calamares to offer to shrink it...
    "repurposed": [esp, (1024, LINUX, "nuxos-boot", "ext4", {"file": 1000}), (36 * 1024, LINUX, "nuxos-root", "ext4", {}), oem],
    # ...or with the type it had.
    "reformatted": [esp, (1024, XBOOTLDR, "nuxos-boot", "ext4", {"file": 1000}), (32 * 1024, LINUX, "nuxos-root", "ext4", {}), oem],
    "too-small": [esp, c],
    "just-enough": None,
    "mbr": [(100, "ef", "", "vfat", WINDOWS), (12 * 1024, "07", "", "ntfs", {})],
}


def copy(*args):
    """Copy images to the last argument, which shutil would write out in full, holes and all."""
    subprocess.run(["cp", "--sparse=always", "--reflink=auto", *args], check=True)


@contextlib.contextmanager
def raw(img):
    """The path at which to read an image as a raw one. For an overlay, that is a view of it that
    QEMU mounts with FUSE, holes included, which also works while a guest runs on it."""
    if not img.endswith(".qcow2"):
        yield img
        return
    view = f"{img}.raw"
    open(view, "w").close()
    qsd = subprocess.Popen(["setpriv", "--pdeathsig", "TERM", "qemu-storage-daemon",
                            "--blockdev", f"driver=qcow2,node-name=d,read-only=on,force-share=on,file.driver=file,file.filename={img}",
                            "--export", f"type=fuse,id=e,node-name=d,allow-other=off,mountpoint={view}"])
    try:
        while not os.path.getsize(view):
            if qsd.poll() is not None:
                raise OSError(f"qemu-storage-daemon could not show {img}")
            time.sleep(0.05)
        yield view
    finally:
        qsd.terminate()
        qsd.wait()
        os.unlink(view)


def run(*cmd, **kw):
    return subprocess.run(cmd, check=True, capture_output=True, text=True, **kw).stdout


def next_data(f, pos):
    """Where an open image's data goes on, from pos. Infinity if only a hole is left."""
    try:
        return os.lseek(f.fileno(), pos, os.SEEK_DATA)
    except OSError as e:
        if e.errno != errno.ENXIO:  # a filesystem that can't tell, not the end of the data
            raise
        return math.inf


def table(img):
    """The partition table's entries, or [] if the image is blank."""
    r = subprocess.run(["sfdisk", "--json", img], capture_output=True, text=True)
    if r.returncode:
        with open(img, "rb") as f:
            if next_data(f, 0) < math.inf:
                raise OSError(f"{img} isn't blank, and its partition table can't be read: {r.stderr}")
        return []
    parts = json.loads(r.stdout)["partitiontable"].get("partitions", [])
    return [{k: v for k, v in p.items() if k != "node"} for p in parts]


def make(kind, img):
    parts, at = KINDS[kind], 1
    with open(img, "wb") as f:
        f.truncate(SIZES.get(kind, SIZE))
    if parts is None:
        return
    mbr = len(parts[0][1]) == 2
    lines = ["label: dos" if mbr else "label: gpt"]
    for p in parts:
        if p[1]:
            lines.append(f"start={at}MiB, size={p[0]}MiB, type={p[1]}" + ("" if mbr else f', name="{p[2]}"'))
        at += p[0]
    run("sfdisk", "-q", img, input="\n".join(lines))
    with tempfile.TemporaryDirectory(dir=os.path.dirname(img)) as tmp:
        for entry, (_, _, name, fs, files) in zip(table(img), [p for p in parts if p[1]]):
            if not fs:
                continue
            part = f"{tmp}/part"
            with open(part, "wb") as f:
                f.truncate(entry["size"] * 512)
            os.mkdir(f"{tmp}/tree")
            for path, content in files.items():
                if isinstance(content, str):
                    path_of, content = content, files[content]
                else:
                    path_of = path
                if isinstance(content, int):  # stand-in content, distinct per path
                    content = (path_of.encode() * (content // len(path_of) + 1))[:content]
                os.makedirs(os.path.dirname(f"{tmp}/tree/{path}"), exist_ok=True)
                with open(f"{tmp}/tree/{path}", "wb") as f:
                    f.write(content)
            if fs == "vfat":
                run("mkfs.vfat", "-F", "32", part)
                if files:
                    run("mcopy", "-s", "-i", part, *(f"{tmp}/tree/{d}" for d in os.listdir(f"{tmp}/tree")), "::/")
            elif fs.endswith("ext4"):
                run("mkfs.ext4", "-q", "-d", f"{tmp}/tree", part)
                if fs.startswith("dirty"):  # a write to an unused block that only the journal has
                    run("debugfs", "-w", "-f", "-", part, input="jo\njw -b 9000 /dev/zero\njc\n")
            else:
                run("mkntfs", "-q", "-F", "-Q", "-L", name, "-s", "512", "-H", "255", "-S", "63", "-p", str(entry["start"]), part)
            run("dd", f"if={part}", f"of={img}", "bs=1M", f"seek={entry['start'] * 512}",
                "oflag=seek_bytes", "conv=notrunc,sparse")
            os.unlink(part)
            shutil.rmtree(f"{tmp}/tree")


def same_bytes(a, b, start, length):
    """Whether two images hold the same bytes there. Skips ranges that are holes in both."""
    with open(a, "rb", buffering=0) as fa, open(b, "rb", buffering=0) as fb:
        pos, end = start, start + length
        while (pos := min(next_data(fa, pos), next_data(fb, pos))) < end:
            n = min(4 * MIB, end - pos)
            if os.pread(fa.fileno(), n, pos) != os.pread(fb.fileno(), n, pos):
                return False
            pos += n
    return True


def esp_files(img, entry):
    """{lower-case path: SHA-256} of an ESP's files (FAT ignores case)."""
    at = f"{img}@@{entry['start'] * 512}"
    with tempfile.TemporaryDirectory(dir=os.path.dirname(img)) as tmp:
        if run("mdir", "-b", "-i", at, "::/"):
            run("mcopy", "-s", "-n", "-m", "-i", at, "::/*", tmp)
        out = {}
        for d, _, names in os.walk(tmp):
            for n in names:
                with open(f"{d}/{n}", "rb") as f:
                    out[os.path.relpath(f"{d}/{n}", tmp).lower()] = hashlib.file_digest(f, "sha256").hexdigest()
        return out


def damage(before, after, replaced=()):
    """What an install did to data that was on the disk before it, other than in the partitions
    whose names are in replaced: [] if nothing.

    Every earlier partition entry must be unchanged, every earlier partition but an ESP must
    hold the same bytes, and so must every file on an earlier ESP. One change is allowed:
    bootctl install replaces the fallback loader EFI/Boot/bootx64.efi with systemd-boot.
    """
    found, now = [], table(after)
    for p in table(before):
        name = f"partition {p.get('name', '')} at {p['start']}"
        if p.get("name") in replaced:
            continue
        if p not in now:
            found.append(f"{name}: entry changed or gone")
        elif p["type"] != ESP:
            if not same_bytes(before, after, p["start"] * 512, p["size"] * 512):
                found.append(f"{name}: bytes changed")
        else:
            old, new = esp_files(before, p), esp_files(after, p)
            for path, digest in old.items():
                fallback = path == "efi/boot/bootx64.efi" and new.get(path) == new.get("efi/systemd/systemd-bootx64.efi", "")
                if new.get(path) != digest and not fallback:
                    found.append(f"{name}: {path} {'changed' if path in new else 'gone'}")
    return found


def identical(before, after):
    return same_bytes(before, after, 0, os.path.getsize(before)) and os.path.getsize(before) == os.path.getsize(after)
