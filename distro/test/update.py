# Suite for `nuxos update` (test/update.nix).
import contextlib

HOST = "/etc/nixos"
PROFILE = "/nix/var/nix/profiles/system"
UPDATE = "expect -f /etc/nuxos-test/update.exp nuxos-test"
machine.wait_for_unit("multi-user.target")
SYSTEMS = {n: machine.succeed(f"readlink {FARM}/{n}").strip() for n in ("base", "next", "newkernel", "slowswitch", "badswitch")}


def write(path, text):
    machine.succeed(f"mkdir -p $(dirname {path}); cat >{path} <<'END'\n{text}\nEND")


def publish(system):
    """Release a NuxOS whose system is SYSTEM, one of SYSTEMS or a Nix expression."""
    if system in SYSTEMS:
        path = SYSTEMS[system]
        system = f'builtins.appendContext "{path}" {{ "{path}".path = true; }}'
    write("/srv/work/flake.nix", f"{{ outputs = _: {{ system = {system}; }}; }}")
    machine.succeed("cd /srv/work && git add -A && git commit -qm release --allow-empty && git push -q ../nuxos.git main:release")


def build(script):
    return f'derivation {{ name = "system"; system = "x86_64-linux"; builder = "/bin/sh"; args = [ "-c" "{script}" ]; }}'


def state():
    """The running system, the installed one and the locked revision."""
    return (machine.succeed("readlink -f /run/current-system").strip(), machine.succeed(f"readlink -f {PROFILE}").strip(),
            machine.succeed(f"jq -r .nodes.nuxos.locked.rev {HOST}/flake.lock").strip())


def updated_to(system):
    assert state() == (SYSTEMS[system], SYSTEMS[system], released()), (system, state(), released())


def released():
    return machine.succeed("git -C /srv/work rev-parse HEAD").strip()


def update(cwd="/"):
    """Run it as an ordinary user. Returns its status and its results, which come last."""
    status, out = machine.execute(f"su - tester -c 'cd {cwd} && {UPDATE}'")
    print(f"UPDATE exit={status}\n{out}")
    assert out.count("password for") == 1, "asked for the password more than once, or never"
    return status, out.replace("\r", "").strip().rsplit("\n\n", 1)[1].split("\n")


@contextlib.contextmanager
def nothing_changes():
    before = state()
    yield
    assert state() == before, f"{before} became {state()}"


machine.succeed("git config --system user.name t; git config --system user.email t@t; git config --system init.defaultBranch main; "
                "git config --system safe.directory /srv/nuxos.git; "
                "git init -q /srv/work; git init -q --bare /srv/nuxos.git; git -C /srv/work remote add origin ../nuxos.git")
publish("base")
write(f"{HOST}/flake.nix", """{
  inputs.nuxos.url = "git://localhost/nuxos.git?ref=release";
  outputs = { nuxos, ... }: { nixosConfigurations.nuxos.config.system.build.toplevel = nuxos.system; };
}""")
machine.wait_for_open_port(9418)
machine.succeed(f"nix flake lock {HOST}; nix-env -p {PROFILE} --set {SYSTEMS['base']}")

# A runtime and an app from a local Flatpak repository, installed for the system and the user.
write("/srv/apps/runtime/metadata", "[Runtime]\nname=org.test.Platform\nruntime=org.test.Platform/x86_64/1\nsdk=org.test.Platform/x86_64/1")
write("/srv/apps/app/metadata", "[Application]\nname=org.test.App\nruntime=org.test.Platform/x86_64/1\nsdk=org.test.Platform/x86_64/1\ncommand=true")
machine.succeed("cd /srv/apps; mkdir -p runtime/files runtime/usr app/files app/export; "
                "flatpak build-export --runtime --no-update-summary /srv/flatpaks runtime 1")


def publish_app():
    machine.succeed("cd /srv/apps; date +%N >app/files/version; flatpak build-export /srv/flatpaks app 1")


def apps_current():
    """Whether the system's app and the user's are the released version."""
    return [machine.execute(f"cmp /srv/apps/app/files/version {path}/app/org.test.App/current/active/files/version")[0] == 0
            for path in ("/var/lib/flatpak", "/home/tester/.local/share/flatpak")]


publish_app()
install = "flatpak remote-add {0} --no-gpg-verify test file:///srv/flatpaks && flatpak install {0} -y --noninteractive test org.test.App"
machine.succeed(install.format("--system"), f"su - tester -c '{install.format('--user')}'")


def firmware():
    return machine.succeed("fwupdmgr get-devices --json </dev/null | jq -r '.Devices[] | select(.Plugin == \"test\").Version'").strip()


def answer(*answers):
    """The exit status, the firmware then, and how often fwupdmgr asked."""
    status, out = machine.execute(f"su - tester -c '{UPDATE} {' '.join(f'\"{a}\"' for a in answers)}' 2>&1")
    machine.wait_until_fails("pgrep fwupdmgr", timeout=30)
    print(f"FIRMWARE answers={answers} exit={status} firmware={firmware()}\n{out}")
    assert out.count("Look at it now?") == 1, "asked more than once, or never"
    return status, firmware(), out.count("Perform operation?") + out.count("or N:")


# First, because the webcam then has the newest firmware, and no later update may mention any.
with subtest("Firmware is installed only after a typed y"), nothing_changes():
    for command in "nuxos update </dev/null", "script -qec 'nuxos update | cat' /dev/null </dev/null":
        status, out = machine.execute(f"timeout 60 {command} 2>&1")
        assert status == 0 and "Flatpak apps:" in out and "firmware" not in out and firmware() == "1.2.2", out
    machine.succeed("systemctl stop git-daemon")
    status, out = update()
    assert status == 1 and "firmware" not in out[-1] and firmware() == "1.2.2", out
    machine.succeed("systemctl start git-daemon")
    machine.wait_for_open_port(9418)
    # To fwupdmgr itself, Enter, Ctrl+D, a closed terminal and an earlier y would mean yes to its question.
    assert answer("") == answer("n") == (0, "1.2.2", 0)
    for answers in ("y", "n"), ("y", r"\x04"), ("y", "close"), (r"y\ry", "n"):
        assert answer(*answers) == (0, "1.2.2", 1), answers
    assert answer("y", "", "n") == (0, "1.2.2", 2)
    assert answer("y", r"\x03") == (130, "1.2.2", 1)
    machine.succeed("fwupdmgr modify-config test WriteSupported false </dev/null")
    assert answer("y", "y") == (1, "1.2.2", 1)
    machine.succeed("fwupdmgr modify-config test WriteSupported true </dev/null")
    assert answer("y", "y") == (0, "1.2.4", 1)

with subtest("Nothing to update"), nothing_changes():
    assert update() == (0, ["System: already up to date.", "Flatpak apps: up to date."])

with subtest("An update, from a directory with a flake of its own"):
    publish("next")
    publish_app()
    write("/home/tester/project/flake.nix", '{ outputs = _: throw "the wrong flake"; }')
    status, out = update("/home/tester/project")
    assert status == 0 and out == ["System: updated. Packages changed, listed above: 1.", "Flatpak apps: up to date."], out
    updated_to("next")
    assert apps_current() == [True, True], apps_current()

with subtest("The new version doesn't build, and Flatpak apps still update"), nothing_changes():
    publish(build("echo broken >&2; exit 1"))
    publish_app()
    status, out = update()
    assert status == 1 and "could not be built. Nothing changed." in out[0] and out[1] == "Flatpak apps: up to date."
    assert apps_current() == [True, True], apps_current()

with subtest("A new kernel, while Flatpak apps can't update"):
    publish("newkernel")
    publish_app()
    machine.succeed("mv /srv/flatpaks /srv/gone")
    status, out = update()
    machine.succeed("mv /srv/gone /srv/flatpaks")
    assert status == 1 and "System: updated." in out[0] and "Flatpak apps: not all updated." in out[1]
    assert out[2] == "Restart to use the new kernel."
    updated_to("newkernel")

with subtest("Offline, with everything cached"), nothing_changes():
    machine.succeed("systemctl stop git-daemon")
    # Nix itself takes the cached version for the latest and reports success.
    machine.succeed(f"nix flake update --flake {HOST} --output-lock-file /tmp/lock")
    status, out = update()
    assert status == 1 and "could not be downloaded. Nothing changed." in out[0]
    machine.succeed("systemctl start git-daemon")
    machine.wait_for_open_port(9418)

with subtest("Someone edits the lock during the build"):
    coreutils = machine.succeed("dirname $(dirname $(readlink -f $(command -v sleep)))").strip()
    before = state()
    publish(build(f'${{builtins.appendContext "{coreutils}" {{ "{coreutils}".path = true; }}}}/bin/sleep 7 && : >$out'))
    machine.succeed(f"(su - tester -c '{UPDATE}' >/tmp/out 2>&1 || echo $? >/tmp/status) >&2 &")
    machine.wait_until_succeeds("pgrep -f '[b]in/sleep 7'", timeout=30)
    edited = machine.succeed(f"echo >>{HOST}/flake.lock; sha256sum {HOST}/flake.lock")
    machine.wait_until_succeeds("test -s /tmp/status", timeout=30)
    out = machine.succeed("cat /tmp/status /tmp/out")
    assert out.startswith("1\n") and "was edited meanwhile" in out, out
    assert machine.succeed(f"sha256sum {HOST}/flake.lock") == edited and state() == before

for what, path in (("written", HOST), ("installed", "/nix/var/nix/profiles")):
    with subtest(f"The new version can't be {what}"), nothing_changes():
        publish("next")
        machine.succeed(f"chattr +i {path}")
        status, out = update()
        machine.succeed(f"chattr -i {path}")
        assert status == 1 and f"could not be {what}." in out[0] and "Nothing changed." in out[0], out
        assert machine.succeed(f"ls {HOST}").split() == ["flake.lock", "flake.nix"]

with subtest("Ctrl+C, a closed terminal and a second update can't stop a switch halfway"):
    publish("slowswitch")
    machine.succeed(f"rm /tmp/status; (su - tester -c '{UPDATE}' >/tmp/out 2>&1; echo $? >/tmp/status) >&2 &")
    machine.wait_until_succeeds("test -e /run/switching", timeout=60)
    status, out = machine.execute("nuxos update 2>&1")
    assert status == 1, out
    # What the kernel sends to everything in the terminal's foreground.
    group = machine.succeed("ps -o pgid= -p $(pgrep -o nixos-rebuild)").strip()
    machine.succeed(f"kill -INT -- -{group}; kill -HUP -- -{group}; test ! -e /tmp/status")
    machine.wait_until_succeeds("test -s /tmp/status", timeout=60)
    assert machine.succeed("cat /tmp/status") == "0\n", machine.succeed("cat /tmp/out")
    updated_to("slowswitch")
    publish("newkernel")
    assert update()[0] == 0

with subtest("Switching to a system that builds fails, and the next update takes it back"):
    publish("badswitch")
    status, out = update()
    assert status == 1 and "switching to it failed" in out[0]
    # The next boot and the lock agree on the new one.
    assert state() == (SYSTEMS["newkernel"], SYSTEMS["badswitch"], released()), state()
    publish("newkernel")
    status, out = update()
    assert status == 0 and "listed above: 0." in out[0], out
    updated_to("newkernel")

with subtest("/etc/nixos as root's repository, then as a link into the user's"):
    machine.succeed(f"cd {HOST} && echo '{{ }}' >personal.nix && git init -q && git add . && git commit -qm host")
    publish("base")
    assert update()[0] == 0
    updated_to("base")
    assert machine.succeed(f"git -C {HOST} status --porcelain") == " M flake.lock\n"

    dotfiles = "/home/tester/dotfiles"
    machine.succeed(f"mkdir {dotfiles}; rm -rf {HOST}/.git; mv {HOST} {dotfiles}/nixos; ln -s {dotfiles}/nixos {HOST}; "
                    f"cd {dotfiles} && git init -q && git add . && git commit -qm host && chown -R tester .")
    publish("next")
    assert update()[0] == 0
    updated_to("next")
    assert machine.succeed(f"su - tester -c 'git -C {dotfiles} status --porcelain'") == " M nixos/flake.lock\n"
    assert machine.succeed(f"find {dotfiles} ! -user tester") == ""

with subtest("Anything but `update` prints the usage"), nothing_changes():
    for args in ("", "upgrade", "update now", "--help"):
        status, out = machine.execute(f"su - tester -c 'nuxos {args} 2>&1'")
        assert status == 2 and out.startswith("usage: nuxos update"), (args, status, out)
