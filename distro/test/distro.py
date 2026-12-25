# Distro suite (test/distro.nix). Boot 1 logs in as a fresh user with an empty home, so the
# keys, first-day defaults and lock checks exercise what NuxOS ships. On the way it installs
# Node, uv and two agent CLIs, the home's only setup. Boot 2 starts a session with them
# installed and runs every launch context.
import socket
import subprocess

# What fails on the system that distro.nix breaks, and how (finish() in common.py). Boot 2's
# control removes NuxOS's variables instead, because the negative suite has no boot 2.
CONTROLS = {
    "boot1: portal starts for the user and nowhere fails": r"\tstart\tdependency\n",
    "boot1: a login shell reads ~/.bashrc": "exit=0 $",
    "boot1: bluetooth, upower and rtkit-daemon running": r"^active\nactive\nfailed\n",
    "boot1: Qt apps get the gtk3 theme (user services, Niri spawns)": r"manager: \nspawned: unset",
    "boot1: greeter and desktop use the host's keyboard layouts": r'greeter {"names":\["English \(US\)"\].* desktop {"names":\["English \(US\)"\]',
    "boot1: Flathub is there the first time Flatpak runs": "exit=0 $",
    "boot1: Dux switches the power profile": "power-profiles-daemon not available",
    "boot1: devices on the hotspot reach the internet": "Could not resolve host|Resolving timed out",
    "boot1: npm install -g puts a command on PATH": "npm error path /nix/store/",
    "boot1: no unit failed this boot (system or user)": "rtkit-daemon.service: Failed with result",
    "keys: Mod+T opens a terminal window": "windows 0 -> 0",
    "keys: Mod+Space opens the Dux launcher": "after .*dms:bar",
    "keys: the volume key steps the volume by 3%": r"step 0\.0\)",
    "lock: Dux loaded the shipped lock settings": r"false\n0\n0\n0\n0\n0",
    "lock: the session is locked before suspend and stays locked after resume": "idle=False going to sleep=False resumed=False",
    "lock: a timeout changed in Dux survives a restart and locks the idle session": "acLockTimeout=0",
    "lock: the password unlocks the session": "locked=True after=True",
    "control: agents resolve": r"claude: not found\ncodex: not found",
    "control: fresh uv run --with numpy imports NumPy": r"libstdc\+\+\.so\.6: cannot open shared object file",
    "control: npm install -g puts a command on PATH": "npm error path /nix/store/",
}


def qmp_keys(*keys):
    """Press KEYS together through QMP, as a keyboard would."""
    machine.qmp_client.send("send-key", {"keys": [{"type": "qcode", "data": k} for k in keys]})


def poll(cmd, ok, timeout=20):
    """Run CMD until OK accepts its output. Returns whether it did, and the last output."""
    out = ""

    def accepted():
        nonlocal out
        _, out = user(cmd)
        return ok(out)
    return until(accepted, timeout, every=1), out


def dux_volume(percent):
    """Set the volume and wait until Dux knows and answers within a second. The first change
    makes it load its sounds, over 2 seconds on a busy host, and `dms ipc call` repeats a call
    that takes so long: a key pressed for that first change would count twice."""
    user(f"wpctl set-volume @DEFAULT_AUDIO_SINK@ {percent}%; for _ in $(seq 60); do "
         f"timeout 1 dms ipc call audio status | grep -q 'Output: {percent}%' && break; sleep 0.5; done")


def layouts(name):
    """The keyboard layouts NAME's Niri uses. Niri starts with "us" and applies the host's when
    systemd-localed answers, so give it 20 seconds."""
    out = ""

    def applied():
        nonlocal out
        _, out = machine.execute(f"rt=/run/user/$(id -u {name}); runuser -u {name} -- "
                                 "env NIRI_SOCKET=$(ls $rt/niri.*.sock | head -1) niri msg -j keyboard-layouts")
        return "German" in out
    until(applied, 20, every=1)
    return out.strip()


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


# The launcher entry must exist before login, so the launcher indexes it.
user(f"mkdir -p ~/.local/share/applications && printf '%s\\n' '[Desktop Entry]' 'Type=Application' "
     f"'Name=NuxOS Probe' 'Exec={G}/probe.sh launcher' 'Terminal=false' "
     "> ~/.local/share/applications/nuxos-probe.desktop")
machine.wait_until_succeeds("pgrep -u dms-greeter -x niri", timeout=180)
greeter_layouts = layouts("dms-greeter")
graphical_login("boot1")
journal_portal("boot1")
# From the starter ~/.bash_profile: installers add their PATH lines to ~/.bashrc.
check("boot1: a login shell reads ~/.bashrc", "echo 'echo from-bashrc' >~/.bashrc; bash -lc true; rm ~/.bashrc",
      ok=lambda s, o: "from-bashrc" in o)

_, out = machine.execute("systemctl is-active bluetooth.service upower.service rtkit-daemon.service; "
                         "bluetoothctl list; bluetoothctl show | grep -E 'Powered|Name'")
states = out.split()[:3]
record("boot1: bluetooth, upower and rtkit-daemon running", "pass" if states == ["active"] * 3 else "fail", out)

# The Qt theme comes from the user manager, not PAM (desktop.nix).
check("boot1: Qt apps get the gtk3 theme (user services, Niri spawns)", f"{G}/qt-env.sh",
      ok=lambda s, o: s == 0 and qt_themed(o))
shot("boot1-bar")

# --- What a new user meets on the first day, before they set anything up.
desktop_layouts = layouts(USER)
record("boot1: greeter and desktop use the host's keyboard layouts",
       "pass" if "German" in greeter_layouts and "German" in desktop_layouts else "fail",
       f"greeter {greeter_layouts} desktop {desktop_layouts}")
# From Niri: Flatpak's helper adds the remote only for the active local session's user.
check("boot1: Flathub is there the first time Flatpak runs", f"{G}/spawned 'flatpak remotes --columns=name,url'",
      ok=lambda s, o: s == 0 and "https://dl.flathub.org/repo/" in o)
check("boot1: Dux switches the power profile",
      "dms ipc call powerprofile set power-saver; for _ in $(seq 20); do [ \"$(powerprofilesctl get)\" = power-saver ] && break; sleep 0.5; done; "
      "dms ipc call powerprofile status; powerprofilesctl get; "
      "dms ipc call powerprofile set balanced", ok=lambda s, o: o.split().count("power-saver") == 2)
status, out = machine.execute(f"{G}/hotspot.sh 2>&1")
record("boot1: devices on the hotspot reach the internet", "pass" if status == 0 else "fail", out)
# Only what this suite uses: the cases suite follows the README, whose compiler is a large download.
check("boot1: nix profile add installs Node and uv", "nix profile add nixpkgs#nodejs nixpkgs#uv 2>&1 && node --version && uv --version",
      unproven="without Node, the next check would fail for another reason than its control")
check("boot1: npm install -g puts a command on PATH", "npm install -g cowsay 2>&1 && cowsay ok")
# Late, so that units which fail some time after login count.
no_failed_units("boot1")

# --- Real key presses through QMP. Super is Niri's Mod on a TTY session.
count = "niri msg -j windows | jq '[.[]|select(.app_id==\"Alacritty\")]|length'"
before = user(count)[1].strip()
qmp_keys("meta_l", "t")
ok, after = poll(count, lambda o: o.strip() not in ("", before))
record("keys: Mod+T opens a terminal window", "pass" if ok else "fail", f"Alacritty windows {before} -> {after.strip()}")
shot("keys-mod-t")
close_windows()

open_launcher(timeout=300)  # the slow first time, so that the key's own limit can be short
user("dms ipc call spotlight close")
poll("niri msg -j layers", lambda o: "dms:spotlight" not in o)
ok, detail = open_launcher(lambda: qmp_keys("meta_l", "spc"), timeout=15)
record("keys: Mod+Space opens the Dux launcher", "pass" if ok else "fail", detail)
shot("keys-mod-space")
machine.send_key("esc")
poll("niri msg -j layers", lambda o: "dms:spotlight" not in o)

for percent in (30, 40):  # two values, because one could be the volume it has
    dux_volume(percent)
before = user("wpctl get-volume @DEFAULT_AUDIO_SINK@")[1]
qmp_keys("volumeup")
_, after = poll("wpctl get-volume @DEFAULT_AUDIO_SINK@", lambda o: o != before, timeout=10)
step = volume_step(before, after)
record("keys: the volume key steps the volume by 3%", "pass" if step == 0.03 else "fail",
       f"{before.strip()} -> {after.strip()} (step {step})")


def locked():
    """True or False, as Dux answers; None when it doesn't, which no check may take for unlocked."""
    return lock_answer(*user("dms ipc call lock isLocked"))


def suspend_and_resume():
    """Suspend through logind, as closing the lid does. pm_test stops the kernel after it has
    frozen every process, and thaws them 5 seconds later: the virtio-fs store refuses the next
    step, suspending devices. The kernel first writes the disk out, for over a minute when the
    host's is busy."""
    machine.succeed("echo freezer >/sys/power/pm_test; systemctl suspend")
    machine.wait_until_succeeds("journalctl -b -k -o cat | grep -x 'PM: suspend exit'", timeout=300)


def set_lock_timeout(seconds):
    """Returns once Dux has written it to its settings file, some time after it answers, or can't."""
    user(f"dms ipc call settings set acLockTimeout {seconds}")
    until(lambda: f'"acLockTimeout": {seconds},' in user("cat ~/.config/dms/config.d/*.json")[1], 30)


def unlock():
    """Type the password. Returns whether the session is still locked."""
    machine.send_chars(PASSWORD, delay=dt.timedelta(milliseconds=100))
    machine.send_key("ret")
    return lock_answer(0, poll("dms ipc call lock isLocked", lambda o: o.strip() == "false", timeout=15)[1])


def lock_checks():
    """Runs last in boot 1, because it suspends the machine."""
    keys = "lockBeforeSuspend acLockTimeout batteryLockTimeout acPostLockMonitorTimeout batteryPostLockMonitorTimeout batterySuspendTimeout"
    get = f"for k in {keys}; do dms ipc call settings get $k; done"
    check("lock: Dux loaded the shipped lock settings", get,
          ok=lambda s, o: o.split() == ["true", "600", "600", "60", "60", "1800"])

    user("dms ipc call inhibit disable")
    idle = locked()
    suspend_and_resume()
    after = locked()
    # distro.nix asks Dux once more, after apps have prepared for sleep and before the kernel is told to.
    asleep = lock_answer(*machine.execute("cat /run/lock-at-sleep"))
    shot("lock-resumed")
    record("lock: the session is locked before suspend and stays locked after resume",
           "pass" if (idle, asleep, after) == (False, True, True) else "fail",
           f"locked: idle={idle} going to sleep={asleep} resumed={after}")
    if after:
        unlock()

    # The change goes through Dux, as from its Settings window, and must outlive the shell.
    # The timeout leaves a slow host time to look before it passes: Dux can take 20 seconds to start.
    set_lock_timeout(40)
    user("systemctl --user restart dms.service")
    dux_answers()
    timeout = user("dms ipc call settings get acLockTimeout")[1].strip()
    states = [locked()]
    if timeout == "40":
        settle(50, "the lock timeout passes, which is what this checks")
        states.append(locked())
    record("lock: a timeout changed in Dux survives a restart and locks the idle session",
           "pass" if states == [False, True] else "fail", f"acLockTimeout={timeout} locked={states}")

    user("dms ipc call lock lock")
    before, after = until(locked, 10), unlock()
    record("lock: the password unlocks the session", "pass" if (before, after) == (True, False) else "fail",
           f"locked={before} after={after}")
    # Or boot 2 would lock before its probes, and a locked Niri ignores what it is asked to start.
    set_lock_timeout(600)


def ssh(cmd, key, port, timeout=900):
    r = subprocess.run(["ssh", "-i", str(key), "-p", str(port), "-o", "BatchMode=yes", "-o", "ConnectTimeout=30",
                        "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR",
                        f"{USER}@127.0.0.1", cmd], capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout + r.stderr


def setup_for_boot2():
    agents_setup()
    # With a PATH setup of its own, this home would hide a broken one in NuxOS.
    machine.succeed(f"! ls -A /home/{USER} /home/{USER}/.config | grep -xE '.bashrc|.profile|environment.d'")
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

    started = launch("NuxOS Probe", "/tmp/nuxos/probe-launcher.txt")
    judge_probe("launcher", probe_file("launcher") if started else "the launcher didn't start the probe")

    # SSH from the host: sshd runs the command in a non-login, non-interactive bash.
    key = OUT / "ssh-id"
    key.unlink(missing_ok=True)
    subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)], check=True)
    pub = key.with_name("ssh-id.pub").read_text().strip()
    machine.succeed(f"install -d -m700 -o {USER} -g users /home/{USER}/.ssh && "
                    f"echo {shlex.quote(pub)} >/home/{USER}/.ssh/authorized_keys && "
                    f"chown {USER}:users /home/{USER}/.ssh/authorized_keys && chmod 600 /home/{USER}/.ssh/authorized_keys")
    machine.wait_for_open_port(22)
    with socket.socket() as s:  # a free port, because suites run side by side
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    machine.send_monitor_command(f"hostfwd_add tcp:127.0.0.1:{port}-:22")
    status, out = ssh(f"{G}/probe.sh ssh; cat /tmp/nuxos/probe-ssh.txt", key, port)
    key.unlink()  # a throwaway key; the VM is gone after the run anyway
    judge_probe("ssh", out, status)

    # Control: the same probe without the three variables that NuxOS sets. uv must then pick
    # nixpkgs' python3 and fail, or the checks above prove nothing.
    user("env -u UV_PYTHON_PREFERENCE -u NPM_CONFIG_GLOBALCONFIG "
         f"PATH=$HOME/.nix-profile/bin:/run/current-system/sw/bin {G}/probe.sh control")
    judge_probe("control", probe_file("control"))


lock_checks()
if not NEGATIVE:  # the negative control stops after boot 1's checks
    setup_for_boot2()
    launch_contexts()
    no_failed_units("boot2")
finish(CONTROLS)
