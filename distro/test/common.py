# Shared by the NuxOS VM suites: helpers and boot.
# Records results instead of stopping at the first failure, because the point is a
# full table of what works and what breaks.
import datetime as dt
import json
import re
import shlex
import time
from pathlib import Path

from PIL import Image, ImageStat

USER = "tester"  # test/host.nix
PASSWORD = "nuxos-test"
G = "/etc/nuxos-test/guest"
OUT = Path(machine.out_dir)
results = []


def record(check, status, detail=""):
    results.append({"check": check, "status": status, "detail": str(detail)[:4000]})
    print(f"RESULT {check}: {status} {detail}")
    (OUT / "results.json").write_text(json.dumps(results, indent=1))


def until(test, timeout, every=0.5):
    """Call TEST until it returns something true, for at most TIMEOUT seconds. Returns TEST's
    last answer. Wait this way for whatever the next step needs to be there."""
    end = time.monotonic() + timeout
    while not (answer := test()) and time.monotonic() < end:
        time.sleep(every)
    return answer


def settle(seconds, why):
    """Wait a fixed time, only for something that gives no sign of being done. WHY names it. On a
    busy host any fixed time is too short some day, so look for a sign first."""
    print(f"settle {seconds} s: {why}")
    time.sleep(seconds)


def user(cmd, timeout=900):
    """Run CMD as the user in a login bash with the session environment."""
    full = f". /etc/nuxos-test/guest/session-env; {cmd}"
    return machine.execute(f"su - {USER} -c {shlex.quote(full)}", timeout=timeout)


def finish():
    if failed := [r["check"] for r in results if r["status"] == "fail"]:
        raise Exception(f"failed: {failed}")


def check(name, cmd, ok=lambda status, out: status == 0, timeout=900):
    status, out = user(cmd, timeout)
    record(name, "pass" if ok(status, out) else "fail", f"exit={status} {out.strip()}")
    return status, out


def probe_file(ctx, timeout=900):
    try:
        machine.wait_until_succeeds(f"test -e /tmp/nuxos/probe-{ctx}.txt", timeout=60)  # its first act
        machine.wait_until_succeeds(f"test -e /tmp/nuxos/probe-{ctx}.done", timeout=timeout)
    except Exception as e:
        return f"probe {ctx} never started or never finished: {e}"
    return machine.succeed(f"cat /tmp/nuxos/probe-{ctx}.txt")


def agents_ok(out):
    """Each agent reported its own exit status: a summary line isn't enough."""
    return all(re.search(rf"^{agent}: exit=0 ", out, re.M) for agent in ("claude", "codex"))


def uv_ok(out):
    """probe.sh's fresh `uv run --with numpy`: exit 0, and NumPy imported in uv's own Python."""
    return (re.search(r"^uv-numpy: exit=0$", out, re.M) is not None
            and re.search(r"^uv-numpy: /\S+ \d+\.\d+", out, re.M) is not None)


def npm_global_ok(out):
    """probe.sh: `npm install -g cowsay` worked and `cowsay` then ran by name."""
    return re.search(r"^npm-global: exit=0$", out, re.M) is not None


def judge_probe(tag, out, status=0):
    """STATUS: how the context itself ended (the SSH session); nonzero fails every check."""
    out = f"exit={status}\n{out}"
    record(f"{tag}: agents resolve", "pass" if status == 0 and agents_ok(out) else "fail", out)
    record(f"{tag}: fresh uv run --with numpy imports NumPy", "pass" if status == 0 and uv_ok(out) else "fail", out)
    record(f"{tag}: npm install -g puts a command on PATH", "pass" if status == 0 and npm_global_ok(out) else "fail", out)


def shot(name):
    status, _ = machine.execute(f"/etc/nuxos-test/guest/shot /tmp/{name}.png")
    if status != 0:
        print(f"screenshot {name} failed")
        return None
    machine.copy_from_machine(f"/tmp/{name}.png", "shots")
    return OUT / "shots" / f"{name}.png"


def luminance(path):
    if path is None:
        return -1
    img = Image.open(path).convert("L")
    w, h = img.size
    return ImageStat.Stat(img.crop((w // 4, h // 4, 3 * w // 4, 3 * h // 4))).mean[0]


def background(path):
    """The most common colour in the middle of a screenshot, as #rrggbb."""
    if path is None:
        return "no screenshot"
    img = Image.open(path).convert("RGB")
    w, h = img.size
    middle = img.crop((w // 4, h // 4, 3 * w // 4, 3 * h // 4))
    return "#%02x%02x%02x" % max(middle.getcolors(w * h))[1]


def click(x, y, w=1920, h=1080):
    # Absolute tablet coordinates (0..32767) through QMP.
    # HMP mouse_move landed on the wrong picker row.
    send = machine.qmp_client.send
    send("input-send-event", {"events": [
        {"type": "abs", "data": {"axis": "x", "value": round(x / w * 32767)}},
        {"type": "abs", "data": {"axis": "y", "value": round(y / h * 32767)}}]})
    for down in (True, False):
        send("input-send-event", {"events": [{"type": "btn", "data": {"down": down, "button": "left"}}]})
        settle(0.1, "a real button stays down for a moment")


def lock_answer(status, out):
    """Dux's reply to `lock isLocked`: True, False, or None for a failed or unreadable query."""
    return {"true": True, "false": False}.get(out.strip()) if status == 0 else None


def dux_answers():
    """Wait until Dux has loaded: it loses what it is asked before, 60 seconds on a busy host."""
    if not until(lambda: lock_answer(*user("dms ipc call lock isLocked")) is not None, 180, every=1):
        raise Exception("Dux never answered")


def graphical_login(tag):
    machine.wait_until_succeeds("pgrep -u dms-greeter -f quickshell", timeout=180)
    # The greeter is black until it has loaded, then drawn at once. Look again a second later.
    drawn = lambda: luminance(shot(f"{tag}-greeter")) > 1
    until(lambda: drawn() and (settle(1, "a second look at the greeter") or drawn()), 90, every=1)
    # What the greeter expects: focus, pick the user, type.
    click(960, 540)
    settle(1, "the greeter opens its user picker")
    shot(f"{tag}-greeter-open")
    click(923, 495)  # the user's row in the opened picker (below it is "Not listed?")
    settle(3, "the greeter drops keys until its password field appears")
    machine.send_chars(PASSWORD, delay=dt.timedelta(milliseconds=100))
    settle(1, "the greeter takes the last key")
    shot(f"{tag}-greeter-typed")
    machine.send_key("ret")
    error = None
    try:
        machine.wait_until_succeeds(f"pgrep -u {USER} -x niri", timeout=90)
        machine.wait_until_succeeds(f"ls /run/user/$(id -u {USER})/niri.wayland-1.*.sock", timeout=60)
        # Asked while it still unpacks its interface, Dux can fail to start: both `dms` processes
        # clean up the same directory.
        machine.wait_until_succeeds(f"systemctl --user -M {USER}@ is-active dms.service", timeout=300)
        dux_answers()
        # The session has settled once its units have started, except the distro suite's probe,
        # which downloads, and default.target, which waits for it. On the first login, Dux's Welcome
        # window comes last and takes the focus.
        welcome = "&& niri msg -j windows | jq -e 'any(.title == \"Welcome\")'" if tag == "boot1" else ""
        user("for _ in $(seq 60); do [ -z \"$(systemctl --user list-jobs --no-legend | grep -Ev 'nuxos-probe|default.target')\" ] "
             f"{welcome} && break; sleep 0.5; done")
        # Long cases run unattended; the launcher context needs an unlocked screen.
        user("dms ipc call inhibit enable")
    except Exception as e:
        error = e
    shot(f"{tag}-login-failed" if error else f"{tag}-desktop")
    record(f"{tag}: greeter login", "fail" if error else "pass", error or "")
    if error:
        raise error


def close_windows():
    """All of them, because one that's still open could pass for the next one asked for."""
    close = "ids=$(niri msg -j windows | jq '.[].id'); echo $ids; xargs -rn1 niri msg action close-window --id <<<$ids"
    until(lambda: not user(close)[1].strip(), 20)


def open_launcher(press=lambda: user("dms ipc call spotlight open"), timeout=90):
    """Open Dux's launcher with PRESS, wait until it is on screen, and return whether it is and
    the layers before and after. The first open after login checks about 29,000 icon paths. That
    took 1 to 26 seconds here, because the guest's Nix store is shared from the host, and keys
    typed before the launcher appears go to the focused window."""
    layers = "niri msg -j layers | jq -c '[.[]|{namespace, keyboard_interactivity}]|sort'"
    before = after = user(layers)[1].strip()
    press()

    def opened():
        nonlocal after
        after = user(layers)[1].strip()
        return '"dms:spotlight"' in after and '"dms:spotlight"' not in before
    return until(opened, timeout), f"layers before {before}\nafter {after}"


def launch(app, started):
    """Start APP from the Dux launcher by typing its name, as people do. Returns whether STARTED,
    the first file APP writes, appeared within a minute, so that nobody waits for an app that
    never started as long as for its downloads."""
    open_launcher()
    machine.send_chars(app)
    settle(3, "the launcher searches")
    shot("launcher-query")
    machine.send_key("ret")
    return machine.execute(f"timeout 60 sh -c 'until test -e {started}; do sleep 0.5; done'")[0] == 0


def keyring(tag):
    # Each call is a new client. Without the patch in desktop.nix about 1 in 20 kills the daemon, and the next one is locked.
    check(f"{tag}: keyring stays unlocked through 400 new clients",
          "for _ in $(seq 400); do busctl --user get-property org.freedesktop.secrets "
          "/org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection Locked 2>&1; done | sort | uniq -c",
          ok=lambda s, o: o.split() == ["400", "b", "false"])
    check(f"{tag}: keyring store+lookup without prompt",
          f"printf v-{tag} | timeout 15 secret-tool store --label=nuxos nuxos {tag} && "
          f"timeout 15 secret-tool lookup nuxos {tag}",
          ok=lambda s, o: s == 0 and f"v-{tag}" in o)


def no_failed_units(tag):
    # Asserted, not listed. The journal, not `systemctl --failed`: niri-session runs
    # `systemctl --user reset-failed` at login, which hides a unit that failed before.
    # The message ID is systemd's "Failed with result" (SD_MESSAGE_UNIT_FAILURE_RESULT).
    _, out = machine.execute("journalctl -b -q -o cat --no-pager MESSAGE_ID=d9b373ed55a64feb8242e02dbe79a49c; "
                             "systemctl --failed --no-legend --plain")
    failed = out.strip()
    record(f"{tag}: no unit failed this boot (system or user)", "fail" if failed else "pass", failed or "none")


def fills_output(out, gap):
    """A window's width and its output's, in pixels: all of it but a gap on each side."""
    try:
        window, output = map(float, out.split())
    except ValueError:
        return False
    return window == output - 2 * gap


def niri_layers(tag):
    """The starter config.kdl includes what Dux writes, here its gaps, and after it the user's own
    overrides.kdl, here a full-width column."""
    user("niri msg action spawn -- alacritty --class nuxos-width; /etc/nuxos-test/guest/wait-window nuxos-width 30")
    out = ""

    def full_width():  # a new window grows to its width
        nonlocal out
        _, out = user("niri msg -j windows | jq -c 'map(select(.app_id==\"nuxos-width\"))[0].layout.tile_size[0]'; "
                      "niri msg -j outputs | jq 'to_entries[0].value.logical.width'")
        return fills_output(out, gap=12)
    ok = until(full_width, 10, every=1)
    record(f"{tag}: Dux's gaps and the user's overrides.kdl reach Niri", "pass" if ok else "fail",
           f"window and output width: {' '.join(out.split())}")
    shot(f"{tag}-niri-width")
    close_windows()


start_all()
machine.wait_for_unit("multi-user.target")
machine.wait_until_succeeds("ping -c1 -W2 1.1.1.1 || curl -sfI https://cache.nixos.org", timeout=120)
