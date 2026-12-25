# The NuxOS desktop: Niri, the Dux shell, greeter, files, calendar and search, with
# Niri's config in layers, portals and input.
{ lib, pkgs, ... }:
let
  # Dux's own Niri config and stock binds, from the dux-shell source nixpkgs builds, so
  # they always match the installed shell (`dms setup` deploys the same embedded files).
  dux = "${pkgs.dux-shell.src}/core/internal/config/embedded";
  # Dux's niri.kdl without its relative includes (those resolve in
  # the user's config.kdl), then our input settings and the stock binds. Absolute include path: /etc entries are
  # store symlinks, so a relative one could resolve next to the store copy instead.
  niriDefaults = pkgs.runCommand "nuxos-niri-defaults.kdl" { } ''
    sed '/^include /d' ${dux}/niri.kdl > $out
    printf '\ninclude "/etc/nuxos/niri/%s.kdl"\n' input binds >> $out
  '';
  # The full stock set: launcher, overview, windows, workspaces, screenshots, media and
  # brightness keys. The user's dms/binds.kdl, which Dux creates empty and its keybind
  # editor writes, is included after this file, so the user's binds win.
  niriBinds = pkgs.runCommand "nuxos-niri-binds.kdl" { } ''
    substitute ${dux}/niri-binds.kdl $out --replace-fail '{{TERMINAL_COMMAND}}' xdg-terminal-exec
  '';
in
{
  programs.niri = { enable = true; useNautilus = false; };
  # A new Dux starts at the next login. Restarting it during a switch would kill the terminal its
  # updater opened, and `nuxos update` in it, halfway.
  programs.dux-shell = { enable = true; systemd.restartIfChanged = false; };
  # Niri's module turns GNOME Keyring on. Its daemon aborts now and then when a new client's first
  # call opens a session or reads a property, as Codex's does. D-Bus then starts another one, but
  # only the login passed on the password, so the user has to type it for the next app that needs
  # the keyring. This is upstream's merge request 112, unmerged in 51.1; drop it once a release has it.
  # https://gitlab.gnome.org/GNOME/gnome-keyring/-/merge_requests/112
  nixpkgs.overlays = [ (_: prev: {
    gnome-keyring = prev.gnome-keyring.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./gnome-keyring-register-client.patch ];
    });
  }) ];
  services.displayManager.dux-greeter = { enable = true; compositor.name = "niri"; };
  programs.dux-files = { enable = true; systemd.enable = true; portal.enable = true; };
  programs.dux-calendar = { enable = lib.mkDefault true; systemd.enable = true; };
  programs.dux-search.enable = lib.mkDefault true;
  # Open/Save go to Dux Files first, GTK as fallback. Niri's module sets "gtk" alone.
  xdg.portal.config.niri."org.freedesktop.impl.portal.FileChooser" = lib.mkForce [ "dfiles" "gtk" ];

  environment.etc."nuxos/niri/defaults.kdl".source = niriDefaults;
  environment.etc."nuxos/niri/input.kdl".source = ./niri/input.kdl;
  environment.etc."nuxos/niri/binds.kdl".source = niriBinds;
  environment.etc."nuxos/niri/session.kdl".source = ./niri/session.kdl;
  # Starter files, like Arch's /etc/skel: copied into each user's home at login where
  # nothing of the user's is in the way (nuxos-skel.sh), so later edits win, and so do
  # dotfiles that are in place before the first login. After it, Stow reports the copies as
  # conflicts and aborts until the user deletes them (README.md).
  # A user unit, not tmpfiles: per-user tmpfiles can't be derived from users.users
  # (NixOS implements them as users.users.<name>.packages), and plain user tmpfiles rules
  # also run for the dms-greeter system user, whose home isn't writable.
  environment.etc."nuxos/skel/.config/niri/config.kdl".source = ./niri/config.kdl;
  environment.etc."nuxos/skel/.bash_profile".source = ./bash_profile; # see friction.nix
  # Dux never locks by itself by default. Timeouts are in seconds. Dux merges config.d over
  # settings.json and writes a changed setting back to the file that set it, so its Settings
  # window can change these for good. That needs a writable copy, not a link into /etc.
  environment.etc."nuxos/skel/.config/dms/config.d/00-nuxos-lock.json".text = builtins.toJSON {
    lockBeforeSuspend = true;
    acLockTimeout = 600;
    batteryLockTimeout = 600;
    acPostLockMonitorTimeout = 60;
    batteryPostLockMonitorTimeout = 60;
    # Counts again from the lock, so an idle laptop suspends after 40 minutes in all.
    batterySuspendTimeout = 1800;
  };
  # Dux writes its colours for GTK 4 apps and Alacritty, but they only read them through these two
  # files. The GTK line is the one that "Apply GTK colors" in Dux's Settings adds; GTK 3 apps still
  # need that button. To opt out, empty gtk.css, because a deleted one comes back at the next login.
  environment.etc."nuxos/skel/.config/gtk-4.0/gtk.css".text = ''
    @import url("dank-colors.css");
  '';
  # Not in /etc/xdg, which Alacritty reads before ~/.config/alacritty.toml and ~/.alacritty.toml.
  environment.etc."alacritty/alacritty.toml".text = ''
    [general]
    import = ["~/.config/alacritty/dank-theme.toml"]
  '';
  systemd.user.services.nuxos-skel = {
    description = "Copy NuxOS starter files into the home directory";
    wantedBy = [ "default.target" ];
    before = [ "niri.service" ];
    unitConfig.ConditionUser = "!@system";
    path = [ pkgs.coreutils pkgs.findutils pkgs.jq ];
    serviceConfig = { Type = "oneshot"; ExecStart = "${pkgs.bash}/bin/bash ${./nuxos-skel.sh}"; };
  };

  # Qt settings for Qt apps: user services and, through niri.service, everything Niri
  # spawns get them from the user manager (environment.d). Not
  # sessionVariables: those go through PAM into the greeter too, where Qt's gtk3 theme asks
  # the portal for the colour scheme at startup, and the greeter's portal start fails
  # because its graphical-session.target never starts ("Dependency failed for Portal
  # service"). Dux's own apps set gtk3 themselves when unset.
  environment.etc."environment.d/90-nuxos-qt.conf".text = ''
    QT_QPA_PLATFORM=wayland;xcb
    QT_QPA_PLATFORMTHEME=gtk3
    QT_QPA_PLATFORMTHEME_QT6=gtk3
  '';
  environment.sessionVariables.TERMINAL = "xdg-terminal-exec";
  xdg.terminal-exec = { enable = true; settings.default = [ "Alacritty.desktop" ]; };

  # The console follows the keyboard layouts the host sets (templates/host).
  console.useXkbConfig = true;

  services.gvfs.enable = lib.mkDefault true;
  networking.networkmanager.enable = true;
  # For Dux's hotspot. By default NetworkManager lets a hotspot's guests in through an nftables table
  # of its own, but NixOS's firewall still drops their DHCP and DNS requests. This puts
  # NetworkManager's rules in the same chain, before NixOS's. It doesn't help a host that sets
  # networking.nftables.enable, whose firewall drops them either way.
  networking.networkmanager.settings.main.firewall-backend = lib.mkDefault "iptables";

  # pkexec, for Dux and other apps that ask for a password to run something as root. NixOS leaves it
  # out unless a desktop module, such as GNOME's, turns it on, and NuxOS uses none of them.
  security.polkit.enablePkexecWrapper = lib.mkDefault true;

  environment.systemPackages = with pkgs; [
    alacritty adw-gtk3 wl-clipboard xwayland-satellite
    libsecret glib # secret-tool and gsettings for the session
    # Qt looks icons up in the GTK theme, Adwaita by default. Without that theme it doesn't
    # fall back to hicolor, where apps put their icons, and the launcher shows letters.
    adwaita-icon-theme
    glycin-thumbnailer # Dux Files' thumbnails of HEIC, AVIF and JPEG XL images
    smartmontools # the full SMART report on Dux's disk page, which runs it with pkexec
    xdg-user-dirs # creates Downloads, Documents and the rest at login
  ];
}
