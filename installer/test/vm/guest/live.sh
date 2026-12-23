# Run once as root in the live session. Writes /run/vmtest, which defines:
#   start_installer DIR/  (re)start Calamares from DIR, with its widgets
#                           readable (guest/ui.py). It runs under pkexec as its launcher does;
#                           pkexec drops the display variables from any command it has no
#                           policy for, so they are passed on the command line.
#   ui                      run guest/ui.py from stdin, with the Python and typelibs on the ISO
set -e
typelibs=$(for l in DBus Atspi GLib; do dirname "$(ls /nix/store/*/lib/girepository-1.0/"$l"-*.typelib | head -1)"; done | paste -sd:)
for python in /nix/store/*-python3-3.*-env/bin/python3; do
  "$python" -c 'import gi' 2>/dev/null && break
done
cat >/run/vmtest <<END
# The accessibility bus's address. Asking for it also starts it, which Calamares doesn't.
bus() { systemd-run --quiet --user -M nixos@ --collect --pipe --wait busctl --user call org.a11y.Bus /org/a11y/bus org.a11y.Bus GetAddress | cut -d'"' -f2; }
start_installer() {
  pkill calamares || true
  while pgrep calamares >/dev/null; do sleep .1; done
  systemd-run --quiet --user -M nixos@ --collect /bin/sh -c 'exec pkexec env DISPLAY="\$DISPLAY" XAUTHORITY="\$XAUTHORITY" QT_LINUX_ACCESSIBILITY_ALWAYS_ON=1 AT_SPI_BUS_ADDRESS="\$1" "\$0"calamares' "\$1" "\$(bus)"
}
ui() { AT_SPI_BUS_ADDRESS=\$(bus) GI_TYPELIB_PATH=$typelibs $python -; }
END
