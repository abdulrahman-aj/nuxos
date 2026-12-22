# Distro suite (test/distro.nix). Boot 1 logs in as a fresh user with an empty home,
# so the keys exercise NuxOS's own binds, then installs agent CLIs from a mise manifest,
# the home's only setup. Boot 2 starts a session with them installed and runs every launch
# context. The run fails unless exactly the expected checks fail (none, or the negative
# control's).
import subprocess

G = "/etc/nuxos-test/guest"
# What the negative control (distro.nix) breaks; each check must catch it.
NEGATIVE_FAILS = {
    "keys: Mod+T opens a terminal window",
    "keys: Mod+Space opens the Dux launcher",
    "keys: the volume key steps the volume by 3%",
    "boot1: Qt apps get the gtk3 theme (user services, Niri spawns)",
    "boot1: portal starts for the user and nowhere fails",
}


def qmp_keys(*keys):
    """Press KEYS together through QMP, as a keyboard would."""
    machine.qmp_client.send("send-key", {"keys": [{"type": "qcode", "data": k} for k in keys]})


def poll(cmd, ok, timeout=20):
    out = ""
    for _ in range(timeout):
        _, out = user(cmd)
        if ok(out):
            return True, out
        time.sleep(1)
    return False, out


def journal_portal(tag):
    # Evidence: every portal and graphical-session message this boot, with the user
    # manager (pid, uid) that logged it.
    _, out = machine.execute(
        "journalctl -b -o json --no-pager | jq -rc 'select((.MESSAGE|tostring)|test(\"Portal|portal|graphical\"))"
        " | [.__MONOTONIC_TIMESTAMP, ._UID, ._PID, (.USER_UNIT // .UNIT // \"\"), (.MESSAGE|tostring)] | @tsv'")
    (OUT / f"{tag}-portal-journal.tsv").write_text(out)
    # The check: every portal start job in any user manager (the greeter's included) by its
    # structured result, not its message text, and the desktop user's portal running.
    status, jobs = machine.execute(
        "set -o pipefail; journalctl -b -o json --no-pager USER_UNIT=xdg-desktop-portal.service "
        "| jq -r 'select(.JOB_RESULT) | [._UID, .JOB_TYPE, .JOB_RESULT] | @tsv'")
    _, active = user("systemctl --user is-active xdg-desktop-portal.service")
    record(f"{tag}: portal starts for the user and nowhere fails",
           "pass" if portal_ok(status, jobs, active) else "fail",
           f"query exit={status}; jobs (uid type result):\n{jobs}user portal: {active.strip()}")


def probe_file(ctx, timeout=900):
    try:
        machine.wait_until_succeeds(f"test -e /tmp/nuxos/probe-{ctx}.done", timeout=timeout)
    except Exception as e:
        return f"probe {ctx} never finished: {e}"
    return machine.succeed(f"cat /tmp/nuxos/probe-{ctx}.txt")


def judge_probe(tag, out, status=0):
    """STATUS: how the context itself ended (the SSH session); nonzero fails both checks."""
    out = f"exit={status}\n{out}"
    record(f"{tag}: agents resolve", "pass" if status == 0 and agents_ok(out) else "fail", out)
    record(f"{tag}: fresh uv run --with numpy imports NumPy", "pass" if status == 0 and uv_ok(out) else "fail", out)


# The launcher entry must exist before login, so the launcher indexes it.
user(f"mkdir -p ~/.local/share/applications && printf '%s\\n' '[Desktop Entry]' 'Type=Application' "
     f"'Name=NuxOS Probe' 'Exec={G}/probe.sh launcher' 'Terminal=false' "
     "> ~/.local/share/applications/nuxos-probe.desktop")
graphical_login("boot1")
no_failed_units("boot1")
journal_portal("boot1")
seed_check("boot1", "first", [f"owner-mode={USER}:users 644", "writable=yes", "edit-valid=yes"])
check("boot1: skel copied ~/.bash_profile", "stat -c '%U %a' ~/.bash_profile && cat ~/.bash_profile",
      ok=lambda s, o: s == 0 and f"{USER} 644" in o and ". ~/.bashrc" in o)

_, out = machine.execute("systemctl is-active bluetooth.service upower.service rtkit-daemon.service; "
                         "bluetoothctl list; bluetoothctl show | grep -E 'Powered|Name'")
states = out.split()[:3]
record("boot1: bluetooth, upower and rtkit-daemon running", "pass" if states == ["active"] * 3 else "fail", out)

# The Qt theme moved from PAM to the user manager (desktop.nix); Qt apps must still get it.
check("boot1: Qt apps get the gtk3 theme (user services, Niri spawns)", f"{G}/qt-env.sh",
      ok=lambda s, o: s == 0 and qt_themed(o))
shot("boot1-bar")

# --- Real key presses through QMP. Super is Niri's Mod on a TTY session.
count = "niri msg -j windows | jq '[.[]|select(.app_id==\"Alacritty\")]|length'"
before = user(count)[1].strip()
qmp_keys("meta_l", "t")
ok, after = poll(count, lambda o: o.strip() not in ("", before))
record("keys: Mod+T opens a terminal window", "pass" if ok else "fail", f"Alacritty windows {before} -> {after.strip()}")
shot("keys-mod-t")
user("niri msg -j windows | jq '.[]|select(.app_id==\"Alacritty\").id' | xargs -rn1 niri msg action close-window --id")

layers = "niri msg -j layers | jq -c '[.[]|{namespace, keyboard_interactivity}]|sort'"
before = user(layers)[1].strip()
qmp_keys("meta_l", "spc")
ok, after = poll(layers, lambda o: launcher_opened(before, o), timeout=10)
record("keys: Mod+Space opens the Dux launcher", "pass" if ok else "fail", f"layers before {before}\nafter {after.strip()}")
shot("keys-mod-space")
machine.send_key("esc")
time.sleep(2)

user("wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.40")
time.sleep(1)
before = user("wpctl get-volume @DEFAULT_AUDIO_SINK@")[1]
qmp_keys("volumeup")
time.sleep(3)
after = user("wpctl get-volume @DEFAULT_AUDIO_SINK@")[1]
step = volume_step(before, after)
record("keys: the volume key steps the volume by 3%", "pass" if step == 0.03 else "fail",
       f"{before.strip()} -> {after.strip()} (step {step})")


def ssh(cmd, key, timeout=900):
    r = subprocess.run(["ssh", "-i", str(key), "-p", "22331", "-o", "BatchMode=yes", "-o", "ConnectTimeout=30",
                        "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR",
                        f"{USER}@127.0.0.1", cmd], capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout + r.stderr


def setup_for_boot2():
    home_setup()
    check("setup: the home has no PATH setup of its own", "ls -A ~ ~/.config",
          ok=lambda s, o: s == 0 and ".bashrc" not in o and "environment.d" not in o and ".profile" not in o)
    # Enabled now, so it runs as boot 2's user manager starts.
    user(f"mkdir -p ~/.config/systemd/user && cp {G}/nuxos-probe.service ~/.config/systemd/user/ && "
         "systemctl --user daemon-reload && systemctl --user enable nuxos-probe.service")
    user("rm -f /tmp/nuxos/probe-*")
    machine.shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")
    graphical_login("boot2")


def launch_contexts():
    judge_probe("user service at session start", probe_file("service", timeout=600))

    user(f"niri msg action spawn -- bash -c '{G}/probe.sh bash-c'")
    judge_probe("bash -c", probe_file("bash-c"))

    user("dms ipc call spotlight open")
    time.sleep(3)
    machine.send_chars("NuxOS Probe")
    time.sleep(3)
    shot("launcher-query")
    machine.send_key("ret")
    judge_probe("launcher", probe_file("launcher"))

    # SSH from the host: sshd runs the command in a non-login, non-interactive bash.
    key = OUT / "ssh-id"
    key.unlink(missing_ok=True)
    subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)], check=True)
    pub = key.with_name("ssh-id.pub").read_text().strip()
    machine.succeed(f"install -d -m700 -o {USER} -g users /home/{USER}/.ssh && "
                    f"echo {shlex.quote(pub)} >/home/{USER}/.ssh/authorized_keys && "
                    f"chown {USER}:users /home/{USER}/.ssh/authorized_keys && chmod 600 /home/{USER}/.ssh/authorized_keys")
    machine.wait_for_open_port(22)
    status, out = ssh(f"{G}/probe.sh ssh; cat /tmp/nuxos/probe-ssh.txt", key)
    key.unlink()  # a throwaway key; the VM is gone after the run anyway
    judge_probe("ssh", out, status)

    # Control: the same probe with the preference removed, in a fresh Python install dir.
    # uv must then pick nixpkgs' python3 and fail, or the checks above prove nothing.
    user(f"env -u UV_PYTHON_PREFERENCE {G}/probe.sh control")
    out = probe_file("control")
    record("control: without UV_PYTHON_PREFERENCE the NumPy import fails",
           "pass" if uv_import_failed(out) else "fail", out)


if not NEGATIVE:  # the negative control stops after boot 1's checks
    setup_for_boot2()
    launch_contexts()
    no_failed_units("boot2")
    journal_portal("boot2")
finish(NEGATIVE_FAILS if NEGATIVE else ())
