# Finish the choice and see the file reach the caller. Blind input: dismiss Dux's
# first-run Welcome over the chooser, focus the file list, type the name, press Enter.
click(679, 894)
time.sleep(2)
click(900, 700)
machine.send_chars("nuxos-pick")
time.sleep(2)
shot("boot1-portal-typed")
machine.send_key("ret")
time.sleep(5)
shot("boot1-portal-picked")
check("portal: chosen file opens in the GTK caller",
      "niri msg -j windows | jq -r '.[] | select(.app_id==\"org.gnome.TextEditor\") | .title'",
      ok=lambda s, o: "nuxos-pick" in o)
user("niri msg action close-window --id $(niri msg -j windows | jq '[.[]|select(.app_id==\"dev.duxlabs.files\")][0].id')")
niri_precedence("boot1")

# Light/dark: Dux toggle must reach GTK (gsettings + portal) and Qt (Dux Files pixels).
user("niri msg action spawn -- gnome-text-editor; niri msg action spawn -- dfiles; "
     "/etc/nuxos-test/guest/wait-window org.gnome.TextEditor 30; /etc/nuxos-test/guest/wait-window '^dev\\.duxlabs\\.files$' 30")
for mode in ("light", "dark"):
    _, out = user(f"dms ipc call theme {mode}; sleep 6; "
                  "gsettings get org.gnome.desktop.interface color-scheme; "
                  "gsettings get org.gnome.desktop.interface gtk-theme; "
                  "gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop "
                  "--method org.freedesktop.portal.Settings.ReadOne org.freedesktop.appearance color-scheme")
    lum, focused = {}, {}
    for app in ("org.gnome.TextEditor", "dev.duxlabs.files"):
        user(f"niri msg action focus-window --id $(niri msg -j windows | jq '[.[]|select(.app_id==\"{app}\")][0].id')")
        time.sleep(2)
        # Measure only the window asked for: if it never opened, the screen shows another
        # app, which mustn't stand in for it. -1 fails theme_ok.
        focused[app] = user("niri msg -j focused-window | jq -r .app_id")[1].strip()
        lum[app] = round(luminance(shot(f"theme-{mode}-{app}")), 1) if focused[app] == app else -1
    record(f"theme {mode}: portal setting and window luminance", "pass" if theme_ok(mode, out, lum) else "fail",
           f"{out.strip()} lum={lum} focused={focused}")

# Change three Dux settings through the same IPC path the Settings UI writes through.
check("settings: set three Dux settings",
      "dms ipc call settings set niriLayoutGapsOverride 12; dms ipc call settings set popupTransparency 0.8; "
      "dms ipc call settings set clockDateFormat yyyy-MM-dd; sleep 3")
dux_settings("boot1")

# --- Check 3: experiments in three launch contexts.
# cases.sh's cases, all expected in every context's table.
CASES = ["agent-claude", "agent-codex", "agent-opencode", "agent-agy", "uv-numpy-scipy", "uv-torch-cpu",
         "venv-pip-numpy", "uv-venv-pip-numpy", "appimage-nvim", "vendor-tarball-node", "curl-bun-install",
         "bun-run", "curl-rustup-install", "rustc-run", "cargo-build-hello", "script-bin-bash",
         "script-usr-bin-gh", "flatpak-install", "flatpak-launch"]


def run_context(ctx, launch, limit=5400):  # room for flatpak-install on a slow Flathub
    user(f"rm -f /tmp/nuxos/{ctx}.done")
    launch()
    try:
        machine.wait_until_succeeds(f"test -e /tmp/nuxos/{ctx}.done", timeout=limit)
        record(f"context {ctx}: cases finished", "pass")
    except Exception as e:
        record(f"context {ctx}: cases finished", "fail", e)
    shot(f"context-{ctx}")
    machine.copy_from_machine(f"/tmp/nuxos/{ctx}.tsv", "cases")
    machine.copy_from_machine(f"/tmp/nuxos/{ctx}", "cases")
    status, tsv = machine.execute(f"cat /tmp/nuxos/{ctx}.tsv")
    rows = parse_cases(tsv)
    record(f"context {ctx}: case table complete", "pass" if case_table_ok(status, rows, CASES) else "fail",
           f"read exit={status}; missing {sorted(set(CASES) - set(rows))}")
    for name, (status, last) in rows.items():
        if name == "venv-pip-numpy":
            # Known limitation, not a check: nixpkgs' Python ignores nix-ld, so pip's NumPy
            # wheels in its venv can't load libstdc++. uv-venv-pip-numpy is the working path.
            record(f"context {ctx}: {name}", "info", f"exit={status} {last}")
        else:
            record(f"context {ctx}: {name}", "pass" if status == 0 else "fail", f"exit={status} {last}")


run_context("terminal", lambda: user("niri msg action spawn -- alacritty -e bash -i -c "
                                     "'/etc/nuxos-test/guest/cases.sh terminal'"))
run_context("bash-c", lambda: user("niri msg action spawn -- bash -c '/etc/nuxos-test/guest/cases.sh bash-c'"))


def via_launcher():
    user("dms ipc call spotlight open")
    time.sleep(3)
    machine.send_chars("NuxOS Cases")
    time.sleep(3)
    shot("launcher-query")
    machine.send_key("ret")


run_context("launcher", via_launcher)

# --- Persistence: reboot, then rebuild (switch to a changed generation).
machine.shutdown()
machine.start()
machine.wait_for_unit("multi-user.target")
graphical_login("boot2")
no_failed_units("boot2")
keyring("boot2")
dux_settings("boot2")
niri_precedence("boot2")
# Installers ran in boot 1; in this new session, do the bare names resolve?
user("rm -f /tmp/nuxos/bare-*.txt; niri msg action spawn -- bash -c '/etc/nuxos-test/guest/bare-names.sh bash-c'; "
     "niri msg action spawn -- alacritty -e bash -i -c '/etc/nuxos-test/guest/bare-names.sh terminal'")
check("boot2: bun, rustc, cargo by bare name in a new session",
      "sleep 10; for c in bash-c terminal; do echo \"== $c\"; cat /tmp/nuxos/bare-$c.txt; done",
      ok=lambda s, o: s == 0 and "missing" not in o)

status, out = machine.execute(
    "/run/current-system/specialisation/rebuilt/bin/switch-to-configuration test 2>&1 | tail -15", timeout=600)
record("rebuild: switch-to-configuration", "pass" if status == 0 else "fail", out)
check("rebuild: new generation active", "cat /etc/nuxos-rebuilt && command -v hello")
dux_settings("rebuild")
seed_check("rebuild", "rebuild", ["shipped-seed-is-new=1", "skel-exit=0", "user-edit-kept=1", "home-got-new-seed=0"])
niri_precedence("rebuild")
dms_restart("restart")
no_failed_units("rebuild")
# Arch parity of the launcher's environment: PATH as the Dux shell process sees it.
check("session: Dux shell PATH", "tr '\\0' '\\n' </proc/$(systemctl --user show -p MainPID --value dms.service)/environ | grep ^PATH=")
