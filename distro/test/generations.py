# A machine last updated 40 days ago, after 12 systems, meets the weekly cleaning.
import re

machine.wait_for_unit("multi-user.target")
farm = machine.succeed("ls -d /nix/store/*-systems").strip()
systems = {n: machine.succeed(f"readlink {farm}/{n}").strip() for n in range(1, 13)}
PROFILES = {"system": "/nix/var/nix/profiles/system", "tester": "/home/tester/.local/state/nix/profiles/profile"}


def exists(path):
    return machine.execute(f"test -e {path}")[0] == 0


def generations(profile):
    out = machine.succeed(f"ls {profile}-*-link")
    return sorted(int(n) for n in re.findall(r"-(\d+)-link", out))


def menu():
    """The systems the boot menu starts, oldest first."""
    entries = machine.succeed("cat /boot/loader/entries/nixos-*.conf")
    return sorted(re.findall(r"init=(\S+)/init", entries), key=list(systems.values()).index)


# The VM's disk comes with a generation of its own, which would shift the numbers.
machine.succeed(f"rm {PROFILES['system']}*; install -d -o tester {PROFILES['tester'].rsplit('/', 1)[0]}")
for n in systems:
    # The user's generations hold small files, each distinct, as `nix profile` installs would.
    machine.succeed(
        f"nix-env -p {PROFILES['system']} --set {systems[n]}",
        f"su tester -c 'echo {n} >/tmp/pkg-{n}; nix-env -p {PROFILES['tester']} --set $(nix store add /tmp/pkg-{n})'")
    for profile in PROFILES.values():
        machine.succeed(f"touch -h -d '{100 - 5 * n} days ago' {profile}-{n}-link")
packages = {n: machine.succeed(f"readlink {PROFILES['tester']}-{n}-link").strip() for n in systems}
# A build result and a direnv shell, as old as the rest.
kept = {}
for link in ("/home/tester/result", "/home/tester/project/.direnv/flake-profile"):
    kept[link] = machine.succeed(
        f"mkdir -p $(dirname {link}); echo {link} >/tmp/kept; p=$(nix store add /tmp/kept); "
        f"nix-store --realise --add-root {link} $p >/dev/null; touch -h -d '40 days ago' {link}; echo $p").strip()
# As after a power cut or a full disk, while NixOS wrote the menu.
machine.succeed(f"touch /boot/loader/loader.tmp; {systems[12]}/bin/switch-to-configuration boot >&2")

with subtest("The boot menu offers the last 10 systems"):
    assert menu() == [systems[n] for n in range(3, 13)], menu()

with subtest("Cleaning runs by itself within 8 days"):
    machine.succeed("date -s '+8 days'")
    machine.wait_until_fails(f"test -e {systems[1]}", timeout=60)
    machine.wait_until_succeeds("systemctl show -P SubState nh-clean.service | grep -x dead", timeout=60)

with subtest("Every system on the boot menu still exists"):
    missing = [s for s in menu() if not exists(f"{s}/init")]
    assert len(menu()) == 10 and not missing, f"{len(menu())} entries; missing {missing}"

with subtest("Older systems, and older generations of a user's profile, are gone"):
    for profile in PROFILES.values():
        assert generations(profile) == list(range(3, 13)), (profile, generations(profile))
    left = [p for p in (systems[1], systems[2], packages[1], packages[2]) if exists(p)]
    assert not left, f"still in the store: {left}"
    assert all(exists(packages[n]) for n in range(3, 13))

with subtest("Build results and direnv shells stay"):
    for link, path in kept.items():
        assert exists(path) and exists(link), link

with subtest("The oldest system on the menu boots"):
    oldest = machine.succeed(f"grep -l {systems[3]}/init /boot/loader/entries/nixos-*.conf").strip().rsplit("/", 1)[1]
    machine.succeed(f"bootctl set-oneshot {oldest}")
    machine.shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")
    booted = machine.succeed("readlink -f /run/booted-system").strip()
    assert booted == systems[3], booted
