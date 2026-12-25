"""test_nuxoscheck.py MODULE_DIR IDENTITY_CASES: phase handling and pre-checks of the
nuxoscheck job, against a stub libcalamares. The post-checks read real mounts, so the VM runs
cover them. IDENTITY_CASES (from the flake) holds computer, full and login names with NixOS's own
verdicts; the pre-check must agree with each."""
import http.server
import importlib.util
import json
import os
import re
import socket
import sys
import tempfile
import threading
import time
import types


class GS:
    def __init__(self, values):
        self.values = values

    def value(self, key):
        return self.values.get(key)

    def insert(self, key, value):
        self.values[key] = value


def load(module_dir, config, gs):
    stub = types.ModuleType("libcalamares")
    stub.job = types.SimpleNamespace(configuration=config)
    stub.globalstorage = GS(dict(gs))
    stub.utils = types.SimpleNamespace(debug=lambda m: None, warning=lambda m: None)
    sys.modules["libcalamares"] = stub
    spec = importlib.util.spec_from_file_location("nuxoscheck", f"{module_dir}/main.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


ESP, XBOOTLDR = "C12A7328-F81F-11D2-BA4B-00A0C93EC93B", "bc13c2ff-59e6-4262-a352-b275fd6f7172"
LINUX, WINDOWS = "0FC63DAF-8483-4772-8E79-3D69D8477DE4", "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"


def part(device, parttype, mount="", disk="/dev/nvme0n1"):
    return {"disk": disk, "device": device, "parttype": parttype, "mountPoint": mount}


# Beside Windows on the first disk, with a second disk that has its own ESP.
WINDOWS_DISK = [part("/dev/fixture-esp", ESP, "/efi"), part("/dev/nvme0n1p2", WINDOWS)]
NEW = [part("/dev/nvme0n1p3", XBOOTLDR, "/boot"), part("/dev/nvme0n1p4", LINUX, "/")]
DATA_DISK = [part("/dev/sda1", ESP, disk="/dev/sda"), part("/dev/sda2", WINDOWS, disk="/dev/sda")]
PLAN = WINDOWS_DISK + NEW + DATA_DISK


def moved_esp(*disk):
    """PLAN with the data disk's ESP chosen, and disk as the first disk's own partitions."""
    return [*disk, *NEW, part("/dev/sda1", ESP, "/efi", "/dev/sda"), DATA_DISK[1]]


GOOD = {"firmwareType": "efi", "luksPassphrase": "obscured", "partitionChoices": {"install": "replace"}, "nuxosPlan": PLAN, "requiredStorageGiB": 30.0}
SIZES = {"/dev/too-small": 30 * 2**30 - 512, "/dev/just-enough": 30 * 2**30}


def erase(disk):
    return {**GOOD, "partitionChoices": {"install": "erase"}, "nuxosPlan": [{**p, "disk": disk} for p in (part("/dev/fixture-esp", ESP, "/efi"), *NEW)]}


def result(module_dir, config, gs, gpu=("1002", "7590", "0300"), free=5000, **settings):
    mod = load(module_dir, config, gs)
    mod.MEMINFO = f"{tempfile.mkdtemp()}/meminfo"
    with open(mod.MEMINFO, "w") as f:
        f.write(f"MemTotal:       8118272 kB\nMemFree:        1 kB\nMemAvailable:   {free * 1024} kB\n")
    mod.PCI = tempfile.mkdtemp()
    os.mkdir(f"{mod.PCI}/0000:01:00.0")
    for name, value in zip(("vendor", "device", "class"), gpu):
        with open(f"{mod.PCI}/0000:01:00.0/{name}", "w") as f:
            f.write(f"0x{value}\n")
    for name, value in settings.items():
        setattr(mod, name, value)
    # The one device an install may reuse. Mounting needs root, so esp_problems is tested apart.
    mod.check_esp = lambda dev: [f"checked {dev}"] if dev != "/dev/fixture-esp" else []
    mod.blk = lambda dev, column: {"FSTYPE": "isw_raid_member" if dev == "/dev/raid-half" else "", "SIZE": str(SIZES.get(dev, 500 * 10**9))}[column]
    return mod.run()


def main(module_dir, cases_file):
    cases = [
        ("missing phase", {}, GOOD, "unknown phase"),
        ("unknown phase", {"phase": "during"}, GOOD, "unknown phase"),
        ("pre, replace", {"phase": "pre"}, GOOD, None),
        ("pre, erase", {"phase": "pre"}, {**GOOD, "partitionChoices": {"install": "erase"}}, None),
        ("pre, no encryption", {"phase": "pre"}, {**GOOD, "luksPassphrase": ""}, "encryption"),
        ("pre, encryption unset", {"phase": "pre"}, {k: v for k, v in GOOD.items() if k != "luksPassphrase"}, "encryption"),
        ("pre, BIOS", {"phase": "pre"}, {**GOOD, "firmwareType": "bios"}, "UEFI"),
        ("post, no root", {"phase": "post"}, {}, "rootMountPoint"),
        ("pre, ordinary names", {"phase": "pre"}, {**GOOD, "hostname": "nuxos-test", "fullname": "Test User"}, None),
        ("pre, international name", {"phase": "pre"}, {**GOOD, "fullname": "Zoë Ñúñez-O'Neil"}, None),
        ("pre, hostname ends in hyphen", {"phase": "pre"}, {**GOOD, "hostname": "my-pc-"}, "computer name 'my-pc-'"),
        ("pre, colon in name", {"phase": "pre"}, {**GOOD, "fullname": "Team:Blue"}, "colon"),
        ("pre, replace reads the ESP", {"phase": "pre"}, {**GOOD, "nuxosPlan": [part("/dev/old-esp", ESP, "/efi"), *NEW]}, "checked /dev/old-esp"),
        ("pre, erase doesn't", {"phase": "pre"}, {**GOOD, "partitionChoices": {"install": "erase"}, "nuxosPlan": [part("/dev/old-esp", ESP, "/efi"), *NEW]}, None),
        ("pre, a second XBOOTLDR", {"phase": "pre"}, {**GOOD, "nuxosPlan": [*PLAN, part("/dev/nvme0n1p7", XBOOTLDR)]}, "delete /dev/nvme0n1p7 with GParted"),
        ("pre, an XBOOTLDR on the other disk", {"phase": "pre"}, {**GOOD, "nuxosPlan": [*PLAN, part("/dev/sda3", XBOOTLDR, disk="/dev/sda")]}, None),
        ("pre, a reused home", {"phase": "pre"}, {**GOOD, "nuxosPlan": [*PLAN, part("/dev/nvme0n1p7", LINUX, "/home")]}, "/dev/nvme0n1p7 as /home"),
        ("pre, half of a RAID", {"phase": "pre"}, {**GOOD, "nuxosPlan": [{**p, "disk": "/dev/raid-half"} for p in WINDOWS_DISK + NEW]}, "/dev/raid-half"),
        ("pre, half of a RAID as the other disk", {"phase": "pre"}, {**GOOD, "nuxosPlan": [*PLAN, part("/dev/raid-half", LINUX, disk="/dev/raid-half")]}, None),
        ("pre, a disk just too small", {"phase": "pre"}, erase("/dev/too-small"), "/dev/too-small is too small: it has 29.9 GiB, and NuxOS needs a disk of at least 30 GiB"),
        ("pre, a disk just large enough", {"phase": "pre"}, erase("/dev/just-enough"), None),
        ("pre, a small disk that isn't chosen", {"phase": "pre"}, {**GOOD, "nuxosPlan": [*PLAN, part("/dev/too-small1", LINUX, disk="/dev/too-small")]}, None),
        ("pre, no plan", {"phase": "pre"}, {**GOOD, "nuxosPlan": None}, "Partitions page"),
        ("pre, two ESPs at /efi", {"phase": "pre"}, {**GOOD, "nuxosPlan": moved_esp(*WINDOWS_DISK)}, "Partitions page"),
        ("pre, the other disk's ESP", {"phase": "pre"}, {**GOOD, "nuxosPlan": moved_esp(part("/dev/nvme0n1p1", ESP))}, "Choose /dev/nvme0n1p1"),
        ("pre, no ESP on this disk", {"phase": "pre"}, {**GOOD, "nuxosPlan": moved_esp(part("/dev/nvme0n1p2", WINDOWS))}, "/dev/nvme0n1 has none"),
    ]
    failed = 0
    for name, config, gs, want in cases:
        got = result(module_dir, config, gs)
        ok = got is None if want is None else (got is not None and want in got[1])
        print(f"{'ok  ' if ok else 'FAIL'} {name}: {got}")
        failed += not ok
        if got and "obscured" in got[1]:
            print(f"FAIL {name}: passphrase in the message")
            failed += 1
    # Half of a RAID that also needs an ESP and has an old XBOOTLDR: the advice for those would change it.
    half = [{**p, "disk": "/dev/raid-half"} for p in (*NEW, part("/dev/raid-half7", XBOOTLDR))]
    got = result(module_dir, {"phase": "pre"}, {**GOOD, "nuxosPlan": [*half, part("/dev/sda1", ESP, "/efi", "/dev/sda")]})
    ok = got is not None and re.search(r"/dev/raid-half\b", got[1]) and not re.search(r"GParted|sudo|/dev/raid-half7|/dev/sda| --?\w", got[1])
    print(f"{'ok  ' if ok else 'FAIL'} pre, half of a RAID with other problems: {got}")
    failed += not ok
    # The connection an NVIDIA card needs, with real servers: one that answers, one that accepts
    # a connection and then stays silent, and a name that doesn't exist.
    web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), type("Quiet", (http.server.SimpleHTTPRequestHandler,), {"log_message": lambda *a: None}))
    threading.Thread(target=web.serve_forever, daemon=True).start()
    hanging = socket.create_server(("127.0.0.1", 0))
    up, missing = f"http://127.0.0.1:{web.server_port}/", f"http://127.0.0.1:{web.server_port}/missing"
    hangs, unknown = f"http://127.0.0.1:{hanging.getsockname()[1]}/", "http://nowhere.invalid/"
    rtx, pascal, kepler, radeon, sound = ("10de", "2503", "0300"), ("10de", "1b80", "0300"), ("10de", "1004", "0300"), ("1002", "7590", "0300"), ("10de", "228e", "0403")
    for name, gpu, (cache, current, legacy), want in [
            ("NVIDIA, all answer", rtx, ([up], [up], [up]), None),
            ("NVIDIA, the second address answers", rtx, ([up], [unknown, up], [up]), None),
            ("NVIDIA, no network", rtx, ([unknown], [unknown, unknown], [unknown]), "no answer from nowhere.invalid or nowhere.invalid"),
            ("NVIDIA, one server hangs", rtx, ([up], [hangs], [up]), "Connect to the internet"),
            ("NVIDIA, the driver is gone", rtx, ([up], [missing], [up]), "Connect to the internet"),
            ("NVIDIA, only the other cards' driver is gone", rtx, ([up], [up], [missing]), None),
            ("an old NVIDIA card, its driver is gone", pascal, ([up], [up], [missing]), "Connect to the internet"),
            ("an old NVIDIA card, only the other cards' driver is gone", pascal, ([up], [missing], [up]), None),
            ("a card for nouveau, no network", kepler, ([unknown], [hangs], [hangs]), None),
            ("an AMD card, no network", radeon, ([unknown], [hangs], [hangs]), None),
            ("NVIDIA's sound function alone, no network", sound, ([unknown], [hangs], [hangs]), None)]:
        needs = {"cache": cache, "current": current, "legacy_580": legacy}
        t0 = time.monotonic()
        got = result(module_dir, {"phase": "pre", "nvidiaNeeds": needs}, GOOD, gpu, ANSWER_WITHIN=2, CERTIFICATES=__file__)  # curl wants a file, though HTTP has no certificates
        took = time.monotonic() - t0
        ok = (got is None if want is None else got is not None and want in got[1] and "Nothing has been written" in got[1]) and took < 4
        print(f"{'ok  ' if ok else 'FAIL'} {name}: {took:.1f} s, {got}")
        failed += not ok
    # Free memory at each limit, on machines that differ in nothing else.
    needs = {"cache": [up], "current": [up], "legacy_580": [up]}
    for name, gpu, free, refused in [
            ("legacy driver, just enough", pascal, 2100, False),
            ("legacy driver, just too little", pascal, 2099, True),
            ("current driver, just enough", rtx, 1900, False),
            ("current driver, just too little", rtx, 1899, True),
            ("no driver to download, just enough", radeon, 1750, False),
            ("no driver to download, just too little", radeon, 1749, True)]:
        got = result(module_dir, {"phase": "pre", "nvidiaNeeds": needs}, GOOD, gpu, free, CERTIFICATES=__file__)
        ok = (got is not None) == refused
        print(f"{'ok  ' if ok else 'FAIL'} memory, {name}: {got}")
        failed += not ok
    # What check_esp finds on the mounted partition. The loaders stand for real ones, with what
    # tells them apart: checked with Windows 11 25H2, Fedora's shim 15.8, GRUB 2.14 and Limine 12.
    mod = load(module_dir, {}, {})
    microsoft = "Microsoft Corporation"
    windows, shim, grub = b"MZ1" + microsoft.encode("utf-16-le"), b"MZ2" + microsoft.encode(), b"MZ3 GRUB"
    sdboot = b"MZ4#### LoaderInfo: systemd-boot 262.2 ####"
    for name, files, want in [
            ("Windows", {"EFI/Microsoft/Boot/bootmgfw.efi": windows, "EFI/Boot/bootx64.efi": windows}, None),
            ("Windows, whose copies differ", {"EFI/Microsoft/Boot/bootmgfw.efi": windows + b"new", "EFI/Boot/bootx64.efi": windows}, None),
            ("only a Windows stick's loader", {"EFI/BOOT/BOOTX64.EFI": windows}, "only as EFI/BOOT"),
            ("NuxOS's own boot loader", {"EFI/systemd/systemd-bootx64.efi": sdboot, "EFI/BOOT/BOOTX64.EFI": sdboot, "loader/loader.conf": b"", "loader/random-seed": b""}, None),
            ("an older systemd-boot", {"EFI/systemd/systemd-bootx64.efi": sdboot, "EFI/BOOT/BOOTX64.EFI": sdboot + b"old"}, None),
            ("a distribution with shim", {"EFI/BOOT/BOOTX64.EFI": shim, "EFI/BOOT/fbx64.efi": b"MZ5", "EFI/fedora/shimx64.efi": shim, "EFI/fedora/grubx64.efi": grub}, None),
            ("a distribution's own directory only", {"EFI/ubuntu/shimx64.efi": shim}, None),
            ("shim only as the fallback, beside Windows", {"EFI/Microsoft/Boot/bootmgfw.efi": windows, "EFI/BOOT/BOOTX64.EFI": shim, "EFI/BOOT/grubx64.efi": grub}, "only as EFI/BOOT"),
            ("GRUB or Limine only as the fallback", {"EFI/BOOT/BOOTX64.EFI": grub}, "only as EFI/BOOT"),
            ("a backup beside the fallback", {"EFI/BOOT/BOOTX64.EFI": grub, "EFI/BOOT/BOOTX64.bak": grub}, "only as EFI/BOOT"),
            ("a backup in a directory of its own", {"EFI/BOOT/BOOTX64.EFI": grub, "backup/BOOTX64.BAK": grub}, "only as EFI/BOOT"),
            ("a backup under EFI", {"EFI/BOOT/BOOTX64.EFI": grub, "EFI/backup/BOOTX64.EFI.old": grub}, "only as EFI/BOOT"),
            ("a distribution without a boot loader there", {"EFI/Linux/arch.efi": b"", "loader/entries/arch.conf": b""}, None),
            ("NixOS kernels", {"EFI/nixos/abc-linux-bzImage.efi": b""}, "another NixOS"),
            ("NixOS entries", {"loader/entries/nixos-generation-3.conf": b""}, "another NixOS")]:
        with tempfile.TemporaryDirectory() as esp:
            for path, content in files.items():
                os.makedirs(os.path.dirname(f"{esp}/{path}"), exist_ok=True)
                with open(f"{esp}/{path}", "wb") as f:
                    f.write(content)
            got = mod.esp_problems("/dev/x", esp)
        ok = not got if want is None else len(got) == 1 and want in got[0]
        print(f"{'ok  ' if ok else 'FAIL'} ESP with {name}: {got}")
        failed += not ok
    with open(cases_file) as f:
        identity = json.load(f)
    for key, marker in (("hostname", "computer name"), ("fullname", "colon"), ("username", "dollar")):
        for case in identity[key]:
            got = result(module_dir, {"phase": "pre"}, {**GOOD, key: case["value"]})
            ok = got is None if case["nixos"] else got is not None and marker in got[1]
            print(f"{'ok  ' if ok else 'FAIL'} {key} {case['value']!r}: nixos {case['nixos']}, pre-check {got}")
            failed += not ok
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
