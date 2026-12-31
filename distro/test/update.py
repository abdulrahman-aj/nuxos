# Suite for the `nuxos` command (test/update.nix).
import contextlib
import json
import os
import time

HOST = "/etc/nixos"
TOPLEVEL = f"$(realpath {HOST})#nixosConfigurations.nuxos.config.system.build.toplevel"
AS_SUDO = "SUDO_UID=$(id -u tester)"  # or Git refuses root a repository in the user's home
PROFILE = "/nix/var/nix/profiles/system"
NUXOS = "expect -f /etc/nuxos-test/update.exp nuxos-test"
machine.wait_for_unit("multi-user.target")
SYSTEMS = {n: machine.succeed(f"readlink {FARM}/{n}").strip() for n in ("base", "next", "newkernel", "slowswitch", "badswitch", "greet")}


def write(path, text):
    machine.succeed(f"mkdir -p $(dirname {path}); cat >{path} <<'END'\n{text}\nEND")


def publish(system, removed="", inputs=""):
    """Release a NuxOS whose system is SYSTEM, one of SYSTEMS or a Nix expression, without the app REMOVED."""
    def stored(name):
        return f'builtins.appendContext "{SYSTEMS[name]}" {{ "{SYSTEMS[name]}".path = true; }}'
    if system in SYSTEMS:
        system = stored(system)
    write("/srv/work/flake.nix", f"""{{ {inputs} outputs = _: {{
        system = {system};
        nixos = import ./nixos.nix {{ lib = import ./lib; removed = "{removed}"; greet = {stored("greet")}; }};
    }}; }}""")
    machine.succeed("cd /srv/work && git add -A && git commit -qm release --allow-empty && git push -q ../nuxos.git main:release")


def build(script):
    return f'derivation {{ name = "system"; system = "x86_64-linux"; builder = "/bin/sh"; args = [ "-c" "{script}" ]; }}'


def state():
    """The running system, the installed one and the locked revision."""
    return (machine.succeed("cat /run/current-system/from").strip(), machine.succeed(f"cat {PROFILE}/from").strip(),
            machine.succeed(f"jq -r .nodes.nuxos.locked.rev {HOST}/flake.lock").strip())


def updated_to(system):
    assert state() == (SYSTEMS[system], SYSTEMS[system], released()), (system, state(), released())
    # The system has the lock it was built from, so a rebuild changes nothing.
    rebuilt = machine.succeed(f"{AS_SUDO} nix build --no-link --print-out-paths {TOPLEVEL}").strip()
    assert rebuilt == running() == machine.succeed(f"readlink -f {PROFILE}").strip(), rebuilt


def running():
    return machine.succeed("readlink -f /run/current-system").strip()


def released():
    return machine.succeed("git -C /srv/work rev-parse HEAD").strip()


def terminal(command, answers="", cwd="/"):
    """Run it as an ordinary user and keep the whole conversation."""
    status, out = machine.execute(f"su - tester -c 'cd {cwd} && {NUXOS} \"{answers}\" {command}'")
    print(f"NUXOS {command} exit={status}\n{out}")
    assert out.count("password for") == 1, "asked for the password more than once, or never"
    return status, out.replace("\r", "")


def nuxos(command, answers="", cwd="/"):
    """Return the status and the results, which come last."""
    status, out = terminal(command, answers, cwd)
    return status, out.strip().rsplit("\n\n", 1)[1].split("\n")


def update(cwd="/"):
    return nuxos("update", cwd=cwd)


def save(texts):
    write("/tmp/new-edits", "\n".join(texts))
    machine.succeed("chown tester /tmp/new-edits; mv /tmp/new-edits /tmp/edits")


def edit(texts, answers="", file=""):
    """Save TEXTS in the editor, one each time it opens, and give ANSWERS to the questions."""
    machine.succeed("rm -f /tmp/editors")
    save(texts)
    status, out = machine.execute(f"su - tester -c '{NUXOS} \"{answers}\" edit {file}'")
    print(f"NUXOS edit exit={status}\n{out}")
    assert machine.succeed("cat /tmp/editors").split() == ["tester"] * len(texts), "not every edit was opened, or not as the user"
    assert out.count("password for") <= len(texts) + answers.count("u"), "asked for the password more than once at a time"
    return status, out.replace("\r", "")


def edit_input(system):
    """Give flake.nix a new input and take it out again. The lock in SYSTEM follows, or a rollback would lose the input."""
    flake = machine.succeed(f"cat {HOST}/flake.nix").replace("\n", " ")
    for text in (flake.replace("{", '{ inputs.other.url = "git://localhost/nuxos.git?ref=release";', 1), flake):
        assert edit([text], file="flake.nix")[0] == 0
        updated_to(system)


def settings(system="/run/current-system"):
    return machine.succeed(f"cat {system}/personal.nix").strip()


def restart(system=None):
    """Into SYSTEM, as if picked in the boot menu, or into the default."""
    system = system or machine.succeed("cat /var/boot-default").strip()
    os.environ["QEMU_KERNEL_PARAMS"] = f"init={system}/init"
    machine.shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_open_port(9418)


@contextlib.contextmanager
def nothing_changes():
    before = state()
    yield
    assert state() == before, f"{before} became {state()}"


machine.succeed("git config --system user.name t; git config --system user.email t@t; git config --system init.defaultBranch main; "
                "git config --system safe.directory /srv/nuxos.git; "
                "git init -q /srv/work; git init -q --bare /srv/nuxos.git; git -C /srv/work remote add origin ../nuxos.git")
machine.succeed(f"cp -rL {FARM}/lib {FARM}/nixos /srv/work; mv /srv/work/nixos /srv/work/nixos.nix; chmod -R u+w /srv/work")
publish("base")
write(f"{HOST}/personal.nix", "{ }")
machine.succeed(f"cat /etc/nuxos-test/flake.nix >{HOST}/flake.nix; cat {FARM}/apps >{HOST}/apps.nix")
machine.wait_for_open_port(9418)
machine.succeed(f"nix flake lock {HOST}; nix-env -p {PROFILE} --set $(nix build --no-link --print-out-paths {TOPLEVEL})",
                f"{PROFILE}/bin/switch-to-configuration switch >&2")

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

# fwupd's fake webcam has firmware 1.2.2, and at first there is a newer one.
with subtest("New firmware is only mentioned"), nothing_changes():
    up_to_date = ["System: already up to date.", "Flatpak apps: up to date."]
    hint = "Firmware updates are available. To install them: fwupdmgr update"
    machine.succeed("systemctl start fwupd")
    assert update() == (0, [*up_to_date, hint])
    # Before any restart of fwupd, which forgets what was installed.
    machine.succeed("fwupdmgr get-devices --json </dev/null | jq -e '.Devices[] | select(.Plugin == \"test\").Version == \"1.2.2\"'")
    machine.succeed("systemctl kill --signal=STOP fwupd")  # it never answers
    start = time.monotonic()
    assert update() == (0, up_to_date)
    assert time.monotonic() - start < 120, "waited too long for fwupd"  # fwupdmgr itself gives up after 200 s
    # The same firmware, needing a step by hand. A mount, because an update puts back what's in /etc.
    machine.succeed("xml=$(sed -n 's|^MetadataURI=file://||p' /etc/fwupd/remotes.d/fwupd-tests.conf); "
                    "sed 's|</provides>|&<requires><client>update-action</client></requires>|' $xml >/srv/firmware.xml; "
                    "mount --bind /srv/firmware.xml $xml; systemctl restart fwupd")
    machine.fail("fwupdmgr get-updates </dev/null")  # without a terminal it isn't listed
    assert update() == (0, [*up_to_date, hint])
    # From here on there is none, so every later update must stay silent about it.
    machine.succeed("echo '<components/>' >/srv/firmware.xml; systemctl restart fwupd")

with subtest("Nothing to update"), nothing_changes():
    assert update() == (0, ["System: already up to date.", "Flatpak apps: up to date."])

with subtest("Nothing to update, and the programs are old, by a clock that a time server has set"):
    machine.succeed("git config --system --add safe.directory /srv/nixpkgs/.git; "
                    "git init -q /srv/nixpkgs; cd /srv/nixpkgs; GIT_COMMITTER_DATE=$(date -d '50 days ago' +%s) git commit -qm old --allow-empty")
    publish("base", inputs='inputs.nixpkgs = { url = "git://localhost/nixpkgs"; flake = false; };')
    assert update()[0] == 0
    assert update() == (0, ["System: already up to date.", "Flatpak apps: up to date."])
    machine.succeed("ntptime -s 0 -m 0")
    status, out = update()
    assert status == 0 and "no program updates for 50 days" in out[1] and len(out) == 3, out

with subtest("The switch restarts Wi-Fi before the Flatpak update"):
    # The repository is reachable at this address only while the Wi-Fi connection is up.
    write("/tmp/ap.conf", "interface=wlan0\nssid=test\nchannel=6")
    machine.succeed("systemd-run --unit=ap hostapd /tmp/ap.conf", "systemd-run --unit=repo darkhttpd /srv/flatpaks",
                    "nmcli con add type wifi ifname wlan1 con-name test ssid test ipv4.method manual ipv4.addresses 192.0.2.1/24 "
                    "ipv4.gateway 192.0.2.254 ipv4.dns 192.0.2.1 ipv6.method disabled")
    machine.wait_until_succeeds("curl -fsS http://192.0.2.1/summary >/dev/null", timeout=60)
    # A container bridge can keep NetworkManager "connected (local only)" while Wi-Fi is down.
    machine.succeed("systemd-run --unit=dns dnsmasq -k -R --bind-interfaces -a 192.0.2.1 -A /repo.test/192.0.2.1",
                    "ip link add br0 type bridge; ip link add dummy0 type dummy; ip link set dummy0 master br0 up",
                    "ip address add 172.17.0.1/16 dev br0; ip link set br0 up",
                    "flatpak remote-modify --system --url=http://repo.test test",
                    "echo wpa_supplicant.service >/run/nixos/restart-list")
    publish("base")
    publish_app()
    status, out = update()
    assert status == 0, out
    assert apps_current() == [True, True], apps_current()
    machine.succeed("flatpak remote-modify --system --url=file:///srv/flatpaks test", "nmcli con delete test",
                    "systemctl stop ap repo dns", "ip link del dummy0; ip link del br0")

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
    publish(build(f'${{builtins.appendContext "{coreutils}" {{ "{coreutils}".path = true; }}}}/bin/sleep infinity; : >$out'))
    machine.succeed(f"(su - tester -c '{NUXOS} \"\" update' >/tmp/out 2>&1 || echo $? >/tmp/status) >&2 &")
    machine.wait_until_succeeds(f"pgrep -xf '{coreutils}/bin/sleep infinity'", timeout=30)
    edited = machine.succeed(f"echo >>{HOST}/flake.lock; sha256sum {HOST}/flake.lock")
    machine.succeed(f"pkill -xf '{coreutils}/bin/sleep infinity'")  # only now the build goes on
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
        assert machine.succeed(f"ls {HOST}").split() == ["apps.nix", "flake.lock", "flake.nix", "personal.nix"]

with subtest("Ctrl+C, a closed terminal and a second update can't stop a switch halfway"):
    # Nor does an open editor hold up the update.
    machine.succeed(f"(su - tester -c '{NUXOS} \"\" edit' >/tmp/edit-out 2>&1; echo $? >/tmp/edit-status) >&2 &")
    machine.wait_until_succeeds("test -e /tmp/editors", timeout=60)
    publish("slowswitch")
    machine.succeed(f"rm /tmp/status; (su - tester -c '{NUXOS} \"\" update' >/tmp/out 2>&1; echo $? >/tmp/status) >&2 &")
    machine.wait_until_succeeds("test -e /run/switching", timeout=60)
    status, out = machine.execute("nuxos update 2>&1")
    assert status == 1, out
    # What the kernel sends to everything in the terminal's foreground.
    group = machine.succeed("ps -o pgid= -p $(pgrep -o nixos-rebuild)").strip()
    # Saving the edit now applies it only after the update.
    installed = machine.succeed(f"readlink -f {PROFILE}")
    save(["{ } # waits"])
    machine.wait_until_succeeds("grep 'this waits for it' /tmp/edit-out", timeout=60)
    time.sleep(5)  # building it takes less than 2 seconds
    assert machine.succeed(f"readlink -f {PROFILE}") == installed, "two rebuilds at once"
    machine.succeed(f"kill -INT -- -{group}; kill -HUP -- -{group}; test ! -e /tmp/status; test ! -e /tmp/edit-status; touch /run/go-on")
    machine.wait_until_succeeds("test -s /tmp/status && test -s /tmp/edit-status", timeout=60)
    assert machine.succeed("cat /tmp/status /tmp/edit-status") == "0\n0\n", machine.succeed("cat /tmp/out /tmp/edit-out")
    updated_to("slowswitch")
    assert settings() == "{ } # waits", settings()
    write(f"{HOST}/personal.nix", "{ }")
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

with subtest("Editing the settings: nothing changed, a change, a mistake undone, corrected or left"):
    before = running()
    with nothing_changes():
        status, out = edit(["{ }"])
        assert status == 0 and "Nothing changed." in out and running() == before, out
        status, out = edit(["FAIL"])
        assert status == 1 and "The editor failed. Nothing changed." in out, out
        status, out = edit(["{ typo"], "u")
        assert status == 0 and "error: syntax error" in out and "Settings: not applied" in out and "Nothing changed." in out, out
        assert machine.succeed(f"cat {HOST}/personal.nix") == "{ }\n" and running() == before
        # Undoing goes back to the text before the first edit, also after an editor that failed.
        for second in ("{ typo again", "FAIL"):
            status, out = edit(["{ typo", second], "e u")
            assert status == 0 and machine.succeed(f"cat {HOST}/personal.nix") == "{ }\n", (second, out)
        status, out = edit(["{ } # saved, then FAIL"])
        assert status == 0 and settings() == "{ } # saved, then FAIL", out
        assert edit(["{ }"])[0] == 0 and running() == before
        status, out = edit(["{ typo", "{ typo again", "{ } # corrected"], "e e", f"{HOST}/personal.nix")
        assert status == 0 and out.count("Settings: applied.") == 1 and settings() == settings(PROFILE) == "{ } # corrected", out
        status, out = edit(["{ typo"])
        assert status == 1 and "The edit stays" in out and "run: nuxos apply" in out and machine.succeed(f"cat {HOST}/personal.nix") == "{ typo\n", out
        assert edit(["{ }"])[0] == 0 and running() == before
    # An update that finishes while the edit waits for it isn't taken for a part of the edit.
    machine.succeed("rm /tmp/editors; flock /run/nuxos-update.lock sh -c 'until [ -e /tmp/editors ]; do sleep 0.1; done; "
                    f"sleep 3; nix-env -p {PROFILE} --set {SYSTEMS['next']}; {PROFILE}/bin/switch-to-configuration switch' >&2 &")
    status, out = edit(["{ typo"], "u")
    assert status == 0 and "The edit is undone." in out and machine.succeed(f"readlink -f {PROFILE}").strip() == SYSTEMS["next"], out
    machine.succeed(f"nix-env -p {PROFILE} --set {before}; {before}/bin/switch-to-configuration switch >&2")
    # The boot menu can't be written, neither for the edit nor for the old settings.
    machine.succeed("touch /var/boot-full")
    status, out = edit(["{ } # boot full"], "u")
    assert status == 1 and "The edit is undone, but" in out and "The edit stays" not in out, out
    assert machine.succeed(f"cat {HOST}/personal.nix") == "{ }\n"
    machine.succeed("rm /var/boot-full")
    assert edit(["{ }"])[0] == 0 and running() == before
    # Corrected in a second terminal, while the first one waits for the password to undo a mistake.
    save(["{ typo"])
    machine.succeed(f"touch /tmp/hold; (su - tester -c '{NUXOS} u edit' >/tmp/first 2>&1 && echo 0 || echo $?) >/tmp/first-status &")
    machine.wait_until_succeeds("grep 'Edit again' /tmp/first", timeout=60)
    status, out = edit(["{ } # corrected"])
    assert status == 0 and settings() == "{ } # corrected", out
    machine.succeed("rm /tmp/hold")
    machine.wait_until_succeeds("test -s /tmp/first-status", timeout=60)
    out = machine.succeed("cat /tmp/first-status /tmp/first")
    assert out.startswith("1\n") and "was changed elsewhere" in out, out
    assert machine.succeed(f"cat {HOST}/personal.nix") == "{ } # corrected\n"
    assert edit(["{ }"])[0] == 0 and running() == before
    # Somebody else changes the file: that stays, and so does the user's text. While the editor is open, the first
    # time and after "Edit again", also if it saves the same text once more, and before "leave it for later".
    for answers, saved, last in (("", [], "{ } # mine"), ("e", ["{ typo"], "{ } # mine"), ("e", ["{ typo"], "{ typo"), ("", ["{ typo"], None)):
        machine.succeed("rm -f /tmp/editors /tmp/edits /tmp/first /tmp/first-status")
        if saved:
            save(saved)
        if last is None:
            machine.succeed("touch /tmp/hold-answer")
        machine.succeed(f"(su - tester -c '{NUXOS} \"{answers}\" edit' >/tmp/first 2>&1 && echo 0 || echo $?) >/tmp/first-status &")
        machine.wait_until_succeeds("grep 'Edit again' /tmp/first" if last is None else f"test $(wc -l </tmp/editors) = {len(saved) + 1}", timeout=60)
        write(f"{HOST}/personal.nix", "{ } # elsewhere")
        if last is None:
            machine.succeed("rm /tmp/hold-answer")
        else:
            save([last])
        machine.wait_until_succeeds("test -s /tmp/first-status", timeout=60)
        out = machine.succeed("cat /tmp/first-status /tmp/first").replace("\r", "")
        assert out.startswith("1\n") and "was changed elsewhere" in out and "The edit stays" not in out, out
        assert machine.succeed(f"cat {HOST}/personal.nix") == "{ } # elsewhere\n" and running() == before
        assert machine.succeed(f"cat {out.rsplit('kept in ', 1)[1]}") == f"{last or saved[0]}\n", out
        write(f"{HOST}/personal.nix", "{ }")
    # No password, here because there is no terminal to ask in.
    save(["{ } # no password"])
    status, out = machine.execute("su - tester -c 'nuxos edit 2>&1'")
    assert status == 1 and machine.succeed(f"cat {HOST}/personal.nix") == "{ }\n", out
    assert machine.succeed(f"cat {out.rsplit('kept in ', 1)[1]}") == "{ } # no password\n"
    # It builds, but switching to it fails, so undoing it has to switch back.
    status, out = edit(["{ } # badswitch"], "u")
    assert status == 0 and "switching to it failed" in out and "The edit is undone." in out and "Settings: applied." in out, out
    assert running() == before == machine.succeed(f"readlink -f {PROFILE}").strip()



def apps():
    return machine.succeed(f"cat {HOST}/apps.nix").split("\n")


def changed_apps(command, answers="", took=(), added=()):
    """Run it, and check that exactly these lines were taken out of apps.nix and added, and that the system has them."""
    before = apps()
    status, out = nuxos(command, answers)
    assert status == 0, out
    assert sorted(set(before) - set(apps())) == sorted(took) and sorted(set(apps()) - set(before)) == sorted(added), apps()
    assert machine.succeed("cat /run/current-system/apps.nix") == machine.succeed(f"cat {HOST}/apps.nix")
    assert [line for line in before if line not in took] == [line for line in apps() if line not in added], apps()
    return out


@contextlib.contextmanager
def apps_stay():
    before = apps(), running()
    with nothing_changes():
        yield
    assert before == (apps(), running())


with subtest("Applying what was changed without nuxos edit, which doesn't update NuxOS"):
    before, flake = state(), machine.succeed(f"cat {HOST}/flake.nix").strip()
    publish("next")
    with apps_stay():
        assert nuxos("apply") == (0, ["Settings: applied already. Nothing changed."])
        write(f"{HOST}/personal.nix", "{ typo")
        status, out = nuxos("apply")
        assert status == 1 and out == ["Settings: not applied, because the new system could not be built. Nothing changed."], out
        status, out = machine.execute("flock /run/nuxos-update.lock nuxos apply 2>&1")
        assert status == 1 and "Another nuxos command" in out, out
    write(f"{HOST}/personal.nix", "{ } # by hand")
    write(f"{HOST}/flake.nix", flake.replace("{", '{ inputs.other.url = "git://localhost/nuxos.git?ref=release";', 1))
    assert nuxos("apply") == (0, ["Settings: applied."])
    assert settings() == settings(PROFILE) == "{ } # by hand" and state() == before, state()
    assert '"other"' in machine.succeed("cat /run/current-system/etc/nuxos/flake.lock")
    write(f"{HOST}/personal.nix", "{ }")
    write(f"{HOST}/flake.nix", flake)
    assert nuxos("apply")[0] == 0

with subtest("Applying a package change shows no package or unit lists"):
    # The preceding test published next but left it out of the lock.
    machine.succeed(f"nix flake update --flake {HOST}")
    status, out = terminal("apply")
    updated_to("next")
    assert status == 0 and "nuxos-extra" not in out and "sysinit-reactivation.target" not in out, out

with subtest("Open ports are known before deciding"), apps_stay():
    status, out = terminal("enable openssh", "n")
    assert status == 1 and "22" in out.split("[y/N]")[0] and "[y/N]" in out, out

with subtest("A unit that fails to start during the switch stays visible"):
    machine.succeed("touch /run/break-player")
    status, out = terminal("add vlc")
    machine.succeed("systemctl is-failed broken-player.service", "rm /run/break-player; systemctl reset-failed broken-player.service")
    assert "broken-player.service" in out, (status, out)
    assert nuxos("remove vlc")[0] == 0

DOCKER = "  virtualisation.docker.enable = true;"

with subtest("Tab completes what can come next, in Bash and in fish"):
    machine.succeed(f"cp {HOST}/apps.nix /tmp/apps.nix; sed -i '$i {DOCKER}' {HOST}/apps.nix")
    for typed, completed in {"ro": "rollback", "ap": "apply", "add git ripgrep-a": "add git ripgrep-all", "remove firef": "remove firefox", "enable openss": "enable openssh",
                             "add vlc --ye": "add vlc --yes", "enable -y --join-group=docker dock": "enable -y --join-group=docker docker",
                             "enable docker --j": "enable docker --join-group=",
                             "disable do": "disable docker", "disable virt": "disable virtualisation.docker", "edit pers": "edit personal.nix", "run ripgrep-a": "run ripgrep-all",
                             "run hello /etc/nuxos-test/ta": "run hello /etc/nuxos-test/tab.exp", "shell ripgrep-a": "shell ripgrep-all"}.items():
        for shell in ("bash", "fish"):
            status, out = machine.execute(f"su - tester -c 'expect -f /etc/nuxos-test/tab.exp {shell} \"{typed}\"'")
            assert status == 0 and f"<{completed}>" in out, (shell, typed, out)
    machine.succeed(f"cat /tmp/apps.nix >{HOST}/apps.nix")

with subtest("A program runs without being installed, and without a password"), apps_stay():
    def as_user(command):
        return machine.execute(f"su - tester -c '{command}' 2>/tmp/errors")
    assert as_user('echo piped | nuxos run greet --help "a  b"') == (7, "--help\na  b\npiped\n")
    assert as_user('echo "greet hello </dev/null" | nuxos shell greet') == (7, "hello\n")
    for command, says in {"run gret": "Similar: greet", "run vlc": "nuxos shell vlc", "shell greet nosuch": "no package called nosuch"}.items():
        assert as_user(f"nuxos {command}") == (1, "") and says in machine.succeed("cat /tmp/errors"), command

with subtest("Adding and removing apps changes whole lines of apps.nix, and nothing without a yes"):
    out = changed_apps("add vlc ripgrep pkgs.vlc", added=["    vlc", "    ripgrep"])
    assert out == ["vlc ripgrep: added."] and apps().count("    vlc") == 1, (out, apps())
    # What a person wrote: names that contain another one, and a comment.
    machine.succeed(f"sed -i 's/^    vlc$/    # vlc plays DVDs too\\n    vlc # mine/; s/^    firefox$/&\\n    pkgs.neovim/' {HOST}/apps.nix")
    changed_apps("remove vlc", took=["    vlc # mine"])
    with apps_stay():
        assert nuxos("add vlc", "n") == (1, ["Nothing changed."])
        for command in ("add vlc", "enable docker"):
            for prefix in ("</dev/null", "yes |"):
                status, out = machine.execute(f"{prefix} nuxos {command} 2>&1")
                assert status == 1 and "-y" in out, (command, prefix, out)
        assert nuxos("add ripgrep") == (0, ["ripgrep is in your apps already.", "Nothing changed."])
        for command, says in {"remove vlc": "vlc has no line in your list",
                              "remove firefox.enable": "firefox.enable has no line in your list",
                              "disable ripgrep": "nuxos remove ripgrep"}.items():
            status, out = nuxos(command)
            assert status == 1 and says in out[0], (command, out)

    assert changed_apps("add ripgrep vlc", added=["    vlc"]) == ["ripgrep is in your apps already.", "vlc: added."]
    changed_apps("remove vlc", took=["    vlc"])

def groups():
    """Group memberships in the configuration that was switched to."""
    machine.succeed(f"cmp /run/current-system/apps.nix {HOST}/apps.nix")
    return json.loads(machine.succeed(f"nix eval --json {HOST}#nixosConfigurations.nuxos.config.users.groups"))


with subtest("A script can add and enable, but only join the group it names"):
    before = apps()
    for command in ("add -y vlc", "add vlc --yes"):
        machine.succeed(f"nuxos {command} </dev/null", "nuxos remove vlc")
    join = "nuxos enable -y --join-group=docker docker"
    with apps_stay():
        assert machine.execute(join)[0] == 1  # root, no calling user
        assert nuxos("enable -y docker --join-group=wheel")[0] == 1
        assert nuxos("enable --join-group=docker docker")[0] == 1  # still asks about enabling
        for command in ("add -z vlc", "enable docker --join-group", "add --join-group=docker docker"):
            assert machine.execute(f"nuxos {command}")[0] == 2
    out = machine.succeed("SUDO_USER=tester nuxos enable docker --yes </dev/null")
    assert join in out and groups()["docker"] == {}, out
    machine.succeed(f"SUDO_USER=tester {join} </dev/null")
    assert groups()["docker"]["members"] == ["tester"]
    with apps_stay():
        for command in ("nuxos enable -y docker", join):
            machine.succeed(f"SUDO_USER=tester flock /run/nuxos-update.lock {command}")
    assert nuxos("disable docker")[0] == 0 and "docker" not in groups() and apps() == before
    assert nuxos("enable docker --join-group=docker", "y")[0] == 0
    assert groups()["docker"]["members"] == ["tester"]
    assert nuxos("disable docker")[0] == 0

with subtest("Incus offers both groups, and joining one never grants the other"):
    out = machine.succeed("SUDO_USER=tester nuxos enable -y incus")
    for group in ("incus", "incus-admin"):
        assert f"--join-group={group} incus" in out and groups()[group] == {}, out
    for _ in range(2):
        assert nuxos("enable incus -y --join-group=incus")[0] == 0
        assert groups()["incus"]["members"] == ["tester"] and groups()["incus-admin"] == {}
    assert nuxos("disable incus")[0] == 0
    assert nuxos("enable incus", "y n y")[0] == 0
    assert groups()["incus"] == {} and groups()["incus-admin"]["members"] == ["tester"]
    assert nuxos("disable incus")[0] == 0

with subtest("Setting something up, which replaces the app and takes its group along"):
    with apps_stay():
        status, out = machine.execute(f"su - tester -c '{NUXOS} \"\" add docker'")
        assert status == 1 and "nuxos enable docker" in out and "nuxos add pkgs.docker" in out, out
    changed_apps("add pkgs.docker", added=["    docker"])
    with apps_stay():
        assert nuxos("enable docker") == (1, ["Nothing changed."])  # Enter is a no
    machine.succeed(f"printf '\\n  \\n' >>{HOST}/apps.nix")  # blank lines at the end don't matter
    # Enter isn't a yes to the group either.
    changed_apps("enable docker", "y", took=["    docker"], added=[f"{DOCKER} # instead of the app docker"])
    with apps_stay():
        status, out = nuxos("remove docker")
        assert status == 1 and "nuxos disable docker" in out[0], out
    out = changed_apps("disable docker", took=[f"{DOCKER} # instead of the app docker"])
    assert "nuxos add pkgs.docker" in out[0], out

with subtest("Joining a group ends with the setting, also after a formatter, and a line of one's own stays"):
    machine.succeed(f"nixfmt {HOST}/apps.nix")
    before = apps()
    assert nuxos("enable docker", "y y")[0] == 0
    machine.succeed(f"nixfmt {HOST}/apps.nix")
    assert "users.groups.docker.members" in "".join(apps())
    assert nuxos("disable docker") == (0, ["virtualisation.docker: disabled."]) and apps() == before, apps()
    # Two members and another form are a person's own, both as written and as formatted.
    for change in ('s/"tester"/& "other"/', 's/docker.members = .*];/docker = { members = [ "tester" ]; };/'):
        for formatter in ("true", "nixfmt"):
            assert nuxos("enable docker", "y y")[0] == 0
            machine.succeed(f"sed -i '{change}' {HOST}/apps.nix; {formatter} {HOST}/apps.nix")
            status, out = nuxos("disable docker")
            assert status == 0 and "still has users.groups.docker" in out[0] and '"tester"' in "".join(apps()), (change, formatter, out)
            write(f"{HOST}/apps.nix", "\n".join(before).rstrip())
    # What `disable` finds but can't take out as a whole line, it leaves alone, and says so.
    for line in (f"{DOCKER} ", "  virtualisation.docker.enable  = true;", f'{DOCKER} users.groups.wheel.members = [ "tester" ];'):
        write(f"{HOST}/apps.nix", "\n".join([*before[:-2], line, "}"]))
        with apps_stay():
            status, out = nuxos("disable docker")
            assert status == 1 and "nuxos edit apps.nix" in out[0] and out[-1] == "Nothing changed.", (line, out)
    write(f"{HOST}/apps.nix", "\n".join(before).rstrip())

with subtest("What can't be added: an app that doesn't build, and a file that a person wrote in another way"), apps_stay():
    status, out = terminal("add nobuild")
    assert status == 1 and "compiler missing" in out and "could not be built. Nothing changed." in out, out
    machine.succeed(f"cp {HOST}/apps.nix /tmp/apps.nix; sed -i 's/^  \\];/  ] ++ [ ];/' {HOST}/apps.nix")
    written = apps()
    status, out = nuxos("add vlc")
    assert status == 1 and "isn't written as expected" in out[0] and out[1] == "    vlc" and apps() == written, out
    machine.succeed(f"cat /tmp/apps.nix >{HOST}/apps.nix; sed -i 's|^  environment|  /*\\n&|; s|^  \\];|&\\n  */|' {HOST}/apps.nix")
    written = apps()
    status, out = nuxos("add vlc")
    assert status == 1 and "block comment" in out[0] and apps() == written, out
    machine.succeed(f"cat /tmp/apps.nix >{HOST}/apps.nix")

with subtest("Switching to a system with a new app fails: apps.nix goes with the installed one"):
    before = running(), machine.succeed(f"cat {HOST}/apps.nix")
    status, out = terminal("add badswitch")
    assert status == 1 and "activation broke" in out and "added in the installed system, but switching to it failed" in out, out
    assert running() == before[0] and "    badswitch" in apps()
    assert machine.succeed(f"cat {PROFILE}/apps.nix") == machine.succeed(f"cat {HOST}/apps.nix")
    write(f"{HOST}/apps.nix", before[1].rstrip("\n"))
    machine.succeed(f"nix-env -p {PROFILE} --set {before[0]}")

with subtest("An update fails because nixpkgs dropped an app: it says which, and removing that works offline"):
    changed_apps("add oldapp", added=["    oldapp"])
    publish("newkernel", removed="oldapp")
    # After fetching, Git tidies up Nix's cache now and then. Here it always does, and slowly, which mustn't hold up the next command.
    write("/etc/gc-hooks/pre-auto-gc", "#!/bin/sh\nsleep 5")
    machine.succeed("chmod +x /etc/gc-hooks/pre-auto-gc; cp /etc/gitconfig /tmp/gitconfig; git config --system core.hooksPath /etc/gc-hooks; "
                    "git config --system maintenance.strategy gc; git config --system gc.autoPackLimit 1; git config --system fetch.unpackLimit 1")
    with apps_stay():
        status, out = update()
        assert status == 1 and "could not be built. Nothing changed." in out[0] and "Run: nuxos remove oldapp, then" in out[1], out
    machine.succeed("systemctl stop git-daemon")
    changed_apps("remove oldapp", took=["    oldapp"])
    machine.succeed("cat /tmp/gitconfig >/etc/gitconfig")
    machine.succeed("systemctl start git-daemon")
    machine.wait_for_open_port(9418)
    assert update()[0] == 0
    updated_to("newkernel")

with subtest("A new input in a folder without Git, which Nix copies before it changes the lock"):
    edit_input("newkernel")
    machine.succeed(f"rm {HOST}/flake.lock")
    assert edit(["{ typo"], "u")[0] == 0 and state()[2] == released()  # a whole lock, though the build failed
    machine.succeed(f"rm {HOST}/flake.lock")
    edit_input("newkernel")
    status, out = edit(["{ typo"], "u", file="flake.nix")
    assert status == 0 and out.count("error: syntax error") == 1, out

with subtest("/etc/nixos as root's repository, then as a link into the user's"):
    machine.succeed(f"cd {HOST} && git init -q && git add . && git commit -qm host")
    publish("base")
    assert update()[0] == 0
    updated_to("base")
    assert machine.succeed(f"git -C {HOST} status --porcelain") == " M flake.lock\n"
    assert as_user("nuxos run greet hi </dev/null") == (7, "hi\n")

    dotfiles = "/home/tester/dotfiles"
    machine.succeed(f"mkdir {dotfiles}; rm -rf {HOST}/.git; mv {HOST} {dotfiles}/nixos; ln -s {dotfiles}/nixos {HOST}; "
                    f"cd {dotfiles} && git init -q && git add . && git commit -qm host && chown -R tester .")
    publish("next")
    assert update()[0] == 0
    updated_to("next")
    assert machine.succeed(f"su - tester -c 'git -C {dotfiles} status --porcelain'") == " M nixos/flake.lock\n"
    assert as_user("nuxos run greet hi </dev/null") == (7, "hi\n")
    assert edit(["{ } # mine"])[0] == 0 and settings() == "{ } # mine"
    assert edit(["{ }"])[0] == 0
    changed_apps("add vlc", added=["    vlc"])
    updated_to("next")
    edit_input("next")
    # Nix doesn't see a lock that Git ignores, and would take the newest NuxOS, which here no longer has oldapp.
    machine.succeed(f"su - tester -c 'cd {dotfiles} && git rm -q --cached nixos/flake.lock && echo flake.lock >.gitignore'")
    publish("base", removed="oldapp")
    machine.succeed("rm -r /root/.cache/nix")  # it remembers for an hour which one is the newest
    before, file = state(), machine.succeed(f"ls -i {HOST}/flake.lock")
    in_git = machine.succeed(f"su - tester -c 'git -C {dotfiles} status --porcelain'")
    write(f"{HOST}/personal.nix", "{ } # by hand")
    assert nuxos("apply") == (0, ["Settings: applied."]) and state() == before, state()
    assert machine.succeed(f"ls -i {HOST}/flake.lock") == file, "replaced the lock with the same one"
    changed_apps("add oldapp", added=["    oldapp"])
    changed_apps("remove oldapp", took=["    oldapp"])
    assert state() == before, state()
    assert edit(["{ }"])[0] == 0 and settings() == "{ }" and state() == before, state()
    machine.succeed(f"cmp /run/current-system/etc/nuxos/flake.lock {HOST}/flake.lock")  # or a rollback to it would fail
    assert machine.succeed(f"su - tester -c 'git -C {dotfiles} status --porcelain'") == in_git, "changed the user's Git index"
    machine.succeed(f"su - tester -c 'echo {{ }} >{dotfiles}/nixos/work.nix'")
    status, out = edit(["import ./work.nix"], "u")
    assert status == 0 and "only files that Git tracks, so not: work.nix." in out, out
    # Below, a plain nixos-rebuild needs the lock in Git.
    machine.succeed(f"su - tester -c 'cd {dotfiles} && rm nixos/work.nix .gitignore && git add nixos/flake.lock'")
    assert machine.succeed(f"find {dotfiles} ! -user tester") == ""

LEFT = "System: not updated, because the newest NuxOS is the version that you went back from."

with subtest("Going back from a change of the user's own"):
    publish("base")
    assert update()[0] == 0
    first, before = running(), state()
    write(f"{HOST}/personal.nix", "{ } # broken")
    machine.succeed(f"{AS_SUDO} nixos-rebuild switch --no-reexec --flake $(realpath {HOST})#nuxos >&2")
    changed = running()
    assert changed != first
    # Meanwhile an `add` waits for its answer, and must not cancel the rollback when it gets a yes.
    machine.succeed(f"touch /tmp/hold-answer; su - tester -c '{NUXOS} y add oldapp' >/tmp/add-out 2>&1 &")
    machine.wait_until_succeeds("grep 'Add to your apps' /tmp/add-out", timeout=60)
    # And so does an edit, whose text must not get lost.
    machine.succeed(f"rm -f /tmp/editors /tmp/edits /tmp/first-status; (su - tester -c '{NUXOS} \"\" edit' >/tmp/first 2>&1 && echo 0 || echo $?) >/tmp/first-status &")
    machine.wait_until_succeeds("test -e /tmp/editors", timeout=60)
    status, out = nuxos("rollback")
    assert status == 0 and "System: rolled back to the version installed on 20" in out[0] and "NuxOS itself stays the same" in out[1] and "stay as they are" in out[2], out
    machine.succeed("rm /tmp/hold-answer")
    machine.wait_until_succeeds("grep \"can't be applied now\" /tmp/add-out", timeout=60)
    save(["{ } # during the rollback"])
    machine.wait_until_succeeds("test -s /tmp/first-status", timeout=60)
    out = machine.succeed("cat /tmp/first-status /tmp/first").replace("\r", "")
    assert out.startswith("1\n") and "can't be applied now" in out and settings(HOST) == "{ } # broken", out
    assert machine.succeed(f"cat {out.rsplit('kept in ', 1)[1]}") == "{ } # during the rollback\n"
    assert "    oldapp" not in apps() and machine.succeed(f"readlink -f {PROFILE}").strip() == first
    with nothing_changes():
        assert "already rolled back" in nuxos("rollback")[1][0]
        assert "isn't the installed one, which starts after a restart" in update()[1][0]
        for command in ("su - tester -c 'nuxos edit 2>&1'", "nuxos apply 2>&1"):
            status, out = machine.execute(command)
            assert status == 1 and "change can't be applied now" in out, out
    restart()
    assert running() == first and state() == before
    write(f"{HOST}/personal.nix", "{ }")
    assert update()[1][0] == "System: already up to date."

with subtest("A bad update: start the old version, and only something newer replaces it"):
    lock = machine.succeed(f"cat {HOST}/flake.lock")
    publish("next")
    assert update()[0] == 0
    updated_to("next")
    bad, left_rev = running(), released()
    restart(first)
    assert running() == first
    with nothing_changes():
        status, out = update()
        assert status == 0 and "There is no newer NuxOS" in out[0] and "run: nuxos rollback" in out[1], out
    # Cut off at the last step, then run again.
    machine.succeed("chattr +i /nix/var/nix/profiles")
    status, out = nuxos("rollback")
    machine.succeed("chattr -i /nix/var/nix/profiles")
    assert status == 1 and "not rolled back, or only partly." in out[0] and "Run this again." in out[0], out
    status, out = nuxos("rollback")
    assert status == 0 and "the running version stays" in out[0], out
    restart()
    assert running() == first and state() == before
    assert machine.succeed(f"cat {HOST}/flake.lock") == lock
    assert machine.succeed("find /home/tester/dotfiles ! -user tester") == ""
    # Also after the user changed something, which makes another system of the bad release.
    write(f"{HOST}/personal.nix", "{ } # mine")
    machine.succeed(f"{AS_SUDO} nixos-rebuild switch --no-reexec --flake $(realpath {HOST})#nuxos >&2")
    mine = running()
    assert mine not in (first, bad) and state() == before
    with nothing_changes():
        status, out = update()
        assert status == 0 and LEFT in out[0] and out[1].startswith("Flatpak"), out
    publish("newkernel")
    assert update()[0] == 0
    updated_to("newkernel")

with subtest("Going back again and again skips a bad release and a bad change of the user's own"):
    with nothing_changes():
        machine.succeed(f"chattr +i $(realpath {HOST})")
        status, out = nuxos("rollback")
        machine.succeed(f"chattr -i $(realpath {HOST})")
        assert status == 1 and "not rolled back. The error is above. Nothing changed." in out[0], out
    newest = running()
    for system in (mine, first):
        status, out = nuxos("rollback")
        # MINE and FIRST are the same NuxOS, with and without a change of the user's own.
        assert status == 0 and ("NuxOS itself stays the same" in out[1]) == (system == first), out
        restart()
        assert running() == system and machine.succeed(f"cat {HOST}/flake.lock") == lock

with subtest("Changing one's mind: a version that was left, started from the boot menu, stays"):
    restart(newest)
    status, out = nuxos("rollback")
    assert status == 0 and "the running version stays" in out[0], out
    updated_to("newkernel")
    assert update()[1][0] == "System: already up to date."
    left = machine.succeed("su - tester -c 'cat /var/lib/nuxos/left'").split()
    assert sorted(left) == sorted([changed, bad, left_rev, mine]), left

with subtest("After an update that failed on a full /boot, the next one repairs the boot menu"):
    publish("next")
    machine.succeed("touch /var/boot-full")
    status, out = update()
    assert status == 1 and "switching to it failed" in out[0], out
    restart()  # still into the old one, so `nuxos edit` has to name another way out
    status, out = machine.execute("su - tester -c 'nuxos edit 2>&1'")
    assert status == 1 and "run: nuxos update" in out, out
    status, out = update()
    assert status == 1 and "the boot menu could not be set to start it" in out[0], out
    machine.succeed("rm /var/boot-full")
    status, out = update()
    assert status == 0 and "which starts after a restart" in out[0], out
    restart()
    updated_to("next")
    assert edit(["{ } # after the repair"])[0] == 0

with subtest("Going back ends where the boot menu of the old system does, also after its limit was changed"):
    other = SYSTEMS["base"]
    machine.succeed(f"echo {other} >>/var/lib/nuxos/left")
    # Raised, so the system before that is on the running one's menu, but not on its own. Then lowered again.
    for limit, found in ((20, False), (10, True)):
        assert edit([f"{{ }} # menu={limit}"])[0] == 0
        here = running()
        machine.succeed(f"for _ in $(seq 6); do nix-env -p {PROFILE} --set {other}; nix-env -p {PROFILE} --set {here}; done")
        status, out = nuxos("rollback")
        assert ("rolled back to" if found else "no earlier version") in out[0], (limit, out)
        assert machine.succeed(f"cat {PROFILE}/personal.nix").strip() == "{ } # menu=20", limit

with subtest("Anything else prints the usage"), nothing_changes():
    for args in ("", "upgrade", "update now", "rollback now", "apply now", "edit one two", "add", "enable", "disable one two", "--help", "add --help", "edit -h", "run --help"):
        status, out = machine.execute(f"su - tester -c 'nuxos {args} 2>&1'")
        assert status == 2 and out.startswith("usage: nuxos update"), (args, status, out)
    status, out = machine.execute("nuxos edit 2>&1 </dev/null")
    assert status == 1 and "without sudo" in out, out
