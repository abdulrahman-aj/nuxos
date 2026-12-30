"""test_nuxosconfig.py MODULE_DIR HOST_FLAKE: run the nuxosconfig job against a stub
libcalamares and NuxOS's real template (HOST_FLAKE/configuration.nix), then evaluate the
written configuration.nix with nix-instantiate and compare the values with the wizard's."""
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import types

# Characters a Nix string must escape, in the free-text field.
FULL_NAME = 'Zoë "Q" O\'Neil \\ ${builtins.abort "x"} $x \t'
WIZARD = {
    "username": "testu",
    "fullname": FULL_NAME,
    "hostname": "nux-test-pc",
    "locationRegion": "America",
    "locationZone": "Argentina/Buenos_Aires",
    "localeConf": {"LANG": "de_DE.UTF-8/UTF-8", "LC_TIME": "ar_JO.UTF-8/UTF-8"},
    "keyboardLayout": "de",
    "keyboardVariant": "nodeadkeys",
    "luksPassphrase": "Secret-Luks-Pass",
}


# This machine's GPUs, as sysfs shows them: address: (vendor, device, class) and maybe "removable".
RTX_3060, GTX_1080 = ("10de", "2503", "0300"), ("10de", "1b80", "0300")
INTEL, AMD = ("8086", "a7a0", "0300"), ("1002", "1681", "0380")
CURRENT = {"drivers": ["nvidia"]}
INTEL_PRIME = {"nvidiaBusId": "PCI:1@0:0:0", "intelBusId": "PCI:0@0:2:0"}
DESKTOP, LAPTOP = "3", "10"


def card(device, kind="0300"):
    return {"0000:01:00.0": ("10de", device, kind)}


# name: (chassis, GPUs, the NVIDIA settings expected in configuration.nix)
MACHINES = {
    "no NVIDIA": (DESKTOP, {"0000:03:00.0": ("1002", "7590", "0300")}, {}),
    "Kepler, GTX 780": (DESKTOP, card("1004"), {}),
    "Kepler, the last ID": (DESKTOP, card("12ba"), {}),
    "Maxwell, the first ID": (DESKTOP, card("1340"), {}),
    "Maxwell, GTX 970": (DESKTOP, card("13c2"), {}),
    "Pascal, GTX 1080": (DESKTOP, card("1b80"), {}),
    "Volta, TITAN V": (DESKTOP, card("1d81"), {}),
    "Volta, the last ID": (DESKTOP, card("1df6"), {}),
    "Turing, the first ID": (DESKTOP, card("1e02"), CURRENT),
    "Turing, GTX 1660 Ti": (DESKTOP, card("2182"), CURRENT),
    "Ampere, RTX 3060": (DESKTOP, card("2503"), CURRENT),
    "Ada, RTX 4090": (DESKTOP, card("2684"), CURRENT),
    "Blackwell, RTX 5090": (DESKTOP, card("2b85"), CURRENT),
    "newer than the driver": (DESKTOP, card("3fff"), CURRENT),
    "laptop, Intel": (LAPTOP, {"0000:00:02.0": INTEL, **card("25a2", "0302")}, {**CURRENT, "prime": INTEL_PRIME}),
    "laptop, Intel and Pascal": (LAPTOP, {"0000:00:02.0": INTEL, **card("1c8d", "0302")}, {}),
    "laptop, AMD": (LAPTOP, {"10000:01:00.0": RTX_3060, "0000:65:00.0": AMD},
                    {**CURRENT, "prime": {"nvidiaBusId": "PCI:1@65536:0:0", "amdgpuBusId": "PCI:101@0:0:0"}}),
    "laptop, NVIDIA only": (LAPTOP, card("2503"), CURRENT),
    "laptop, Kepler": (LAPTOP, {"0000:00:02.0": INTEL, **card("0fe4", "0302")}, {}),
    "laptop, external card": (LAPTOP, {"0000:00:02.0": INTEL, "0000:3f:00.0": (*RTX_3060, "removable")}, CURRENT),
    "desktop with an integrated GPU": (DESKTOP, {"0000:00:02.0": INTEL, **card("2503")}, CURRENT),
    "two current cards": (DESKTOP, {**card("2503"), "0000:02:00.0": RTX_3060}, CURRENT),
    "an old and a current card": (DESKTOP, {**card("2503"), "0000:02:00.0": GTX_1080}, CURRENT),
    "laptop with two NVIDIA cards": (LAPTOP, {"0000:00:02.0": INTEL, **card("2503"), "0000:02:00.0": RTX_3060}, CURRENT),
}


# What is free on the new root and what Linux counts as memory, in GiB: the swap file's GiB, if any.
SWAP = {(900, 15.4): 16, (900, 62.7): 63, (43, 3.8): 4, (46, 15.4): 16, (45, 15.4): None,
        (27, 3.8): None, (100, 125.6): None}


def sysfs(chassis, gpus):
    root = tempfile.mkdtemp()

    def write(path, text):
        os.makedirs(os.path.dirname(f"{root}/{path}"), exist_ok=True)
        with open(f"{root}/{path}", "w") as f:
            f.write(text + "\n")

    write("class/dmi/id/chassis_type", chassis)
    write("bus/pci/devices/0000:00:00.0/class", "0x060000")
    for address, (vendor, device, kind, *removable) in gpus.items():
        # Each card's sound function is a PCI device too.
        for function, (dev, cls) in {"0": (device, kind), "1": ("22ba", "0403")}.items():
            at = f"bus/pci/devices/{address[:-1]}{function}"
            write(f"{at}/vendor", f"0x{vendor}")
            write(f"{at}/device", f"0x{dev}")
            write(f"{at}/class", f"0x{cls}00")
            if removable:
                write(f"{at}/removable", "removable")
    return root


class GS:
    def __init__(self, values):
        self.values = values

    def value(self, key):
        return self.values.get(key)


def load(module_dir):
    spec = importlib.util.spec_from_file_location(os.path.basename(module_dir), f"{module_dir}/main.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def run_job(module_dir, host_flake, gs, machine=MACHINES["no NVIDIA"], free=900, memory=15.4):
    root = tempfile.mkdtemp()
    warnings = []
    stub = types.ModuleType("libcalamares")
    stub.job = types.SimpleNamespace(configuration={"hostFlake": host_flake})
    stub.utils = types.SimpleNamespace(debug=lambda m: None, warning=warnings.append)
    sys.modules["libcalamares"] = stub
    # nuxoscheck@pre runs first, and chooses the NVIDIA driver.
    check, mod = load(f"{module_dir}/../nuxoscheck"), load(module_dir)
    mod.SYS, mod.MEMINFO = sysfs(*machine[:2]), tempfile.mkstemp()[1]
    check.PCI = f"{mod.SYS}/bus/pci/devices"
    mod.make_swap = lambda root, gib: None  # The sizes here are fictional. The hibernate VM uses a real file.
    mod.subprocess = types.SimpleNamespace(getoutput=lambda command: f"{'1a2b3c4d5e' * 4}-dirty")
    stub.globalstorage = GS({"rootMountPoint": root, "nuxosNvidiaDriver": check.nvidia_driver(), **gs})
    with open(mod.MEMINFO, "w") as f:
        f.write(f"MemTotal:       {int(memory * 2**20)} kB\nMemFree:        1000 kB\n")
    mod.shutil = types.SimpleNamespace(copyfile=shutil.copyfile, disk_usage=lambda path: types.SimpleNamespace(
        free=free * 2**30 if path == root else 0))
    return mod.run(), f"{root}/etc/nixos", warnings


def evaluate(path):
    expr = f"""
      let c = import {path}/configuration.nix {{ pkgs = {{ }}; lib.mkDefault = x: x; }}; user = builtins.head (builtins.attrNames c.users.users);
          u = c.users.users.${{user}};
      in {{ inherit user; full = u.description; host = c.networking.hostName;
           # Password attributes the file sets, other than the "!" lock marker.
           secrets = builtins.filter (a: u ? ${{a}} && u.${{a}} != "!")
             [ "password" "initialPassword" "hashedPassword" "initialHashedPassword" ];
           tz = c ? time; locale = c.i18n.defaultLocale; formats = c.i18n.extraLocaleSettings;
           kb = c.services.xserver.xkb.layout; variant = c.services.xserver.xkb.variant;
           options = c.services.xserver.xkb.options;
           swap = c.swapDevices or [ ];
           nvidia = {{ ${{if c.services.xserver ? videoDrivers then "drivers" else null}} = c.services.xserver.videoDrivers; }}
             // c.hardware.nvidia or {{ }}; }}"""
    out = subprocess.run(["nix-instantiate", "--eval", "--strict", "--json", "--expr", expr],
                         check=True, capture_output=True, text=True).stdout
    return json.loads(out)


def main(module_dir, host_flake):
    failed = 0

    def check(name, ok, detail=""):
        nonlocal failed
        print(f"{'ok  ' if ok else 'FAIL'} {name} {detail}")
        failed += not ok

    got, etc, _ = run_job(module_dir, host_flake, WIZARD)
    check("job succeeds", got is None, got)
    lc = ["LC_ADDRESS", "LC_IDENTIFICATION", "LC_MEASUREMENT", "LC_MONETARY", "LC_NAME",
          "LC_NUMERIC", "LC_PAPER", "LC_TELEPHONE", "LC_TIME"]
    want = {"user": "testu", "full": FULL_NAME, "secrets": [], "host": "nux-test-pc",
            "tz": False, "locale": "de_DE.UTF-8",
            "formats": {k: "ar_JO.UTF-8" for k in lc}, "kb": "de", "variant": "nodeadkeys", "options": ""}
    if got is None:
        values = evaluate(etc)
        for k, v in want.items():
            check(f"value {k}", values.get(k) == v, f"{values.get(k)!r} want {v!r}")
        with open(f"{etc}/configuration.nix") as f:
            check("the installer's revision", f.readline() == f"# Written by NuxOS's installer at {'1a2b3c4d5e' * 4}-dirty.\n")
        zone = os.readlink(f"{etc}/../localtime")
        check("time zone", zone == "/etc/zoneinfo/America/Argentina/Buenos_Aires", zone)
        files = sorted(os.listdir(etc))
        check("files", files == sorted(os.listdir(host_flake)) and "personal.nix" in files, files)
        for f in files:
            mode = os.stat(f"{etc}/{f}").st_mode & 0o777
            check(f"{f} mode", mode == 0o644, oct(mode))
            with open(f"{etc}/{f}") as fh:
                check(f"{f} has no passphrase", "Secret-Luks-Pass" not in fh.read())

    # What Calamares stores for a layout without Latin letters.
    arabic = {"keyboardLayout": "ara", "keyboardVariant": "", "keyboardAdditionalLayout": "us",
              "keyboardAdditionalVariant": "", "keyboardGroupSwitcher": "grp:alt_shift_toggle"}
    for name, extra, want in [
            ("Arabic", {}, ("us,ara", ",", "grp:alt_shift_toggle")),
            ("Arabic with a variant", {"keyboardVariant": "mac"}, ("us,ara", ",mac", "grp:alt_shift_toggle"))]:
        got, etc, _ = run_job(module_dir, host_flake, {**WIZARD, **arabic, **extra})
        values = evaluate(etc)
        have = values["kb"], values["variant"], values["options"]
        check(name, got is None and have == want, f"{have} want {want}")

    for name, machine in MACHINES.items():
        got, etc, _ = run_job(module_dir, host_flake, WIZARD, machine)
        have = evaluate(etc)["nvidia"] if got is None else got
        check(f"GPUs: {name}", have == machine[2], f"{have} want {machine[2]}")

    for (free, memory), gib in SWAP.items():
        got, etc, _ = run_job(module_dir, host_flake, WIZARD, free=free, memory=memory)
        have = evaluate(etc)["swap"] if got is None else got
        want = [{"device": "/swapfile", "size": gib * 1024, "options": ["nofail"]}] if gib else []
        check(f"swap: {free} GiB free, {memory} GiB of memory", have == want, f"{have} want {want}")

    # Unset optional values keep the template's defaults; the result still evaluates.
    minimal = {"username": "testu"}
    got, etc, _ = run_job(module_dir, host_flake, minimal)
    check("minimal wizard", got is None, got)
    if got is None:
        values = evaluate(etc)
        check("minimal keeps defaults", values["user"] == "testu" and values["full"] == "testu", values)

    got, _, _ = run_job(module_dir, host_flake, {k: v for k, v in WIZARD.items() if k != "username"})
    check("no user name fails", got is not None and "user name" in got[1], got)

    # A template without a value the wizard sets fails instead of silently keeping it.
    broken = tempfile.mkdtemp()
    for f in ("flake.nix", "flake.lock"):
        os.symlink(f"{host_flake}/{f}", f"{broken}/{f}")
    with open(f"{host_flake}/configuration.nix") as src, open(f"{broken}/configuration.nix", "w") as dst:
        dst.write("".join(l for l in src if not l.lstrip().startswith("hostName =")))
    got, _, _ = run_job(module_dir, broken, WIZARD)
    check("template without hostName fails", got is not None and "hostName" in got[1], got)

    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
