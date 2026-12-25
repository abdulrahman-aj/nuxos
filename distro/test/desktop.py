# Desktop suite (test/desktop.nix): what a new user's first session offers, then the default apps
# (apps.py), then a reboot and a rebuild (desktop-rest.py), which the negative suite leaves out.

# What fails on the system that desktop.nix breaks, and how (finish() in common.py).
CONTROLS = {
    "boot1: the user can edit config.kdl, and delete a starter file": "config.kdl: (Permission denied|Read-only file system)",
    "session: dms, dsearch, dcal, dfiles user units": r"active\n(failed|inactive)\nactive\nactive",
    "fonts: fc-match table": r"monospace .* DejaVu Sans Mono \[MISMATCH\]",
    "boot1: keyring stays unlocked through 400 new clients": "b true",
    "boot1: keyring store+lookup without prompt": "exit=124",
    "portal: Ctrl+O in GTK opens the Dux Files chooser": "xdg-desktop-portal-gtk",
    "theme: Dux's light/dark toggle reaches the portal, GTK and Qt": "Error.* lum=",
    "boot1: Dux's gaps and the user's overrides.kdl reach Niri": ": 942.0 1920$",  # half, with Dux's gaps
    "keybinds: a stock shortcut can be deleted and moved in Dux": r"after: Mod\+M Mod\+T",
    "Dux's Niri files are off without their lines in config.kdl": r'layout.kdl .*"included":true',
    "Dux finds each of its Niri files included": r'binds.kdl .*"included":false',
    "boot1: no unit failed this boot (system or user)": "dsearch.service: Failed with result",
    "apps: an https link opens in the browser": '"app_id":"org.gnome.TextEditor"',
    "apps: a PDF opens in the browser": '"app_id":"org.gnome.TextEditor"',
    "apps: an image opens in the image viewer": '"app_id":"org.gnome.TextEditor"',
    "apps: a text file opens in the text editor": '"app_id":"org.gnome.Loupe"',
    "apps: a video opens in the video player": '"app_id":"org.gnome.Loupe"',
    "apps: every launcher app with an icon shows it": "ICON missing",
    "apps: Downloads, Documents and Pictures exist": "DOWNLOAD /home/tester$",
    "apps: the terminal draws text and Nerd Font icons with the shipped font": "loaded: DejaVuSansMono",
    "apps: the user's own monospace font wins": "loaded: DejaVuSansMono",
    "apps: Firefox draws Japanese, Arabic and code in the right fonts": "FAIL monospace",
}

# The user's own Niri setting, there before the first login like dotfiles. niri_layers checks it wins.
user("mkdir -p ~/.config/niri && cp /etc/nuxos-test/niri-overrides.kdl ~/.config/niri/overrides.kdl")
graphical_login("boot1")
check("boot1: the user can edit config.kdl, and delete a starter file",
      "exec 2>&1; f=~/.config/niri/config.kdl; echo '// mine' >>$f && niri validate -c $f && "
      "mv ~/.bash_profile ~/kept && systemctl --user restart nuxos-skel && [ ! -e ~/.bash_profile ] && mv ~/kept ~/.bash_profile")
check("session: dms, dsearch, dcal, dfiles user units",
      "systemctl --user is-active dms.service dsearch.service dcal.service dfiles.service",
      ok=lambda s, o: o.split() == ["active"] * 4)  # it exits with 0 if any of them is
check("fonts: fc-match table", "/etc/nuxos-test/guest/fonts.sh")
keyring("boot1")

# A real client: GTK4 forced onto the portal, Ctrl+O.
# (A bare gdbus OpenFile with no parent window reaches dfiles but never shows a dialog.)
user("echo nuxos-picked >~/nuxos-pick.txt")
user("niri msg action spawn -- env GDK_DEBUG=portals gnome-text-editor")
user("/etc/nuxos-test/guest/wait-window 'org.gnome.TextEditor' 30")
settle(5, "the editor takes shortcuts some time after its window opens")
machine.send_key("ctrl-o")
# Floating, by the rule in niri/session.kdl; folder windows tile.
_, chooser = check("portal: Ctrl+O in GTK opens the Dux Files chooser",
                   "/etc/nuxos-test/guest/wait-window '^dev\\.duxlabs\\.files\\.chooser$|portal' 45", timeout=120,
                   ok=lambda s, o: '"app_id":"dev.duxlabs.files.chooser"' in o and '"is_floating":true' in o)
shot("boot1-portal")
if "dev.duxlabs.files.chooser" in chooser:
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
          ok=lambda s, o: "nuxos-pick" in o,
          unproven="it needs Dux Files' chooser, which the control for the check above takes away")
    shot("boot1-portal-picked")
close_windows()

# Light/dark: Dux toggle must reach GTK (gsettings + portal) and Qt (Dux Files pixels).
user("niri msg action spawn -- gnome-text-editor; niri msg action spawn -- dfiles; "
     "/etc/nuxos-test/guest/wait-window org.gnome.TextEditor 30; /etc/nuxos-test/guest/wait-window '^dev\\.duxlabs\\.files$' 30")
seen = ""
for mode in ("light", "dark"):
    user(f"dms ipc call theme {mode}")
    for _ in range(5):  # GTK and Qt follow a few seconds later, but a missing portal stays missing
        _, out = user("gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop "
                      "--method org.freedesktop.portal.Settings.ReadOne org.freedesktop.appearance color-scheme 2>&1")
        lum, focused = {}, {}
        for app in ("org.gnome.TextEditor", "dev.duxlabs.files"):
            user(f"niri msg action focus-window --id $(niri msg -j windows | jq '[.[]|select(.app_id==\"{app}\")][0].id')")
            settle(2, "the window draws its new theme")
            # Measure only the window asked for: if it never opened, the screen shows another
            # app, which mustn't stand in for it. -1 fails theme_ok.
            focused[app] = user("niri msg -j focused-window | jq -r .app_id")[1].strip()
            lum[app] = round(luminance(shot(f"theme-{mode}-{app}")), 1) if focused[app] == app else -1
        if theme_ok(mode, out, lum) or "Error" in out:
            break
    seen += f"{mode}: {out.strip()} lum={lum} focused={focused}\n"
    if not (ok := theme_ok(mode, out, lum)):
        break
record("theme: Dux's light/dark toggle reaches the portal, GTK and Qt", "pass" if ok else "fail", seen)

user("dms ipc call settings set niriLayoutGapsOverride 12")
niri_layers("boot1")
# What Dux's keybind editor runs to delete a shortcut and to give one another key.
check("keybinds: a stock shortcut can be deleted and moved in Dux",
      "keys() { dms keybinds show niri | jq -r '[.binds[][].key | select(IN(\"Mod+M\", \"Mod+T\", \"Mod+F12\"))] | sort | join(\" \")'; }; "
      "echo before: $(keys); dms keybinds remove niri Mod+M; "
      "dms keybinds set niri Mod+F12 'spawn xdg-terminal-exec' --replace-key Mod+T; "
      "echo after: $(keys); niri validate",
      ok=lambda s, o: s == 0 and "before: Mod+M Mod+T\n" in o and "after: Mod+F12\n" in o)
# Where one isn't, the matching page of Dux's Settings changes nothing and offers to edit config.kdl.
check("Dux finds each of its Niri files included",
      "cd ~/.config/niri/dms && for f in *.kdl; do echo $f $(dms config resolve-include niri $f); done",
      ok=lambda s, o: s == 0 and "binds.kdl" in o and all('"included":true' in l for l in o.splitlines()))
# "Stop managing" in Dux's Settings comments the line out, and does nothing if there is none.
check("Dux's Niri files are off without their lines in config.kdl",
      "h=$(mktemp -d); mkdir $h/.config && cp -rL ~/.config/niri $h/.config/ && cd $h/.config/niri && "
      "sed -i '/\"dms\\//d' config.kdl && cd dms && for f in *.kdl; do echo $f $(HOME=$h dms config resolve-include niri $f); done",
      ok=lambda s, o: s == 0 and "binds.kdl" in o and all('"included":false' in l for l in o.splitlines()))
# Late, so that units which fail some time after login count.
no_failed_units("boot1")
