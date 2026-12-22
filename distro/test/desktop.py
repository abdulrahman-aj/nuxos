# Desktop suite (test/desktop.nix): parity, portal, theme, settings, then reboot, rebuild
# and the default apps. Like the distro suite, it fails unless exactly the expected checks
# fail. The negative control stops after the portal check, the one it breaks; desktop-rest.py
# is everything after that.
DESKTOP_NEGATIVE_FAILS = {"portal: Ctrl+O in GTK opens the Dux Files chooser"}

# --- Check 2: desktop parity, first boot.
graphical_login("boot1")
seed_check("boot1", "first", [f"owner-mode={USER}:users 644", "writable=yes", "edit-valid=yes"])
keyring("boot1")
check("session: dms, dsearch, dcal, dfiles user units",
      "systemctl --user is-active dms.service dsearch.service dcal.service dfiles.service")
check("fonts: fc-match table", "/etc/nuxos-test/guest/fonts.sh")
# A real client, as Arch's probe uses Chromium: GTK4 forced onto the portal, Ctrl+O.
# (A bare gdbus OpenFile with no parent window reaches dfiles but never shows a dialog.)
user("echo nuxos-picked >~/nuxos-pick.txt")
user("niri msg action spawn -- env GDK_DEBUG=portals gnome-text-editor")
user("/etc/nuxos-test/guest/wait-window 'org.gnome.TextEditor' 30")
settle(5, "the editor takes shortcuts some time after its window opens")
machine.send_key("ctrl-o")
# Floating, by the rule in niri/session.kdl; folder windows tile.
check("portal: Ctrl+O in GTK opens the Dux Files chooser",
      "/etc/nuxos-test/guest/wait-window '^dev\\.duxlabs\\.files$' 45 | grep '\"is_floating\":true' && "
      "grep -h FileChooser /etc/xdg/xdg-desktop-portal/niri-portals.conf", timeout=120)
shot("boot1-portal")
# Late, so that units which fail some time after login count.
no_failed_units("boot1")
