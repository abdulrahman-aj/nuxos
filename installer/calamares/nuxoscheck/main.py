"""nuxoscheck: refuse installs NuxOS doesn't support.

Runs twice. Both instances share this module name, so the phase comes from the instance
config (nuxoscheck-pre.conf, nuxoscheck-post.conf).

pre:  first exec job, before any disk write. A failing job skips every later job, so the
      partition job never runs. Reads the choices the wizard stored, including the layout it
      plans for every disk ("nuxosPlan", from calamares/publish-plan.patch).
post: after the mount job. Inspects what actually got mounted under rootMountPoint, since
      the plan in global storage isn't the result and the mount job only warns on failure.

Never log or return the LUKS passphrase: global storage holds it, and so do the
`partitions` entries.
"""
import json
import os
import re
import subprocess
import tempfile

import libcalamares

ESP = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
XBOOTLDR = "bc13c2ff-59e6-4262-a352-b275fd6f7172"
FALLBACK = "efi/boot/bootx64.efi"
MASKS = ("fmask=0077", "dmask=0077")
# Room for what the boot loader install writes to the ESP. Measured in a VM: systemd-boot
# writes about 0.4 MB there (two 196 KiB EFI binaries, loader.conf, random-seed); kernels
# and initrds go to XBOOTLDR. 2 MiB leaves room for a larger boot loader binary.
ESP_FREE_MIN = 2 << 20
# NixOS's networking.hostName type (a DNS label; NixOS also allows underscores), in ASCII
# as Nix's [[:alnum:]] is. checks.nuxoscheck compares the verdicts with NixOS's own.
HOSTNAME = re.compile(r"[A-Za-z0-9]([A-Za-z0-9_-]{0,61}[A-Za-z0-9])?")

PCI, CERTIFICATES = "/sys/bus/pci/devices", "/etc/ssl/certs/ca-certificates.crt"
MEMINFO = "/proc/meminfo"
# MiB that must be free before an install, by nvidia_driver(): the most that one used beyond the running
# desktop, and about 280 more for differences. Measure again after changing patch-main.sh's --cores.
FREE_MEMORY = {"": 1750, "current": 1900, "legacy_580": 2100}
ANSWER_WITHIN = 20  # seconds for all servers together, which are asked at the same time


def pretty_name():
    return "Checking the NuxOS install"


def run():
    phase = libcalamares.job.configuration.get("phase")
    checks = {"pre": check_pre, "post": check_post}
    if phase not in checks:
        return ("NuxOS installer misconfigured", f"nuxoscheck has unknown phase {phase!r}.")
    path = libcalamares.job.configuration.get("path")
    if path:
        os.environ["PATH"] = path + ":" + os.environ.get("PATH", "")
    errors = checks[phase](libcalamares.globalstorage)
    for e in errors:
        libcalamares.utils.warning(f"nuxoscheck@{phase}: {e}")
    if errors:
        if phase == "pre":
            errors.append("Nothing has been written to any disk. Start the installer again to change your choices.")
        return ("NuxOS can't install with these choices", "\n".join(errors))
    libcalamares.utils.debug(f"nuxoscheck@{phase}: all checks passed")
    return None


def check_pre(gs):
    errors = []
    if gs.value("firmwareType") != "efi":
        errors.append("NuxOS needs UEFI firmware. Boot the installer in UEFI mode.")
    # Empty unless the encryption box was ticked and the passphrase confirmed.
    if not gs.value("luksPassphrase"):
        errors.append("NuxOS requires disk encryption. Tick Encrypt system and set a passphrase.")
    install = (gs.value("partitionChoices") or {}).get("install")
    # The Users page accepts values NixOS rejects, which would fail nixos-install after the
    # disk is partitioned. Login names NuxOS reserves are refused on the page (users.conf).
    hostname = gs.value("hostname")
    if hostname and not HOSTNAME.fullmatch(hostname):
        errors.append(f"NuxOS can't use the computer name {hostname!r}. Use up to 63 letters, digits and hyphens, starting and ending with a letter or digit.")
    fullname = gs.value("fullname") or ""
    if ":" in fullname or "\n" in fullname:
        errors.append("Your name can't contain a colon (:). Enter it without one.")
    # The one thing Calamares allows in a login name and NixOS doesn't.
    if (gs.value("username") or "").endswith("$"):
        errors.append("Your login name can't end in a dollar sign ($). Enter it without one.")
    driver = nvidia_driver()
    gs.insert("nuxosNvidiaDriver", driver)  # for nuxosconfig, so that it installs what is checked here
    return errors or check_plan(gs.value("nuxosPlan") or [], install, gs.value("requiredStorageGiB")) or check_memory(driver) or check_nvidia(driver)


def nvidia_driver():
    """The driver this machine's NVIDIA cards get: "current", "legacy_580", or "" for none. PCI
    device IDs follow the generations: Maxwell starts at 1340 and Turing at 1e00, as in the
    driver's supported-gpus.json. A card newer than the list gets the current driver."""
    def read(device, name):
        with open(f"{PCI}/{device}/{name}") as f:
            return f.read().strip()
    cards = [int(read(d, "device"), 16) for d in os.listdir(PCI) if read(d, "class").startswith("0x03") and read(d, "vendor") == "0x10de"]
    if not any(i >= 0x1340 for i in cards):
        return ""  # no card, or one that only nouveau supports
    # With two cards, 580 still supports the newer one too, unless that is an RTX 50.
    return "legacy_580" if any(0x1340 <= i < 0x1e00 for i in cards) else "current"


def check_memory(driver):
    """Refuse while too little memory is free. The kernel would kill nixos-install, with the disk
    already partitioned."""
    # Not the total: the ISO may have been copied to memory, and the user may have a browser open.
    with open(MEMINFO) as f:
        free = int(re.search(r"^MemAvailable:\s*(\d+) kB", f.read(), re.M)[1]) // 1024
    need = FREE_MEMORY[driver]
    libcalamares.utils.debug(f"nuxoscheck: {free} MiB of memory are free, and this install needs {need}")
    if free >= need:
        return []
    return [f"Installing NuxOS on this computer needs {need} MiB of free memory, and only {free} MiB are free. "
            "Close other programs. If you chose to copy the installer to RAM when it started, restart it without that. If neither helps, the computer needs more memory."]


def check_nvidia(driver):
    """Refuse a machine that needs NVIDIA's driver while that can't be downloaded. Everything
    else is on the ISO, so no other machine needs a network. Without this the install would
    fail in nixos-install, with the disk already partitioned."""
    if not driver:
        return []
    # From iso.nix: the addresses of each thing to download, of which one is enough.
    conf = libcalamares.job.configuration["nvidiaNeeds"]
    needs = [conf["cache"], conf[driver]]
    # curl's time limit includes looking up the name.
    asked = [[subprocess.Popen(["curl", "-sfo", "/dev/null", "--head", "--max-time", str(ANSWER_WITHIN), "--cacert", CERTIFICATES, url]) for url in urls] for urls in needs]
    silent = [urls[0].split("/")[2] for urls, curls in zip(needs, asked) if all([c.wait() for c in curls])]
    if not silent:
        return []
    return ["This computer's NVIDIA card needs a driver that isn't on the installer and has to be downloaded, but there was no answer from "
            f"{' or '.join(silent)}. Connect to the internet and try again."]


def check_plan(plan, install, need):
    """Refuse a layout that can't become a working NuxOS. plan has every partition of every
    disk as the install will leave it: its disk, device, parttype and mountPoint. need is the size
    in GiB that the Welcome page asks of any one disk."""
    root = [p for p in plan if p["mountPoint"] == "/"]
    esp = [p for p in plan if p["mountPoint"] == "/efi"]
    if len(root) != 1 or len(esp) != 1:
        return ["The installer lost track of its choices on the Partitions page."]
    root, esp = root[0], esp[0]
    errors = []

    # The installer doesn't start the RAIDs of the firmware (live.nix), so their disks look free. A
    # disk that was taken out of a RAID can keep its mark, and nothing here can tell the two apart.
    # So this gives no command to copy, and none of the advice below, which would change the disk.
    if blk(root["disk"], "FSTYPE").endswith("_raid_member"):
        return [f"{root['disk']} is marked as part of a RAID, and installing NuxOS on it would break that RAID. Choose another disk. "
                "If you no longer need the RAID, delete it in the firmware's setup. "
                "If the disk doesn't belong to a RAID any more, its mark can be removed with wipefs."]

    # Before the advice below, which can be to erase this disk. Replace never fails this: the space it
    # takes has to be larger than this by itself.
    size = int(blk(root["disk"], "SIZE"))
    if size < need * 2**30:
        # Rounded down, so that a disk just under the limit doesn't seem to reach it.
        return [f"{root['disk']} is too small: it has {size * 10 // 2**30 / 10} GiB, and NuxOS needs a disk of at least {need:g} GiB. Choose another disk."]

    # systemd-boot finds XBOOTLDR only on the disk of the ESP it was started from.
    if esp["disk"] != root["disk"]:
        own = [p["device"] for p in plan if p["disk"] == root["disk"] and p["parttype"].lower() == ESP]
        errors.append(f"NuxOS can start only from the disk it is on, {root['disk']}, but the chosen EFI system partition, {esp['device']}, is on another disk. "
                      + (f"Choose {own[0]} as the EFI system partition." if own else
                         f"{root['disk']} has none: choose Erase disk, or first create one there with GParted (FAT32, at least 100 MiB, flags boot and esp)."))
    elif install == "replace":  # Erase makes a new one, whose device may be an old one's now
        errors += check_esp(esp["device"])

    old = [p["device"] for p in plan if p["disk"] == root["disk"] and p["parttype"].lower() == XBOOTLDR and p["mountPoint"] != "/boot"]
    if old:
        errors.append(f"{root['disk']} already has a boot partition of the kind NuxOS needs, {old[0]}, and a disk may hold only one (type XBOOTLDR). "
                      "If it is from an earlier NuxOS install, finished or not, choose Replace a partition and select its nuxos-root: that replaces both. "
                      f"If nuxos-root is gone, delete {old[0]} with GParted. If it holds your own files now, remove its bls_boot flag there. If it belongs to another system, install NuxOS on another disk.")

    # Calamares offers to keep a replaced Linux's separate /home, which it doesn't encrypt.
    for p in plan:
        if p["mountPoint"] not in ("", "/", "/boot", "/efi"):
            errors.append(f"NuxOS can't use {p['device']} as {p['mountPoint']}, because it would not be encrypted. Untick Reuse ... as home partition.")
    return errors


def check_esp(dev):
    """Refuse an existing EFI system partition that NuxOS can't share. It is read here, before
    the partition job, and not written."""
    with tempfile.TemporaryDirectory() as at:
        try:
            # Only as FAT, which is what the firmware reads. Even a read-only mount of another
            # filesystem may write to it, as ext4 does to finish what a crash interrupted.
            sh("mount", "-t", "vfat", "-o", "ro", dev, at)
        except subprocess.CalledProcessError as e:
            return [f"The EFI system partition {dev} can't be read as FAT: {e.stderr.partition('\n')[0].rstrip('.')}. If it holds something else, remove its esp flag with GParted."]
        try:
            return esp_problems(dev, at)
        finally:
            sh("umount", at)


def esp_problems(dev, at):
    errors = []
    files = {os.path.relpath(f"{d}/{n}", at).lower(): f"{d}/{n}" for d, _, names in os.walk(at) for n in names}  # FAT ignores case
    # With /boot on XBOOTLDR, NixOS's boot loader script deletes these from the ESP at every
    # install and rebuild, as leftovers of its own. They may be another system's only ones.
    if any(f.startswith(("efi/nixos/", "loader/entries/nixos")) for f in files):
        errors.append(f"The EFI system partition {dev} holds the boot files of another NixOS. NuxOS would delete them, and that NixOS would no longer start. "
                      "To keep it, install NuxOS on another disk. If it is gone already, delete EFI/nixos and loader/entries/nixos* from that partition.")
    if holds_only_loader(files):
        errors.append(f"The EFI system partition {dev} holds a system's boot loader only as EFI/BOOT/BOOTX64.EFI. NuxOS would replace it, and that system might no longer start. "
                      "To keep it, install NuxOS on another disk, or first give its boot loader a directory and a boot entry of its own (with GRUB: grub-install without --removable). "
                      "If it is gone already, delete that file.")
    st = os.statvfs(at)
    if st.f_bavail * st.f_frsize < ESP_FREE_MIN:
        errors.append(f"The EFI system partition {dev} has under {ESP_FREE_MIN >> 20} MiB free for the boot loader.")
    return errors


def holds_only_loader(files):
    """Whether NuxOS would delete a system's only boot loader. `bootctl install` replaces the one
    that the firmware falls back to, whatever it is. files has the ESP's paths in lower case, and
    where to read each."""
    def read(path):
        with open(files[path], "rb") as f:
            return f.read()
    if FALLBACK not in files:
        return False
    loader = read(FALLBACK)
    if b"#### LoaderInfo: systemd-boot" in loader:  # how bootctl recognizes its own
        return False
    # Windows starts from its own copy, which can be another version. Its loader has this name in
    # UTF-16, in the version information. In shim, which Microsoft signs, it is only ASCII.
    if "efi/microsoft/boot/bootmgfw.efi" in files and "Microsoft Corporation".encode("utf-16-le") in loader:
        return False
    # Other systems start from a loader in their own directory, and put a copy of it there. A copy
    # anywhere else is only a backup, which the firmware has no entry for.
    return not any(re.fullmatch(r"efi/(?!boot/)[^/]+/[^/]+\.efi", p) and os.path.getsize(files[p]) == len(loader) and read(p) == loader for p in files)


def sh(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout.strip()


def mount_of(path):
    """(source device, fstype, options) of the mount exactly at path, or None."""
    try:
        out = json.loads(sh("findmnt", "-J", "-o", "SOURCE,FSTYPE,OPTIONS", "--mountpoint", path))
    except subprocess.CalledProcessError:
        return None
    fs = out["filesystems"][0]
    return fs["source"], fs["fstype"], fs["options"].split(",")


def blk(dev, column):
    return sh("lsblk", "-bdno", column, dev)


def check_post(gs):
    errors = []
    root = gs.value("rootMountPoint")
    if not root:
        return ["rootMountPoint is not set; the mount job did not run."]
    sh("udevadm", "settle")

    # Not fsName: it is KPMcore's display name, which is localized (and since kpmcore 26.12,
    # "LUKS 2"). Root LUKS reaches the config through nixos-generate-config, not fsName.
    planned = [p.get("device") for p in gs.value("partitions") or [] if p.get("mountPoint") == "/"]
    m = mount_of(root)
    if m is None:
        errors.append(f"Nothing is mounted at the target root {root}.")
    elif blk(m[0], "TYPE") != "crypt":
        errors.append(f"The root filesystem on {m[0]} is not encrypted.")
    else:
        # The source may read /dev/dm-N, so take the mapping name from the device.
        status = sh("cryptsetup", "status", blk(m[0], "NAME"))
        fields = dict(l.strip().split(":", 1) for l in status.splitlines()[1:] if ":" in l)
        kind = fields.get("type", "").strip()
        backing = fields.get("device", "").strip()
        if kind != "LUKS2":
            errors.append(f"Root is on {kind or 'an unknown mapping'}, not LUKS2.")
        if len(planned) != 1 or not planned[0] or os.path.realpath(backing) != os.path.realpath(planned[0]):
            errors.append(f"Root's encrypted device {backing} is not the partition this install created ({planned}).")

    for mp, want, name in (("/efi", ESP, "EFI system partition"), ("/boot", XBOOTLDR, "XBOOTLDR boot partition")):
        m = mount_of(root + mp)
        if m is None:
            errors.append(f"The {name} is not mounted at {mp}.")
            continue
        dev, fstype, opts = m
        if fstype != "vfat":
            errors.append(f"The {name} ({dev}) is {fstype}, not FAT.")
        if not all(o in opts for o in MASKS):
            errors.append(f"The {name} ({dev}) is mounted without {','.join(MASKS)}.")
        if blk(dev, "PARTTYPE").lower() != want:
            errors.append(f"{dev} at {mp} has partition type {blk(dev, 'PARTTYPE')}, not the {name} type {want}.")

    return errors
