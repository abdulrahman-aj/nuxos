# Finish the choice and see the file reach the caller. Close Dux's first-run
# window (Welcome or What's New), which covers the chooser. The rest is blind input: focus the
# file list, type the name, press Enter.
user("niri msg -j windows | jq '.[] | select(.app_id // \"\" | test(\"TextEditor|duxlabs.files\") | not).id' | "
     "xargs -rn1 niri msg action close-window --id")
settle(2, "the chooser takes the focus")
click(900, 700)
machine.send_chars("nuxos-pick")
settle(2, "the chooser takes the typed name")
shot("boot1-portal-typed")
machine.send_key("ret")
check("portal: chosen file opens in the GTK caller",
      "for _ in $(seq 40); do t=$(niri msg -j windows | jq -r '.[] | select(.app_id==\"org.gnome.TextEditor\") | .title'); "
      "case $t in *nuxos-pick*) break ;; esac; sleep 0.5; done; echo \"$t\"",
      ok=lambda s, o: "nuxos-pick" in o)
shot("boot1-portal-picked")
user("niri msg action close-window --id $(niri msg -j windows | jq '[.[]|select(.app_id==\"dev.duxlabs.files\")][0].id')")
niri_precedence("boot1")

# Light/dark: Dux toggle must reach GTK (gsettings + portal) and Qt (Dux Files pixels).
user("niri msg action spawn -- gnome-text-editor; niri msg action spawn -- dfiles; "
     "/etc/nuxos-test/guest/wait-window org.gnome.TextEditor 30; /etc/nuxos-test/guest/wait-window '^dev\\.duxlabs\\.files$' 30")
for mode in ("light", "dark"):
    user(f"dms ipc call theme {mode}")
    for _ in range(5):  # GTK and Qt follow a few seconds later
        _, out = user("gsettings get org.gnome.desktop.interface color-scheme; "
                      "gsettings get org.gnome.desktop.interface gtk-theme; "
                      "gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop "
                      "--method org.freedesktop.portal.Settings.ReadOne org.freedesktop.appearance color-scheme")
        lum, focused = {}, {}
        for app in ("org.gnome.TextEditor", "dev.duxlabs.files"):
            user(f"niri msg action focus-window --id $(niri msg -j windows | jq '[.[]|select(.app_id==\"{app}\")][0].id')")
            settle(2, "the window draws its new theme")
            # Measure only the window asked for: if it never opened, the screen shows another
            # app, which mustn't stand in for it. -1 fails theme_ok.
            focused[app] = user("niri msg -j focused-window | jq -r .app_id")[1].strip()
            lum[app] = round(luminance(shot(f"theme-{mode}-{app}")), 1) if focused[app] == app else -1
        if theme_ok(mode, out, lum):
            break
    record(f"theme {mode}: portal setting and window luminance", "pass" if theme_ok(mode, out, lum) else "fail",
           f"{out.strip()} lum={lum} focused={focused}")

# Change three Dux settings through the same IPC path the Settings UI writes through.
user("dms ipc call settings set niriLayoutGapsOverride 12; dms ipc call settings set popupTransparency 0.8; "
     "dms ipc call settings set clockDateFormat yyyy-MM-dd")
dux_settings("boot1")

# --- Persistence: reboot, then rebuild (switch to a changed generation).
machine.shutdown()
machine.start()
machine.wait_for_unit("multi-user.target")
graphical_login("boot2")
no_failed_units("boot2")
keyring("boot2")
# Each call is a new client. Without the patch in desktop.nix about 1 in 20 kills the daemon, and the next one is locked.
check("boot2: keyring stays unlocked through 400 new clients",
      "for _ in $(seq 400); do busctl --user get-property org.freedesktop.secrets "
      "/org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection Locked 2>&1; done | sort | uniq -c",
      ok=lambda s, o: o.split() == ["400", "b", "false"])
dux_settings("boot2")
niri_precedence("boot2")

status, out = machine.execute(
    "/run/current-system/specialisation/rebuilt/bin/switch-to-configuration test 2>&1 | tail -15", timeout=600)
record("rebuild: switch-to-configuration", "pass" if status == 0 else "fail", out)
check("rebuild: new generation active", "cat /etc/nuxos-rebuilt && command -v hello")
dux_settings("rebuild")
seed_check("rebuild", "rebuild", ["shipped-seed-is-new=1", "skel-exit=0", "user-edit-kept=1", "home-got-new-seed=0"])
niri_precedence("rebuild")
dms_restart("restart")
no_failed_units("rebuild")
