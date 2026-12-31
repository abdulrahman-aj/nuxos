# Distro suite (test/distro.nix): log in as a fresh user with an empty home, so the keys, first-day
# defaults and lock checks exercise what NuxOS ships.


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


def volume_step(before, after):
    """Step between two `wpctl get-volume` outputs, or None if either is unreadable."""
    nums = [re.search(r"Volume: ([\d.]+)", s) for s in (before, after)]
    return None if None in nums else round(float(nums[1][1]) - float(nums[0][1]), 3)


def layouts(name):
    """The keyboard layouts NAME's Niri uses. Niri starts with "us" and applies the host's when
    systemd-localed answers, so give it 20 seconds from its first answer: on a busy host, Niri
    itself can take longer than that to start."""
    ask = (f"rt=/run/user/$(id -u {name}); runuser -u {name} -- "
           "env NIRI_SOCKET=$(ls $rt/niri.*.sock | head -1) niri msg -j keyboard-layouts")
    out = machine.wait_until_succeeds(ask, timeout=180)

    def applied():
        nonlocal out
        _, out = machine.execute(ask)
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
    ok = status == 0 and {line.split()[-1] for line in jobs.splitlines()} == {"done"} and active.strip() == "active"
    record(f"{tag}: portal starts for the user and nowhere fails", "pass" if ok else "fail",
           f"query exit={status}; jobs (uid type result):\n{jobs}user portal: {active.strip()}")


machine.wait_until_succeeds("pgrep -u dms-greeter -x niri", timeout=180)
greeter_layouts = layouts("dms-greeter")
graphical_login("boot1")
journal_portal("boot1")
# From the starter ~/.bash_profile: installers add their PATH lines to ~/.bashrc.
check("boot1: a login shell reads ~/.bashrc", "echo 'echo from-bashrc' >~/.bashrc; bash -lc true; rm ~/.bashrc",
      ok=lambda s, o: "from-bashrc" in o)

# The Qt theme comes from the user manager, not PAM (desktop.nix).
check("boot1: Qt apps get the gtk3 theme (user services, Niri spawns)", f"{G}/qt-env.sh",
      ok=lambda s, o: o.split() == ["manager:", "gtk3", "spawned:", "gtk3"])
shot("boot1-bar")

# --- What a new user meets on the first day, before they set anything up.
desktop_layouts = layouts(USER)
record("boot1: greeter and desktop use the host's keyboard layouts",
       "pass" if "German" in greeter_layouts and "German" in desktop_layouts else "fail",
       f"greeter {greeter_layouts} desktop {desktop_layouts}")
# From Niri: Flatpak's helper adds the remote only for the active local session's user.
check("boot1: Flathub is there the first time Flatpak runs", f"{G}/spawned 'flatpak remotes --columns=name,url'",
      ok=lambda s, o: s == 0 and "https://dl.flathub.org/repo/" in o)
# What people bring from other distributions, in the two places they start programs from.
check("boot1: foreign programs, npm and uv work in a login shell", f"{G}/friction.sh 2>&1")
check("boot1: foreign programs, npm and uv work in what Niri starts", f"{G}/spawned {G}/friction.sh")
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


def lid_checks():
    """Close and open the lid while logind ignores it (distro.nix), unlocked and then locked."""
    screen = "cat /sys/class/drm/card*-Virtual-1/dpms"
    states = []
    for name in ("unlocked", "locked"):
        for closed, want in ((1, "Off"), (0, "On")):
            machine.succeed(f"echo {closed} >/run/lid")
            _, dpms = poll(screen, lambda o: o.strip() == want, timeout=15)
            states.append((name, "closed" if closed else "open", dpms.strip(), locked()))
    record("lid: soon after a resume, closing it locks and turns the screen off, and opening it turns it on",
           "pass" if [s[2:] for s in states] == [("Off", True), ("On", True)] * 2 else "fail", states)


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
    """Runs last, because it suspends the machine."""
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
    lid_checks()
    if locked():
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


lock_checks()
finish()
