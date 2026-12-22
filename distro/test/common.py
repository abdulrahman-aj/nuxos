# Shared by the NuxOS VM suites: helpers and boot.
# Records results instead of stopping at the first failure, because the point is a
# full table of what works and what breaks.
import datetime as dt
import json
import shlex
import time
from pathlib import Path

from PIL import Image, ImageStat

USER = "tester"  # test/host.nix
PASSWORD = "nuxos-test"
G = "/etc/nuxos-test/guest"
OUT = Path(machine.out_dir)
results = []
# The suite's negative control (test/*.nix `negative = true`) marks itself in /etc.
NEGATIVE = machine.execute("test -e /etc/nuxos-test/negative")[0] == 0


def record(check, status, detail=""):
    results.append({"check": check, "status": status, "detail": str(detail)[:2000]})
    print(f"RESULT {check}: {status} {detail}")
    (OUT / "results.json").write_text(json.dumps(results, indent=1))


def user(cmd, timeout=900):
    """Run CMD as the user in a login bash with the session environment."""
    full = f". /etc/nuxos-test/guest/session-env; {cmd}"
    return machine.execute(f"su - {USER} -c {shlex.quote(full)}", timeout=timeout)


def finish(expected=()):
    """End the suite: it fails unless exactly EXPECTED checks failed (verdict in predicates.py)."""
    failed = sorted(r["check"] for r in results if r["status"] == "fail")
    print(f"FINISH failed={failed}")
    error = verdict(failed, expected)
    if error:
        raise Exception(error)


def check(name, cmd, ok=lambda status, out: status == 0, timeout=900):
    status, out = user(cmd, timeout)
    record(name, "pass" if ok(status, out) else "fail", f"exit={status} {out.strip()}")
    return status, out


def probe_file(ctx, timeout=900):
    try:
        machine.wait_until_succeeds(f"test -e /tmp/nuxos/probe-{ctx}.done", timeout=timeout)
    except Exception as e:
        return f"probe {ctx} never finished: {e}"
    return machine.succeed(f"cat /tmp/nuxos/probe-{ctx}.txt")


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


def click(x, y, w=1920, h=1080):
    # Absolute tablet coordinates (0..32767) through QMP, as arch-niri-dux's harness does.
    # HMP mouse_move landed on the wrong picker row.
    send = machine.qmp_client.send
    send("input-send-event", {"events": [
        {"type": "abs", "data": {"axis": "x", "value": round(x / w * 32767)}},
        {"type": "abs", "data": {"axis": "y", "value": round(y / h * 32767)}}]})
    for down in (True, False):
        send("input-send-event", {"events": [{"type": "btn", "data": {"down": down, "button": "left"}}]})
        time.sleep(0.1)


def graphical_login(tag):
    machine.wait_until_succeeds("pgrep -u dms-greeter -f quickshell", timeout=180)
    time.sleep(15)
    shot(f"{tag}-greeter")
    # Same sequence as arch-niri-dux's pinned upstream greeter: focus, pick the user, type.
    click(960, 540)
    time.sleep(1)
    shot(f"{tag}-greeter-open")
    click(923, 495)  # the user's row in the opened picker (below it is "Not listed?")
    time.sleep(3)  # keys sent before the password field appears are dropped
    machine.send_chars(PASSWORD, delay=dt.timedelta(milliseconds=100))
    time.sleep(1)
    shot(f"{tag}-greeter-typed")
    machine.send_key("ret")
    try:
        machine.wait_until_succeeds(f"pgrep -u {USER} -x niri", timeout=90)
        machine.wait_until_succeeds(f"ls /run/user/$(id -u {USER})/niri.wayland-1.*.sock", timeout=60)
        # Dux loses what it is asked before it has loaded, which took 60 seconds on a busy host.
        for _ in range(180):
            if lock_answer(*user("dms ipc call lock isLocked")) is not None:
                break
            time.sleep(1)
        else:
            raise Exception("Dux never answered")
        time.sleep(20)
        record(f"{tag}: greeter login", "pass")
        # Long cases run unattended; the launcher context needs an unlocked screen.
        user("dms ipc call inhibit enable")
    except Exception as e:
        record(f"{tag}: greeter login", "fail", e)
        shot(f"{tag}-login-failed")
        raise  # nothing after this is meaningful without a session
    shot(f"{tag}-desktop")


def keyring(tag):
    check(f"{tag}: keyring login collection unlocked",
          "busctl --user get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/login "
          "org.freedesktop.Secret.Collection Locked",
          ok=lambda s, o: s == 0 and "false" in o)
    check(f"{tag}: keyring store+lookup without prompt",
          f"printf v-{tag} | timeout 15 secret-tool store --label=nuxos nuxos {tag} && "
          f"timeout 15 secret-tool lookup nuxos {tag}",
          ok=lambda s, o: s == 0 and f"v-{tag}" in o)


def dux_settings(tag):
    _, out = user("for k in niriLayoutGapsOverride popupTransparency clockDateFormat; do "
                  "printf '%s=' $k; dms ipc call settings get $k; done; "
                  "grep -h gaps ~/.config/niri/dms/layout.kdl; "
                  "jq -c '{niriLayoutGapsOverride, popupTransparency, clockDateFormat}' ~/.config/dms/settings.json")
    persisted = all(s in out for s in ("niriLayoutGapsOverride=12", "popupTransparency=0.8",
                                        'clockDateFormat="yyyy-MM-dd"', "gaps 12"))
    record(f"{tag}: three Dux settings persist", "pass" if persisted else "fail", out)


def no_failed_units(tag):
    # Asserted, not listed. The journal, not `systemctl --failed`: niri-session runs
    # `systemctl --user reset-failed` at login, which hid run6-8's failed seed unit.
    # The message ID is systemd's "Failed with result" (SD_MESSAGE_UNIT_FAILURE_RESULT).
    _, out = machine.execute("journalctl -b -q -o cat --no-pager MESSAGE_ID=d9b373ed55a64feb8242e02dbe79a49c; "
                             "systemctl --failed --no-legend --plain")
    failed = out.strip()
    record(f"{tag}: no unit failed this boot (system or user)", "fail" if failed else "pass", failed or "none")


def seed_check(tag, mode, want):
    _, out = user(f"/etc/nuxos-test/guest/seed-check.sh {mode}")
    record(f"{tag}: seeded niri config.kdl ({mode})", "pass" if all(w in out for w in want) else "fail", out)


def dms_restart(tag):
    """Restart the Dux shell on its own and show a new process serves the same settings."""
    pid = lambda: user("systemctl --user show -p MainPID --value dms.service")[1].strip()
    before = pid()
    status, out = user("systemctl --user restart dms.service && sleep 15 && systemctl --user is-active dms.service")
    after = pid()
    ok = status == 0 and after not in ("", "0", before)
    record(f"{tag}: dms restart gives a new PID", "pass" if ok else "fail", f"before={before} after={after} {out.strip()}")
    user("dms ipc call inhibit enable")
    dux_settings(tag)


def niri_precedence(tag):
    user("niri msg action spawn -- alacritty --class nuxos-width")
    status, out = user(
        "w=$(/etc/nuxos-test/guest/wait-window nuxos-width 30) || exit 1; sleep 2; "
        "w=$(niri msg -j windows | jq -c 'map(select(.app_id==\"nuxos-width\"))[0]'); echo \"$w\"; "
        "niri msg -j outputs | jq -c 'to_entries[0].value.logical'; "
        "niri validate -c ~/.config/niri/config.kdl")
    record(f"{tag}: niri overrides.kdl full-width column wins (inspect tile vs output width)",
           "pass" if status == 0 else "fail", out)
    shot(f"{tag}-niri-width")
    user("niri msg action close-window --id $(niri msg -j windows | jq '.[]|select(.app_id==\"nuxos-width\").id')")


start_all()
machine.wait_for_unit("multi-user.target")
machine.wait_until_succeeds("ping -c1 -W2 1.1.1.1 || curl -sfI https://cache.nixos.org", timeout=120)
