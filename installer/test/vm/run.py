"""Install NuxOS in VMs and judge the result.

  nix run .#vm-test -- [--iso ISO] [--release | --from-installed] [-j N] SCENARIO...   (none: list them)

Each scenario makes its disks, drives the wizard, and checks what the install did. It prints
one PASS or FAIL line, and any failure makes the exit status nonzero. Run it from the
installer/ directory: images go to ../vm, evidence to ../out, and ../srv is the directory
that test/serve-nuxos.sh serves.

By default a scenario starts from a saved state of ISO's live session and runs this
checkout's Calamares and jobs in it, so a change needs no new ISO. With --release it boots
ISO from scratch and runs the installer that is on it, and ISO must come from this commit.

Every finished install is kept in ../vm/installed-SCENARIO until the scenario's next one. To
work on a check that runs after the install, --from-installed boots that copy instead of
installing again. It refuses one that this run would have installed differently.
"""
import argparse
import collections
import concurrent.futures
import contextlib
import datetime
import fcntl
import glob
import hashlib
import inspect
import json
import os
import re
import shutil
import subprocess
import sys
import time
import traceback

import disks
import vm as machine
from vm import VM, Failed, until

HERE = os.path.dirname(os.path.abspath(__file__))
FULL_NAME, LOGIN, HOSTNAME = "Test User", "testu", "nuxos-test"
PASSWORD, PASSPHRASE = "Quiet-Harbor-47", "Nux-Luks-Pass-58"  # only ever used in these VMs
SESSION_LOG = "/root/.cache/calamares/session.log"
STORE_CACHE, UPSTREAM = "http://10.0.2.2:8420", "https://cache.nixos.org"  # the first is test/serve-nuxos.sh's
SCENARIOS = {}
RTX_3060 = "0x2503"
SMALL = os.environ["SMALL"] == "true"  # the NuxOS to install is serve-nuxos.sh's small one


def scenario(f, installs=True):
    f.installs = installs
    # Needs all of NuxOS: a newer one to update to, Niri, or the system on the ISO.
    f.full = f.__name__ in ("erase", "arabic", "offline", "offline_german", "nvidia", "nvidia_offline", "nvidia_restricted")
    SCENARIOS[f.__name__.replace("_", "-")] = f
    return f


def short(f):
    """A scenario that ends before nixos-install."""
    return scenario(f, installs=False)


@scenario
def erase(t):
    """Erase a blank disk, downloading only from cache.nixos.org as users do. Then update to a
    NuxOS that changes the system, start the version before from the boot menu, and stay on it."""
    t.make("blank")
    t.install(erase=True, upstream=True)
    t.boot()
    first, lock = t.system(), t.lock()
    t.session(update=True)  # its last steps update the lock and switch
    t.boot("updated")
    t.check("the updated system starts by default", t.system() != first and t.newer(), t.system())
    t.boot("rolled-back", entry=1)
    t.check("the boot menu starts the previous generation", t.system() == first and not t.newer(), t.system())
    rc, out = t.vm.shell("nuxos rollback")
    t.boot("after-rollback")
    t.check("after nuxos rollback it starts by default, with its flake.lock", rc == 0 and t.system() == first and t.lock() == lock, out)


@scenario
def two_disks(t):
    """Install into free space in the middle of the second disk, whose ESP isn't its first
    partition. The first disk has an ESP too. Change one's mind on the Partitions page before."""
    t.make("other", "windows")
    t.install(undecided=True)
    t.boot()
    t.session()


@scenario
def end_of_disk_dvorak(t):
    """Install into free space that runs to the disk's end, all typed on a Dvorak keyboard,
    after changing one's mind about an Arabic one."""
    t.make("windows-end")
    t.install(keyboards=[["Arabic"], ["English (US)", "English (Dvorak)"]], layout="dvorak")
    t.boot(layout="dvorak")
    t.session()


@scenario
def retry(t):
    """Lose the network while NuxOS is copied, then start the installer again and replace the
    unfinished install."""
    t.make("windows")
    t.install(lose_network=True)
    t.install(replace="nuxos-root")
    t.boot()
    with disks.raw(t.disks[0]) as img:
        names = [p["name"] for p in disks.table(img)]
    t.check("the retry left one NuxOS", sorted(names) == sorted([p["name"] for p in disks.table(t.before[0])] + ["nuxos-boot", "nuxos-root"]), names)


@scenario
def arabic(t):
    """Choose the Arabic keyboard and type everything in Latin letters, as its layout pair
    starts in them."""
    t.make("blank")
    t.install(erase=True, keyboards=[["Arabic"]])
    t.boot()
    # Niri's process shows before it answers, and it asks localed for the layouts even later.
    before = until("second layout in the session", lambda: (k := t.niri("keyboard-layouts")) and k["names"][1:] and k, 30)

    def press():
        start = time.monotonic()
        t.vm.press("alt", "shift")
        while not (arabic := t.niri("keyboard-layouts")["current_idx"] == 1) and time.monotonic() - start < 3:
            time.sleep(0.1)
        t.note(f"{'Arabic' if arabic else 'still English'} {time.monotonic() - start:.1f} s after Alt+Shift")
        return arabic

    # In one run, Niri still reported English right after the press, and the cause is unknown.
    # The second press tells a lost press from a dead shortcut, but only the first counts.
    switched = press()
    if not switched:
        press()
    t.save("keyboard.txt", f"{before}\n{t.niri('keyboard-layouts')}\n{t.vm.shell('localectl status')[1]}")
    t.check("the session has both layouts", before["names"] == ["English (US)", "Arabic"], before)
    t.check("Alt+Shift switches to Arabic", before["current_idx"] == 0 and switched, before)


@scenario
def offline(t):
    """Install from the ISO alone, on a machine without a network card."""
    t.net = None
    t.make("blank")
    t.install(erase=True)
    t.boot()
    t.session()


@scenario
def offline_german(t):
    """The same with German as the language and the keyboard, whose files the ISO doesn't have,
    and with a network that leads nowhere."""
    t.net = "user,restrict=on"
    t.make("blank")
    t.install(erase=True, locale="de_DE.UTF-8", keyboards=[["German"]], layout="de")
    t.boot(layout="de")
    t.session()


@scenario
def hibernate(t):
    """Hibernate, and find the same programs running after the next start. Without a desktop,
    because the VM's GPU with 3D can't hibernate."""
    t.make("blank")
    t.install(erase=True)
    t.boot(plain=True)
    until("swap file", lambda: t.vm.shell("grep -q ^/swapfile /proc/swaps")[0] == 0, 600, 1)
    created, booted = map(int, t.output("stat -c %W /swapfile; awk '/^btime / {print $2}' /proc/stat").split())
    t.check("the installer created swap before first boot", 0 < created < booted, (created, booted))
    t.vm.shell("systemd-run --unit marker sleep infinity")

    def running():
        return t.vm.shell("cat /proc/sys/kernel/random/boot_id; systemctl show -P MainPID marker")[1].split()
    before = running()
    t.vm.shell("systemd-run --on-active=0.5 systemctl hibernate")
    until("power-off", lambda: t.vm.qmp("query-status")["status"] == "shutdown", 600)
    t.vm.kill()
    t.boot("resumed", plain=True, resumes=True)
    t.check("the same system goes on, with its programs", len(before) == 2 and running() == before, f"{before}, then {running()}")


@scenario
def nvidia(t):
    """With an NVIDIA card, install its driver too. The card is only made up, so nothing uses the driver."""
    t.make("blank")
    t.install(erase=True, nvidia=RTX_3060, upstream=True)
    t.boot()
    rc, driver = t.vm.shell("modinfo -F version nvidia")
    t.check("the running kernel has the pinned driver", rc == 0 and driver.strip() == os.environ["NVIDIA_VERSION"], driver)
    # They are on this disk during the install (calamares/build-on-disk.sh).
    rc, left = t.vm.shell("ls -A /nix/var/nix/builds")
    t.check("no build files are left", rc == 0 and not left.strip(), f"exit {rc}: {left}")


@scenario
def nvidia_offline(t):
    """Install NVIDIA's driver without a network card."""
    t.net = None
    nvidia(t)


@scenario
def nvidia_restricted(t):
    """Install NVIDIA's driver with a network that leads nowhere."""
    t.net = "user,restrict=on"
    nvidia(t)


@short
def end_of_disk_layout(t):
    """Only the partitioning of end-of-disk-dvorak, stopped where nixos-install would start."""
    t.make("windows-end")
    t.install(until_layout=True)


@short
def no_encryption(t):
    """Refuse an unencrypted install."""
    t.make("windows")
    t.install(encrypt=False, refused="requires disk encryption")


@short
def second_xbootldr(t):
    """Refuse a disk that already has an XBOOTLDR partition."""
    t.make("xbootldr")
    t.install(refused="already has a boot partition")


@short
def no_esp(t):
    """Refuse a disk without an ESP, when only another disk has one."""
    t.make("other", "data")
    t.install(refused="is on another disk")


@short
def fallback_only(t):
    """Refuse an ESP that has another system's only boot loader where NuxOS puts its own."""
    t.make("fallback-only")
    t.install(refused="only as EFI/BOOT/BOOTX64.EFI")


@short
def not_an_esp(t):
    """Refuse an ext4 with an ESP's type, and leave its unfinished journal alone."""
    t.make("not-an-esp")
    t.install(refused="can't be read as FAT")


@short
def unfinished(t):
    """Replace what an install into 31 GiB left when it stopped before making filesystems."""
    t.make("other", "unfinished")
    # A used block well inside the old root. QEMU unmaps discarded blocks in the raw image.
    old = next(p for p in disks.table(t.disks[-1]) if p["name"] == "nuxos-root")
    at = (old["start"] + old["size"] // 2) * 512
    with open(t.disks[-1], "r+b") as f:
        f.seek(at)
        f.write(b"x" * 4096)
    t.replaced = ["nuxos-boot", "nuxos-root"]
    t.install(replace="nuxos-root", until_layout=True)
    with open(t.disks[-1], "rb") as f:
        t.check("the new encrypted root discarded the old data", disks.next_data(f, at) > at)


@short
def repurposed(t):
    """Replace an old nuxos-root, but not the data beside it that is still named nuxos-boot."""
    t.make("repurposed")
    t.replaced = ["nuxos-root"]
    t.install(replace="nuxos-root", until_layout=True)


@short
def reformatted(t):
    """Refuse to replace an old nuxos-root while its nuxos-boot, still an XBOOTLDR, has data."""
    t.make("reformatted")
    t.install(replace="nuxos-root", refused="remove its bls_boot flag")


@short
def other_nixos(t):
    """Refuse to share the ESP of another NixOS."""
    t.make("nixos")
    t.install(refused="the boot files of another NixOS")


@short
def mbr(t):
    """Offer only Erase on an MBR disk."""
    t.make("mbr")
    t.live()
    t.partitions_page()
    radios = [n["name"] for n in t.ui() if n["role"] == "radio button"]
    t.check("only Erase is offered", len(radios) == 1 and "Erase disk" in radios[0], radios)
    # Its passphrase fields show once a choice is made, Replace too if it is hidden.
    t.check("nothing is chosen yet", not any(n["role"] == "password text" for n in t.ui()))
    t.click("radio button", "Erase disk")
    t.find("password text")


@short
def too_small(t):
    """Refuse to erase a disk just under the minimum size, beside one that satisfies the Welcome page."""
    t.make("blank", "too-small")
    t.install(erase=True, refused="it has 29.9 GiB, and NuxOS needs a disk of at least 30 GiB")


@short
def just_enough(t):
    """Erase a disk of exactly the minimum size."""
    t.make("just-enough")
    t.install(erase=True, until_layout=True)


@short
def keyboard_change(t):
    """Go back after typing every password, choose Arabic and click Next at once. The passwords
    must be typed again, and the installed system must get the layouts they are typed with."""
    t.make("blank")
    t.live()
    t.partitions_page()
    t.click("radio button", "Erase disk")
    for i in range(2):
        t.fill("password text", i, PASSPHRASE)
    for page in ("What is your name?", "Keyboard model:"):
        t.click("button", "Back")
        t.find("label", page)
    t.pick(1, "Albanian")  # Arabic is in sight then, and paging to it would try other layouts
    time.sleep(2)
    offered = [n["name"] for n in t.ui() if n["role"] == "list item"]
    t.check("no layout is offered that can't be installed", not any("custom" in name for name in offered), offered)
    arabic, forward = t.find("list item", "Arabic"), t.find("button", "Next")
    for spot in (arabic, forward):
        t.vm.click(spot["x"], spot["y"])
    t.find("label", "What is your name?")

    def empty(what):
        typed = [n["name"] for n in t.ui() if n["role"] == "password text"]
        t.check(f"the {what} must be typed again", typed and not any(typed), typed)
    empty("passwords")
    for i in range(4):
        t.fill("password text", i, PASSWORD)
    t.next("Select storage device:")
    empty("passphrase")
    for i in range(2):
        t.fill("password text", i, PASSPHRASE)
    t.next("This is an overview")
    t.click("button", "Install")
    written = "/tmp/calamares-root-*/etc/nixos/configuration.nix"
    until("configuration.nix", lambda: t.vm.sh(f"grep -q 'Starting job \"nixos\"' {SESSION_LOG}")[0] == 0, 300, 1)
    used = json.loads(t.vm.sh("cd /; runuser -u nixos -- env NIRI_SOCKET=$(ls /run/user/1000/niri.*.sock) niri msg --json keyboard-layouts")[1])["names"]
    config = t.vm.sh(f"cat {written}")[1]
    t.save("configuration.nix", config)
    t.save("session.log", t.vm.sh(f"cat {SESSION_LOG}")[1])
    t.check("the wizard's layouts are installed", used == ["English (US)", "Arabic"] and 'keyboardLayout = "us,ara"' in config, used)


@short
def crashed_linux(t):
    """Write nothing before Install, not even to a Linux that crashed or hibernates, whose
    filesystems, RAID and LVM any normal use would change. It is on the disk that isn't chosen."""
    t.make("blank", "blank")
    vm = t.start("crash", t.disks, iso=t.opts.iso)
    vm.wait_agent()
    rc, out = vm.sh(read(f"{HERE}/guest/crash.sh"))
    vm.kill()
    t.vm = None
    t.save("crash.txt", out)
    if rc:
        raise Failed(f"making a crashed Linux: {out}")
    disks.copy(t.disks[0], t.before[0])
    t.live()
    # LVM can only roll a volume back with this module, and here doesn't find the program to load it.
    # That isn't what must keep it from trying.
    rc, out = t.vm.sh("modprobe dm-snapshot")
    if rc:
        raise Failed(f"loading dm-snapshot: {out}")
    # A wizard that is stopped just as its KPMcore helper starts leaves the helper behind, and the
    # next wizard's disk scan waits for that one forever. After its own scan it can be stopped.
    t.find("button", "Next", timeout=180)
    t.live()
    t.partitions_page()
    t.click("radio button", "Erase disk")
    for i in range(2):
        t.fill("password text", i, PASSPHRASE)
    t.next("This is an overview")
    log = t.vm.sh(f"cat {SESSION_LOG}")[1]
    t.save("session.log", log)
    t.check("the wizard looked at both roots", all(re.search(f"/dev/nvme.*{p}:Other Linux", log) for p in "12"))
    t.click("button", "Cancel")
    t.click("button", "Yes")
    until("end of the wizard", lambda: t.vm.sh("pgrep calamares")[0], 30)
    raid = t.vm.sh("cat /proc/mdstat")[1]
    t.check("the RAID runs, so that its partitions aren't taken for free ones", "active" in raid, raid)
    t.vm.stop()
    for before, now in zip(t.before, t.disks):
        changed = [p["name"] for p in disks.table(before) if not disks.same_bytes(before, now, p["start"] * 512, p["size"] * 512)]
        t.check(f"nothing was written to {os.path.basename(now)}", disks.identical(before, now), changed)


@short
def intel_raid(t):
    """Don't go on with the synchronization of an Intel firmware RAID, and refuse to install on
    one of its disks."""
    t.make("blank", "blank")
    vm = t.start("raid", t.disks, iso=t.opts.iso)
    vm.wait_agent()
    rc, out = vm.sh(read(f"{HERE}/guest/intel-raid.sh"))
    vm.kill()
    t.vm = None
    t.save("raid.txt", out)
    if rc:
        raise Failed(f"making an Intel RAID: {out}")
    for img, before in zip(t.disks, t.before):
        disks.copy(img, before)
    t.live()
    # It is the live session that is saved, so udev has to find the disks once more.
    rc, out = t.vm.sh(read(f"{HERE}/guest/intel-raid-udev.sh"))
    if rc:
        raise Failed(f"showing udev the RAID: {out}")
    t.save("raids.txt", t.vm.sh("cat /proc/mdstat; lsblk -o NAME,FSTYPE")[1])
    # A container without its volume is there too, and one that isn't active.
    devices = t.vm.sh("ls /sys/block")[1].split()
    t.check("the RAID isn't started", "nvme0n1" in devices and not any(d.startswith("md") for d in devices), devices)
    t.install(erase=True, refused="is marked as part of a RAID")


class Test:
    replaced = []  # the names of the earlier partitions that the install is to replace
    writes = 1  # GiB its next VMs may write to its disk images
    net = "user"  # QEMU's network, or None. Without internet the VMs run the ISO's own installer

    def __init__(self, name, opts):
        self.name, self.opts = name, opts
        self.work, self.out = f"{opts.vm}/{opts.stamp}-{name}", f"{opts.out}/{opts.stamp}-{name}"
        os.makedirs(self.work)
        os.makedirs(self.out)
        self.disks, self.before, self.failures, self.lines = [], [], [], []
        self.kept, self.asked, self.reused = f"{opts.vm}/installed-{name}", [], ""
        self.vm = None
        self.t0 = time.monotonic()

    def note(self, line):
        self.lines.append(f"{time.monotonic() - self.t0:6.1f} load {os.getloadavg()[0]:4.1f} {line}")

    def check(self, what, ok, why=""):
        self.note(f"{'PASS' if ok else 'FAIL'} {what}{'' if ok or not why else f': {why}'}")
        if not ok:
            self.failures.append(what)

    def save(self, name, text):
        with open(f"{self.out}/{name}", "w") as f:
            f.write(text)

    def make(self, *kinds):
        """Create the machine's disks, and keep a copy of each to compare with later."""
        self.asked.append(repr([disks.KINDS[kind] for kind in kinds]))
        for i, kind in enumerate(kinds):
            img, before = f"{self.work}/disk{i}.img", f"{self.work}/disk{i}.before"
            if not self.opts.from_installed:
                disks.make(kind, img)
                disks.copy(img, before)
            self.disks.append(img)
            self.before.append(before)

    def start(self, name, disks, **kw):
        asked = time.monotonic()
        self.vm = VM(self.work, name, disks, writes=self.writes, net=self.net, **kw)
        self.t0 += self.vm.started - asked  # a verdict's time excludes the wait for room
        self.note(f"started the {name} VM")
        return self.vm

    # The live session

    def live(self):
        """Start the installer, in the live session that is running or else a new one."""
        if self.vm:
            vm = self.vm
        elif self.opts.release or self.net != "user":
            vm = self.start("live", self.disks, iso=self.opts.iso)
            vm.wait_agent()
            on_iso, here = vm.sh("nixos-version --configuration-revision")[1].strip(), os.environ["REVISION"]
            if self.opts.release and (on_iso != here or "dirty" in here):
                raise Failed(f"a release run needs an ISO of this commit: the ISO is {on_iso}, the checkout {here}")
            # What nixos-install takes over the network, inject() can't send without one.
            on_iso = vm.sh("dirname $(dirname $(readlink -f /run/current-system/sw/bin/calamares))")[1].strip()
            if on_iso != self.opts.installer:
                raise Failed(f"without internet the ISO's own installer runs, and it is {on_iso}, not {self.opts.installer}: build the ISO again")
            opened(vm)
            prepare(vm)
        else:
            state = saved_state(self)
            vm = self.start("live", self.disks, iso=f"{state}/live.qcow2", incoming=state)
            vm.wait_agent()
            inject(vm, self.opts)
        rc, out = vm.sh(f"date -s @{int(time.time())} >/dev/null; until [ $(lsblk -dno NAME | grep -c nvme) = {len(self.disks)} ]; do sleep .1; done; "
                        f"rm -f {SESSION_LOG}; . /run/vmtest; start_installer " + ("/run/current-system/sw" if self.opts.release or self.net != "user" else self.opts.installer) + "/bin/")
        if rc:
            raise Failed(f"could not start Calamares: {out}")

    def ui(self):
        for _ in range(5):  # a widget that goes away meanwhile makes it fail
            rc, out = self.vm.sh(". /run/vmtest; ui", stdin=read(f"{HERE}/guest/ui.py"))
            if rc == 0:
                return json.loads(out.partition("\n")[0])  # a busy guest can add a warning
        raise Failed(f"reading the window: {out}")

    def find(self, role, name="", nth=0, state="enabled", timeout=90):
        """The nth widget of that role whose name contains name, once it is there."""
        def look():
            hits = [n for n in self.ui() if n["role"] == role and name in n["name"] and state in n["states"]]
            return hits[nth] if len(hits) > nth else None
        return until(f'{state} {role} "{name}"', look, timeout)

    def click(self, *args, **kw):
        n = self.find(*args, **kw)
        self.vm.click(n["x"], n["y"])

    def next(self, page):
        """Click Next, and wait until the page holds the label page."""
        self.vm.shot("before-next")
        # Typing a passphrase starts a scan, whose dialog swallows clicks on the page behind it.
        until("end of the disk scan", lambda: not any("Scanning" in n["name"] for n in self.ui()), 90)
        self.click("button", "Next")
        self.find("label", page)

    def pick(self, nth, text):
        """Pick text in the nth list of the Keyboard page. Paging through the list instead of
        typing the name works whatever layout the page has just applied."""
        self.click("list", nth=nth)
        self.vm.press("home")

        def shown():
            hit = next((n for n in self.ui() if n["role"] == "list item" and n["name"].split("/")[0] == text), None)
            return hit or self.vm.press("pgdn")
        item = until(f'"{text}" in the list', shown, 120)
        self.vm.click(item["x"], item["y"])
        self.find("list item", text, state="selected")

    def fill(self, role, nth, text):
        self.click(role, nth=nth)
        self.vm.press("ctrl", "a")
        self.vm.type(text)

    def partitions_page(self, keyboards=(), layout="us", locale=None):
        """Go through the wizard up to the Partitions page, and choose the last disk there.
        Of several keyboards, each is a change of mind about the one before."""
        self.find("button", "Next", timeout=180)  # after an internet check and a disk scan
        self.next("Region:")
        for i in range(2 if locale else 0):  # the language, then the formats
            self.click("button", "Change", nth=i)
            self.pick(1, locale)
            self.click("button", "OK")
        self.next("Keyboard model:")
        for i, names in enumerate(keyboards):
            if i:
                self.next("What is your name?")
                self.click("button", "Back")
                self.find("label", "Keyboard model:")
            for nth, name in enumerate(names, 1):
                self.pick(nth, name)
        self.vm.keymap = machine.LAYOUTS[layout]
        self.next("What is your name?")
        self.fill("text", 0, FULL_NAME)
        self.find("text", LOGIN)  # Calamares's suggestion
        self.fill("text", 2, HOSTNAME)
        for i in range(4):
            self.fill("password text", i, PASSWORD)
        self.next("Select storage device:")
        for last in (False, False, True):  # a page that is still being built loses the click
            self.click("combo box")
            try:
                self.find("list item", "/dev/", timeout=30)
                break
            except Failed:
                if last:
                    raise
        time.sleep(1)
        self.vm.shot("disks")
        # Not the crashed Linux's RAID and LVM, which are offered beside the disk they are on.
        offered = [n for n in self.ui() if n["role"] == "list item" and "/dev/" in n["name"] and not re.search("/dev/(md|othervg)", n["name"])]
        self.check("exactly the machine's disks are offered, not the USB stick", len(offered) == len(self.disks), [n["name"] for n in offered])
        # By serial number, as the kernel names disks in the order they respond.
        target = self.vm.sh(f"lsblk -dno NAME,SERIAL | sed -n 's/ *DISK{len(self.disks) - 1}$//p'")[1].strip()
        self.note(f"choosing /dev/{target}")
        hit = next(n for n in offered if f"/dev/{target})" in n["name"])
        self.vm.click(hit["x"], hit["y"])
        time.sleep(1)

    def install(self, erase=False, replace=None, encrypt=True, keyboards=(), layout="us", locale=None, nvidia=None, undecided=False,
                refused=None, until_layout=False, lose_network=False, upstream=False):
        """Install to the last disk: erase it, or replace the partition with that name or else
        the largest free space. With refused, the install must stop with that text and change
        nothing; with until_layout, stop it when the partitions are done; with lose_network,
        make it fail. nvidia adds a card with that device ID. undecided goes through change_of_mind() first.
        Downloads come from the build host's store if it has them, and with upstream only from
        cache.nixos.org."""
        self.asked.append(repr({k: v for k, v in locals().items() if k != "self"}))
        if self.opts.from_installed:
            return lose_network or self.reuse()
        self.writes = 1 if refused or until_layout else 20 if nvidia else 10
        self.live()
        if self.net == "user" and not upstream:
            self.vm.sh(f"mkdir -p /root/.config/nix; echo extra-substituters = {STORE_CACHE} >/root/.config/nix/nix.conf")
        if nvidia:
            rc, out = self.vm.sh(f"CARD={nvidia}\n" + read(f"{HERE}/guest/nvidia.sh"))
            if rc:
                raise Failed(f"adding an NVIDIA card: {out}")
        self.partitions_page(keyboards, layout, locale)
        choices = [n["name"] for n in self.ui() if n["role"] == "radio button"]
        self.check("the wizard doesn't offer to shrink a partition", not any("alongside" in c for c in choices), choices)
        if undecided:
            self.change_of_mind(replace)
        if erase:
            self.click("radio button", "Erase disk")
        else:
            self.click("radio button", "Replace a partition")
            self.vm.click(*self.region(replace))
        # Calamares rescans the disk in a thread, and once crashed while its window was read then.
        time.sleep(3)
        if encrypt:
            for i in range(2):
                self.fill("password text", i, PASSPHRASE)
        else:
            self.click("check box", "Encrypt system")
        self.next("This is an overview")
        if undecided:
            self.click("button", "Back")
            self.find("label", "Current:")
            self.next("This is an overview")
        self.vm.shot("summary")
        self.click("button", "Install")
        self.note("install started")
        if lose_network:
            until("copying of NuxOS", lambda: self.vm.sh(f"grep -q 'copying path' {SESSION_LOG}")[0] == 0, 300, 1)
            time.sleep(20)
            self.vm.qmp("set_link", name="nic", up=False)
            self.note("network lost")
        self.finish(refused, until_layout, lose_network, upstream)

    def change_of_mind(self, replace):
        """Leave the Partitions page and change the choice there in ways that once crashed the
        wizard, or chose a partition that can't be replaced."""
        def nothing_chosen(what):
            time.sleep(1)
            on = [n for n in self.ui() if n["role"] == "button" and "Next" in n["name"] and "enabled" in n["states"]]
            self.check(f"nothing is chosen after {what}", not on)

        self.click("button", "Back")
        self.find("label", "What is your name?")
        self.next("Select storage device:")
        self.click("radio button", "Replace a partition")
        self.vm.click(*self.region(replace))
        time.sleep(3)
        for i in range(2):
            self.fill("password text", i, PASSPHRASE)
        self.vm.click(*self.region(replace))  # gives the bar the keyboard
        self.find("button", "Next")
        self.vm.press("slash")
        nothing_chosen("typing the start of a small partition's path")
        self.click("radio button", "Erase disk")
        time.sleep(3)
        self.vm.click(*self.region(replace))
        self.click("radio button", "Replace a partition")
        nothing_chosen("clicking a partition during Erase, then Replace")

    def region(self, name):
        """Where the partition with that name, or else the largest free space, is on the
        Partitions page's "Current" bar. The bar isn't in the accessibility tree, so this
        repeats PartitionBarsView::computeItemsVector."""
        label = self.find("label", "Current:")
        cancel = self.find("button", "Cancel")
        regions, at = [], 2048
        for p in sorted(disks.table(self.disks[-1]), key=lambda p: p["start"]):
            regions += [(p["start"] - at, None), (p["size"], p["name"])]
            at = p["start"] + p["size"]
        regions.append((disks.SIZE // 512 - 33 - at, None))
        regions = [r for r in regions if r[0] > 2048]
        total = sum(size for size, _ in regions)
        shown = [(max(size, total / 100), label) for size, label in regions]
        i = max((i for i, r in enumerate(shown) if r[1] == name), key=lambda i: shown[i][0])
        middle = (sum(s for s, _ in shown[:i]) + shown[i][0] / 2) / sum(s for s, _ in shown)
        left, right = label["x"] + label["w"] // 2 + 6, cancel["x"] + cancel["w"] // 2 - 3
        return round(left + middle * (right - left)), label["y"] - label["h"] // 2 + 7

    def finish(self, refused, until_layout, lose_network, upstream):
        """Wait for the install to end, and judge how it did."""
        vm = self.vm

        def ended():
            if (refused or until_layout) and vm.sh(f"grep -q 'Starting job \"nixos\"' {SESSION_LOG}")[0] == 0:
                return "it reached nixos-install", []
            shown = self.ui()
            if any("All done." in n["name"] for n in shown):
                return "it installed", shown
            # Not the page's "Installation Failed", which shows before the dialog that explains it.
            if any(n["role"] in ("dialog", "alert") for n in shown):
                time.sleep(1)
                return "it failed", self.ui()
        end, shown = until("end of the install", ended, 1800, 2)
        text = "\n".join(n["name"] for n in shown if n["name"])
        vm.shot("end")
        log = vm.sh(f"cat {SESSION_LOG}")[1]
        self.save("session.log", log)
        self.save("end.txt", "\n".join(f"{n['role']}: {n['name']}" for n in shown if n["name"]))
        if lose_network:
            self.check("the install fails without the network", end == "it failed", f"{end}: {text}")
            vm.qmp("set_link", name="nic", up=True)
            return
        if until_layout:
            vm.kill()
        else:
            vm.stop()
        if refused:
            self.check(f"the install is refused with \"{refused}\"", end == "it failed" and refused in text, f"{end}: {text}")
            self.check("nothing was written to any disk", all(map(disks.identical, self.before, self.disks)))
            # The log holds password hashes.
            self.check("the error offers no upload of the log", "web" not in text and not any(n["name"] == "Yes" for n in shown), text)
        else:
            self.check("the install succeeds", end == ("it reached nixos-install" if until_layout else "it installed"), f"{end}: {text}")
        if end == "it installed":
            sources = dict(collections.Counter(re.findall(r"copying path '[^']*' from '([^']*)'", log)))
            self.note(f"downloaded paths: {sources}")
            if upstream:
                self.check("every download came from cache.nixos.org", set(sources) <= {UPSTREAM}, sources)
        if not refused:  # else the disks are identical, and its ESP may not be one that this can read
            self.undamaged()
        if self.failures:
            raise Failed("the install went wrong")
        if not until_layout and not refused:
            self.keep()

    def origin(self):
        """What the installed disks follow from: a reused install must agree in all of it."""
        steps = (disks.make, Test.install, Test.partitions_page, Test.region)
        return {"ISO": self.opts.iso, "installer": self.opts.installer, "nuxos pin": os.environ["PIN"],
                "disks or install arguments": self.asked, "way of installing": "".join(map(inspect.getsource, steps))}

    def keep(self):
        """Keep the installed disks for --from-installed, before their first boot. They aren't
        copied, as that takes a minute or more: from here on, the scenario writes to overlays."""
        with locked(f"{self.kept}.lock"):
            shutil.rmtree(self.kept, ignore_errors=True)
            os.makedirs(self.kept)
            self.link(self.work, self.kept)
            with open(f"{self.kept}/origin.json", "w") as f:  # last, so only a whole copy has it
                json.dump({"run": os.path.basename(self.work), "origin": self.origin()}, f)
        self.overlay()

    def link(self, old, new):
        """Put the disks in both directories. Hard links, as another run may replace the kept ones
        while this one needs them."""
        for f in glob.glob(f"{old}/disk*.img") + glob.glob(f"{old}/disk*.before"):
            os.link(f, f"{new}/{os.path.basename(f)}")
        shutil.copy(f"{old}/vars.fd", new)

    def overlay(self):
        for i, img in enumerate(self.disks):
            self.disks[i] = img.replace(".img", ".qcow2")
            subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", "-F", "raw", "-b", img, self.disks[i]], check=True)

    def reuse(self):
        """Take the disks that keep() kept, if this run would have installed the same."""
        with locked(f"{self.kept}.lock"):
            if not os.path.exists(f"{self.kept}/origin.json"):
                raise Failed("there is no kept install of this scenario")
            kept, now = json.loads(read(f"{self.kept}/origin.json")), self.origin()
            if other := [k for k in now if kept["origin"].get(k) != now[k]]:
                raise Failed(f"the kept install {kept['run']} differs in its {' and '.join(other)}: run without --from-installed")
            self.link(self.kept, self.work)
        self.overlay()
        self.reused, self.writes = f", reusing the install of {kept['run']}", 10
        self.t0 = time.monotonic()

    def undamaged(self):
        """Check that what was on the disks before is still there."""
        for i, before in enumerate(self.before):
            with disks.raw(self.disks[i]) as after:
                self.save(f"disk{i}.json", json.dumps({"before": disks.table(before), "after": disks.table(after)}, indent=1))
                if i < len(self.disks) - 1:
                    self.check(f"disk {i} is untouched", disks.identical(before, after))
                elif disks.table(before):
                    found = disks.damage(before, after, self.replaced)
                    self.check("earlier partitions and ESP files are intact", not found, "; ".join(found))

    # The installed system

    def boot(self, name="installed", layout="us", entry=0, plain=False, resumes=False):
        """Boot the installed disk, from that entry of the boot menu, unlock it and log in. With
        plain it can hibernate but has no desktop to log in to. resumes says that it did."""
        if self.vm and self.vm.qemu.poll() is None:
            self.stop()
        vm = self.start(name, self.disks, gl=True, plain=plain)
        vm.keymap = machine.LAYOUTS[layout]
        if entry:
            until("boot menu", lambda: "Boot in" in read(f"{vm.work}/serial.log"), 60, 0.05)
            for _ in range(entry):
                vm.press("down")
            vm.shot("boot-menu")
            vm.press("ret")
        until("passphrase prompt", lambda: "passphrase-prompt" in read(f"{vm.work}/serial.log"), 300)
        time.sleep(2)  # the console drops what was typed before it is ready
        vm.shot("passphrase-prompt")
        vm.type(PASSPHRASE + "\n")
        vm.reconnect() if resumes else vm.shell("true", 300)
        self.check(f"{name}: the passphrase unlocks the disk", True)
        if plain:
            return
        if self.net == "user":
            rc, out = vm.shell(read(f"{HERE}/guest/github.sh"))
            if rc:
                raise Failed(f"leading github.com to the build host: {out}")
        if SMALL:
            vm.shell(f"loginctl enable-linger {LOGIN}")  # the session check needs a user manager
        else:
            self.login()
            self.check(f"{name}: the greeter login starts Niri", True)
        failed = vm.shell("systemctl --failed --no-legend --plain")[1].strip()
        self.check(f"{name}: no unit failed", not failed, failed)

    def stop(self):
        """Power off the installed system, and check the other data once more."""
        self.vm.stop()
        self.undamaged()

    def output(self, command):
        rc, out = self.vm.shell(command)
        if rc:
            raise Failed(f"{command}: {out}")
        return out

    def system(self):
        return self.output("readlink -e /run/current-system").strip()

    def lock(self):
        return self.output("cat /etc/nixos/flake.lock")

    def newer(self):
        """Whether the fixture's newer NuxOS runs (test/serve-nuxos.sh)."""
        return self.vm.shell("[ -e /etc/nuxos-fixture ]")[0] == 0

    def niri(self, what, user=LOGIN):
        """The answer of that user's Niri, or None while it isn't listening yet."""
        rc, out = self.vm.shell(f"runuser -u {user} -- env NIRI_SOCKET=$(ls /run/user/$(id -u {user})/niri.*.sock) niri msg --json {what}")
        return json.loads(out) if rc == 0 else None

    def login(self):
        vm = self.vm
        session = f"loginctl list-sessions --no-legend | grep -q ' {LOGIN} .*seat0' && pgrep -u {LOGIN} niri"
        until("greeter", lambda: self.niri("layers", "dms-greeter"), 180)  # it is on the screen once it is a layer
        time.sleep(4)  # it stays black until it has loaded its users, or for 3 seconds

        def attempt():
            # The first click opens the list of users, and the second picks the only one.
            vm.click(960, 540)
            time.sleep(1)
            vm.click(923, 495)
            time.sleep(1)
            vm.shot("greeter")
            vm.type(PASSWORD + "\n")
            end = time.monotonic() + 10
            while time.monotonic() < end:
                if vm.shell(session)[0] == 0:
                    return True
                time.sleep(0.5)
        until("session after the greeter login", attempt, 180)

    def session(self, update=False):
        """Run the session checks as the installed system's user. Whether an update works doesn't
        depend on the disks or the keyboard, so one scenario checks it."""
        vm = self.vm
        rev, nar_hash = os.environ["PIN"].split()
        script = read(f"{HERE}/guest/session-check.sh")
        _, out = vm.shell(f"cat >/tmp/session-check.sh <<'END'\n{script}\nEND\n"
                          f"runuser -l {LOGIN} -c 'XDG_RUNTIME_DIR=/run/user/$(id -u) P={PASSWORD} R={rev} H={nar_hash} UPDATE={int(update)} bash /tmp/session-check.sh'", 1800)
        vm.shot("desktop")
        self.save("session-check.txt", out)
        for name in ("rebuild", *["pin"] * (self.net == "user"), *["update"] * update, "password", "zone", "failed"):
            line = next((l for l in out.splitlines() if l.startswith(f"VERDICT {name} ")), "no verdict")
            self.check(f"session: {name}", line == f"VERDICT {name} PASS", line)
        self.save("system.txt", vm.shell("lsblk -o NAME,SIZE,TYPE,FSTYPE,PARTTYPE,PARTLABEL,MOUNTPOINTS; bootctl list --no-pager; "
                                         "find /efi /boot -printf '%y %10s %p\\n'; tail -n +1 /etc/nixos/*")[1])

    def run(self):
        error = None
        try:
            SCENARIOS[self.name](self)
            if self.vm.gl:
                self.stop()
        except Failed as e:
            error = str(e)
        except Exception:
            error = traceback.format_exc()
        if self.vm:
            if error:
                self.vm.shot("failure")
                if not self.vm.gl and self.vm.qemu.poll() is None:
                    with contextlib.suppress(OSError):  # a guest that hangs must not hide why
                        self.save("session.log", self.vm.sh(f"cat {SESSION_LOG}")[1])
                        self.save("journal.txt", self.vm.sh("journalctl -b -o short-monotonic --no-pager")[1])
            self.vm.kill()
        if error and error != "the install went wrong":
            self.note(f"FAIL {error}")
            self.failures.append(error.splitlines()[-1])
        verdict = f"{'FAIL' if self.failures else 'PASS'} {self.name} {time.monotonic() - self.t0:.0f} s{self.reused}{', INSTALLING THE SMALL SYSTEM WITHOUT A DESKTOP' * SMALL}"
        mode = f"{'ISO booted from scratch' if self.opts.release or self.net != 'user' else 'saved live session'}, installer {self.opts.installer}"
        self.save("verdict.txt", "\n".join([verdict, f"installer revision {os.environ['REVISION']}", f"ISO {self.opts.iso}", mode, *self.lines]) + "\n")
        for d in os.listdir(self.work):
            if os.path.isdir(f"{self.work}/{d}"):
                shutil.copytree(f"{self.work}/{d}", f"{self.out}/{d}", ignore=shutil.ignore_patterns("*.sock", "*.qcow2"))
        shutil.rmtree(self.work)
        print("\n".join([verdict, *(f"  {l}" for l in self.lines if " FAIL " in l), f"  evidence: {self.out}"]), flush=True)
        return not self.failures


def read(path):
    with open(path, errors="replace") as f:
        return f.read()


@contextlib.contextmanager
def locked(path):
    """Hold a lock against the other scenarios, in this run and in others beside it."""
    with open(path, "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        yield


def opened(vm):
    """Wait until the ISO's own installer has opened by itself. Its log starts once it has a
    display; a process alone may be one that is about to crash without."""
    until("installer that opened by itself", lambda: vm.sh(f"pgrep calamares && [ -s {SESSION_LOG} ]")[0] == 0, 300)
    # A boot that stalled can leave the login screen in front of it, for good.
    front = '[ "$(loginctl show-session "$(loginctl show-seat seat0 -P ActiveSession)" -P Name)" = nixos ]'
    until("live desktop in front of the login screen", lambda: vm.sh(front)[0] == 0, 60)


def prepare(vm):
    """Define, in the live session, how to start Calamares with accessibility on and how to
    read its window."""
    rc, out = vm.sh(read(f"{HERE}/guest/live.sh"))
    if rc:
        raise Failed(f"preparing the live session: {out}")


def saved_state(test):
    """The live session of the ISO, saved once Calamares has started. Made on first use."""
    opts = test.opts
    key = hashlib.sha256("".join([opts.iso, os.path.realpath(shutil.which("qemu-system-x86_64")), read(f"{HERE}/vm.py"), read(f"{HERE}/guest/live.sh")]).encode()).hexdigest()[:12]
    state = f"{opts.vm}/live-{key}"
    with locked(f"{opts.vm}/state.lock"):
        if not os.path.isdir(state):
            tmp = f"{state}.part"
            for old in glob.glob(f"{opts.vm}/live-*/made-by-vm-test"):  # gigabytes each, and of another ISO
                shutil.rmtree(os.path.dirname(old))
            os.makedirs(tmp)
            open(f"{tmp}/made-by-vm-test", "w").close()
            vm = test.start("save", [], iso=opts.iso)
            vm.wait_agent()
            opened(vm)
            prepare(vm)
            vm.sh("pkill calamares; sleep 3; sync; fstrim -a; echo 3 >/proc/sys/vm/drop_caches")
            vm.save(tmp)
            os.rename(tmp, state)
            test.note("saved the live session (first use of this ISO)")
    return state


def inject(vm, opts):
    """Import this checkout's Calamares into the live store, sending only what it lacks."""
    installer = opts.installer
    closure = subprocess.run(["nix-store", "-qR", installer], check=True, capture_output=True, text=True).stdout
    missing = vm.sh('while read -r p; do [ -e "$p" ] || echo "$p"; done', stdin=closure)[1].split()
    if missing:
        name = f"inject-{os.path.basename(vm.work.removesuffix('/live'))}"
        with open(f"{opts.srv}/{name}", "wb") as f:
            subprocess.run(["nix-store", "--export", *missing], check=True, stdout=f)
        rc, out = vm.sh(f"curl -fsS http://10.0.2.2:8419/{name} | nix-store --import && [ -e {installer} ]")
        os.unlink(f"{opts.srv}/{name}")
        if rc:
            raise Failed(f"injecting the installer: {out}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("scenarios", nargs="*")
    p.add_argument("--iso", help="ISO file (default: ../result-iso)")
    p.add_argument("--release", action="store_true")
    p.add_argument("--from-installed", action="store_true", help="skip the install, and boot the disks the scenario's last one left")
    p.add_argument("--installer", default=os.environ["INSTALLER"], help="a calamares-nixos other than this checkout's, such as a known-bad one")
    p.add_argument("-j", type=int, default=2, help="scenarios at a time (default 2)")
    opts = p.parse_args()
    if not opts.scenarios:
        for name, f in SCENARIOS.items():
            print(f"{name:22} {f.__doc__}")
        return 0
    if unknown := set(opts.scenarios) - set(SCENARIOS):
        p.error(f"unknown scenarios: {', '.join(unknown)}")
    opts.scenarios.sort(key=lambda name: SCENARIOS[name].installs)  # the short ones first
    if SMALL and (opts.release or any(SCENARIOS[name].full for name in opts.scenarios)):
        p.error("this vm-test installs the small NuxOS, which can't stand in for --release or a scenario that needs the desktop")
    if opts.release and (opts.from_installed or opts.installer != os.environ["INSTALLER"]):
        p.error("--release runs the ISO's own installer from the start: no --from-installed or --installer")
    if opts.from_installed and (none := [name for name in opts.scenarios if not SCENARIOS[name].installs]):
        p.error(f"--from-installed: nothing is installed by {', '.join(none)}")
    base = os.path.dirname(os.getcwd())
    opts.vm, opts.out, opts.srv = (f"{base}/{d}" for d in ("vm", "out", "srv"))
    iso = os.path.realpath(opts.iso or f"{base}/result-iso")
    opts.iso = next((os.path.join(d, f) for d, _, fs in os.walk(iso) for f in fs if f.endswith(".iso")), iso)
    opts.stamp = datetime.datetime.now().strftime("%m%d-%H%M%S")
    with concurrent.futures.ThreadPoolExecutor(opts.j) as pool:
        results = list(pool.map(lambda name: Test(name, opts).run(), opts.scenarios))
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
