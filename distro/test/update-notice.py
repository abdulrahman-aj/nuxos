# Suite for the notification about a NuxOS update (test/update-notice.nix).
import contextlib
import json

UNIT = "nuxos-update-notice"
STATE = "/home/tester/.local/state/nuxos"
LOCK = "/home/tester/dotfiles/nixos/flake.lock"
USERCTL = "systemctl --user -M tester@"


def session():
    machine.wait_for_unit("git-daemon.service")
    machine.wait_for_open_port(9418)
    machine.wait_until_succeeds(f"{USERCTL} is-active notifications", timeout=120)


def release(branch="release"):
    """Publish a new revision on BRANCH and return it."""
    machine.succeed("git -C /srv/work commit -qm release --allow-empty", f"git -C /srv/work push -q origin HEAD:refs/heads/{branch}")
    return machine.succeed("git -C /srv/work rev-parse HEAD").strip()


def lock(rev, original=None):
    """What /etc/nixos says after an install or an update to REV."""
    github = {"type": "github", "owner": "test", "repo": "nuxos", "dir": "distro"}
    nuxos = {"original": original or github | {"ref": "release"}, "locked": github | {"rev": rev}}
    text = json.dumps({"nodes": {"root": {"inputs": {"nuxos": "nuxos"}}, "nuxos": nuxos}, "root": "root", "version": 7})
    machine.succeed(f"cat >{LOCK} <<'END'\n{text}\nEND")


def notifications():
    return [line for line in machine.succeed("cat /home/tester/notifications").splitlines() if " Notify " in line]


def check():
    """What the timer starts. Returns the notifications it made."""
    before = notifications()
    machine.execute(f"{USERCTL} reset-failed {UNIT}; {USERCTL} start {UNIT}")
    return notifications()[len(before):]


def finished():
    """Whether the last check ran to its end."""
    return "Result=success" in machine.succeed(f"{USERCTL} show -p Result {UNIT}")


def quiet():
    made = check()
    assert not made and finished(), made


@contextlib.contextmanager
def forgotten():
    """Without the memory of what was announced, so that something else has to keep it quiet."""
    machine.succeed(f"rm -f {STATE}/*")
    yield


machine.wait_for_unit("multi-user.target")
machine.succeed("mkdir -p /srv/test && git init -q --bare -b release /srv/test/nuxos.git && git init -q /srv/work",
                "git -C /srv/work config user.name t && git -C /srv/work config user.email t@t",
                "git -C /srv/work remote add origin /srv/test/nuxos.git",
                "install -d -o tester /home/tester/dotfiles/nixos; rm -rf /etc/nixos; ln -s /home/tester/dotfiles/nixos /etc/nixos")
# A common setting that would make Git ask for the password of an SSH key.
machine.succeed("printf '[url \"ssh://git@github.com/test/\"]\\ninsteadOf = https://github.com/test/\\n' >/home/tester/.gitconfig")
session()
installed = release()
lock(installed)

with subtest("Up to date"):
    quiet()

with subtest("A new release is announced once"):
    release()
    made = check()
    print(made)
    assert len(made) == 1 and "nuxos update" in made[0], made
    quiet()

with subtest("Not again after a restart"):
    machine.shutdown()
    machine.start()
    session()
    quiet()

with subtest("A newer release, while nothing can show it, then offline, is announced later by itself"):
    release()
    before = notifications()
    machine.succeed(f"{USERCTL} stop notifications")
    check()
    assert not finished()
    machine.succeed("systemctl stop git-daemon", f"{USERCTL} start notifications")
    check()
    assert not finished() and notifications() == before
    machine.succeed("systemctl start git-daemon")
    machine.wait_until_succeeds(f"test $(grep -c ' Notify ' /home/tester/notifications) -gt {len(before)}", timeout=60)
    quiet()
    assert len(notifications()) == len(before) + 1

with subtest("After the update to it"), forgotten():
    lock(machine.succeed("git -C /srv/work rev-parse HEAD").strip())
    quiet()

with subtest("Another branch or repository is compared with itself"), forgotten():
    mine = release("mine")
    fork = {"type": "github", "owner": "test", "repo": "nuxos", "ref": "mine"}
    lock(mine, fork)
    quiet()
    lock(installed, fork)
    assert len(check()) == 1
    machine.succeed("git clone -q --bare /srv/test/nuxos.git /srv/test/fork.git")
    lock(mine, fork | {"repo": "fork"})
    release("mine")
    quiet()

with subtest("Sources that can't be asked, and no readable lock"), forgotten():
    for original in ({"type": "path", "path": "/srv/work"}, {"type": "git", "url": "file:///srv/work"},
                     {"type": "github", "owner": "test", "repo": "nuxos", "rev": installed},
                     {"type": "github", "owner": "test", "repo": "nuxos", "ref": "gone"}):
        lock(installed, original)
        quiet()
    lock(installed)
    machine.succeed(f"chmod 0 {LOCK}")
    quiet()
    machine.succeed(f"mv {LOCK} /tmp/lock")
    quiet()
    machine.succeed(f"mv /tmp/lock {LOCK}; chmod 644 {LOCK}")

with subtest("The timer runs it, and doesn't once it's turned off"), forgotten():
    before = notifications()
    machine.succeed("date -s '+5 hours'")
    machine.wait_until_succeeds(f"test $(grep -c ' Notify ' /home/tester/notifications) -gt {len(before)}", timeout=60)
    # A stopped timer can't start anything, and waiting for nothing to happen would prove less.
    timer = f"{USERCTL} show -P ActiveState {UNIT}.timer"
    assert machine.succeed(timer) == "active\n"
    machine.succeed("/run/current-system/specialisation/off/bin/switch-to-configuration test >&2")
    assert machine.succeed(timer) == "inactive\n"
