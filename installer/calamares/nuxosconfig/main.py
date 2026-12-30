"""nuxosconfig: write the NuxOS host flake to the target's /etc/nixos, and set its time zone.

Runs after mounting and before the stock nixos job. Copies the ISO's
host flake (host/default.nix), and fills in the values of the `let` block in its
configuration.nix from the wizard, and the lines for the swap file and an NVIDIA card. The
nixos job then runs
nixos-generate-config, which writes hardware-configuration.nix and leaves an existing
configuration.nix alone, and installs `/etc/nixos#nuxos`.

No password reaches these files. The template sets none, and the users job writes the
hash to the target's /etc/shadow after nixos-install; with users.mutableUsers true, NixOS
keeps it.
"""
import math
import os
import re
import shutil
import subprocess
import tempfile

import libcalamares

SYS, MEMINFO = "/sys", "/proc/meminfo"


def pretty_name():
    return "Writing the NuxOS configuration"


def nix_string(value):
    """A Nix double-quoted string literal whose value is exactly `value`."""
    out = value.replace("\\", "\\\\").replace('"', '\\"').replace("${", "\\${")
    return '"' + out.replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t") + '"'


def render(template, values):
    """Set each `key = "...";` line of the template to values[key]."""
    for key, value in values.items():
        line = re.compile(r'^(\s*' + re.escape(key) + r'\s*=\s*)"(?:[^"\\]|\\.)*"(\s*;)', re.M)
        template, n = line.subn(lambda m: m.group(1) + nix_string(value) + m.group(2), template)
        if n != 1:
            raise ValueError(f'the template has {n} lines of the form {key} = "...";, expected 1')
    return template


def wizard_values(gs):
    """The template values the wizard chose. Unset ones keep the template's default."""
    username = gs.value("username")
    if not username:
        raise ValueError("no user name was set on the Users page")
    values = {"userName": username, "fullName": gs.value("fullname") or username}
    if gs.value("hostname"):
        values["hostName"] = gs.value("hostname")
    # Entries read "de_DE.UTF-8/UTF-8". The locale page sets every LC_* to the one formats
    # locale ("numbers and dates") it shows.
    locale_conf = gs.value("localeConf") or {}
    if locale_conf.get("LANG"):
        values["locale"] = locale_conf["LANG"].split("/")[0]
    if locale_conf.get("LC_TIME"):
        values["formatsLocale"] = locale_conf["LC_TIME"].split("/")[0]
    layout, variant = gs.value("keyboardLayout"), gs.value("keyboardVariant") or ""
    # A layout without Latin letters comes with a second one that has them, and a shortcut to
    # switch. The Latin one goes first, as in the live session: it is the one active at the
    # disk-unlock prompt, where the passphrase typed in the wizard must be typed again.
    if layout and gs.value("keyboardAdditionalLayout"):
        layout = gs.value("keyboardAdditionalLayout") + "," + layout
        variant = (gs.value("keyboardAdditionalVariant") or "") + "," + variant
        values["keyboardOptions"] = gs.value("keyboardGroupSwitcher") or "grp:alt_shift_toggle"
    if layout:
        values["keyboardLayout"], values["keyboardVariant"] = layout, variant
    return values


def read(*path):
    """A sysfs file's text, or "" if this machine has no such file."""
    try:
        with open(os.path.join(SYS, *path)) as f:
            return f.read().strip()
    except OSError:
        return ""


def nvidia_settings(driver):
    """The configuration.nix lines for this machine's NVIDIA card and the driver that
    nuxoscheck@pre chose for it. NuxOS's nvidia.nix adds the rest."""
    if driver == "nouveau":
        return ["# This computer's NVIDIA card runs on nouveau, the basic driver that comes with Linux. NuxOS's README",
                '# has the lines for NVIDIA\'s own, under "NVIDIA cards".']
    if not driver:
        return []
    pci = "bus/pci/devices"
    gpus = {a: read(pci, a, "vendor") for a in sorted(os.listdir(os.path.join(SYS, pci)))
            if read(pci, a, "class").startswith("0x03")}
    cards = [a for a in gpus if gpus[a] == "0x10de"]
    lines = ['services.xserver.videoDrivers = [ "nvidia" ]; # Wayland too, despite the name']
    # A laptop's own two GPUs. Not a desktop's: powering its card down when idle would leave a
    # monitor plugged in later undetected.
    laptop = read("class/dmi/id/chassis_type") in ("8", "9", "10", "14", "31", "32")
    external = any(read(pci, a, "removable") == "removable" for a in gpus)
    others = {a: {"0x8086": "intelBusId", "0x1002": "amdgpuBusId"}.get(v) for a, v in gpus.items() if a not in cards}
    if laptop and not external and len(cards) == len(others) == 1 and all(others.values()):
        for address, option in [*((a, "nvidiaBusId") for a in cards), *others.items()]:
            # sysfs has domain:bus:device.function in hex, NixOS wants decimal.
            domain, bus, device, function = (int(n, 16) for n in re.split("[:.]", address))
            lines.append(f'hardware.nvidia.prime.{option} = "PCI:{bus}@{domain}:{device}:{function}";')
    return ["# For the NVIDIA card found at install. NuxOS's README says what to change with the card.", *lines]


def make_swap(root, gib):
    # mkswap --file preallocates on ext4. It can leave a full-sized file without a swap
    # header on failure, and NixOS checks only the size, so publish it only on success.
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        path = f"{tmp}/swapfile"
        subprocess.run([libcalamares.job.configuration["mkswap"], "--file", "--size", f"{gib}GiB", path], check=True)
        os.rename(path, f"{root}/swapfile")


def swap_settings(root):
    """The configuration.nix lines for a swap file as big as the memory, which hibernation needs.
    No lines if less than the 30 GiB that NuxOS asks for would remain. NuxOS's swap.nix then turns
    hibernation off."""
    with open(MEMINFO) as f:
        gib = math.ceil(int(re.search(r"^MemTotal:\s*(\d+) kB", f.read(), re.M)[1]) / 2**20)
    if shutil.disk_usage(root).free < (30 + gib) * 2**30:
        return []
    # Otherwise the first boot writes the whole file before swap.target, even with nofail.
    try:
        make_swap(root, gib)
    except (OSError, subprocess.CalledProcessError) as e:
        libcalamares.utils.warning(f"Installing without disk swap or hibernation: {e}")
        return []
    return ["# Swap on disk, which is also where hibernation saves the memory. The size is in MiB.",
            f'swapDevices = [ {{ device = "/swapfile"; size = {gib} * 1024; options = [ "nofail" ]; }} ];']


def append(config, lines):
    """Add lines at the end of the module's attribute set."""
    body, brace, rest = config.rpartition("}")
    if not brace or rest.strip():
        raise ValueError("the template doesn't end with }")
    return body + "".join(f"\n  {line}" for line in lines) + "\n}\n" if lines else config


def run():
    gs = libcalamares.globalstorage
    host_flake = libcalamares.job.configuration["hostFlake"]
    root = gs.value("rootMountPoint")
    if not root:
        return ("NuxOS installer misconfigured", "rootMountPoint is not set; the mount job did not run.")
    with open(os.path.join(host_flake, "configuration.nix")) as f:
        template = f.read()
    try:
        config = append(render(template, wizard_values(gs)), swap_settings(root) + nvidia_settings(gs.value("nuxosNvidiaDriver")))
    except ValueError as e:
        return ("Could not write the NuxOS configuration", str(e))
    # Asked here instead of written into this job's settings, which would then change with every commit,
    # and the VM tests would take each commit for another installer. An ISO can have none.
    revision = subprocess.getoutput("nixos-version --configuration-revision")
    if re.fullmatch("[0-9a-f]{40}(-dirty)?", revision):
        config = f"# Written by NuxOS's installer at {revision}.\n" + config

    etc = os.path.join(root, "etc/nixos")
    os.makedirs(etc, mode=0o755, exist_ok=True)
    for name in os.listdir(host_flake):
        shutil.copyfile(os.path.join(host_flake, name), os.path.join(etc, name))
        os.chmod(os.path.join(etc, name), 0o644)
    with open(os.path.join(etc, "configuration.nix"), "w") as f:
        f.write(config)
    if gs.value("locationRegion") and gs.value("locationZone"):
        # As timedatectl does it. The link leads nowhere until nixos-install makes /etc/zoneinfo.
        os.symlink(f"/etc/zoneinfo/{gs.value('locationRegion')}/{gs.value('locationZone')}", os.path.join(root, "etc/localtime"))
    libcalamares.utils.debug(f"nuxosconfig: wrote {etc}")
    return None
