# The NuxOS desktop: Niri, the Dux shell, greeter, files, calendar and search, with
# Niri's config in layers, portals and input.
{ lib, pkgs, ... }:
let
  # Dux's own Niri config and stock binds, from the dux-shell source nixpkgs builds, so
  # they always match the installed shell (`dms setup` deploys the same embedded files).
  dux = "${pkgs.dux-shell.src}/core/internal/config/embedded";
  session = pkgs.replaceVars ./niri/session.kdl { lidClose = ./niri/lid-close.sh; };
  # What stays out of the home, so that updates change it: Dux's niri.kdl and NuxOS's own part, in
  # its own file because a section can't be twice in one. If Niri rejects it, the build fails;
  # at login, Niri would ignore the user's whole config.
  niriDefaults = pkgs.runCommand "nuxos-niri-defaults.kdl" { } ''
    sed '/^include .*"dms\//d' ${dux}/niri.kdl > $out
    echo 'include "${session}"' >> $out
    ${lib.getExe pkgs.niri} validate -c $out
  '';
  # The user's config.kdl, a starter file. The includes of the files that Dux writes are here, as
  # `dms setup` has them, because Dux's Settings read and edit those lines: "Stop managing" comments
  # one out. The list is Dux's own, plus windowrules.kdl and wpblur.kdl, which Dux writes but leaves
  # out of it. When Dux adds a file, its Settings offer to add the line to an existing config.kdl.
  niriConfig = pkgs.runCommand "nuxos-niri-config.kdl" { } ''
    substitute ${./niri/config.kdl} $out --replace-fail @duxIncludes@ "$(grep '^include .*"dms/' ${dux}/niri.kdl)"
  '';
  # The full stock set: launcher, overview, windows, workspaces, screenshots, media and
  # brightness keys. A starter file, as `dms setup` has it: Dux's keybind editor can delete or
  # move only what is in the user's dms/binds.kdl, and Niri can't unbind a key. So an update
  # doesn't change the binds of a user who has the file.
  niriBinds = pkgs.runCommand "nuxos-niri-binds.kdl" { } ''
    substitute ${dux}/niri-binds.kdl $out --replace-fail '{{TERMINAL_COMMAND}}' xdg-terminal-exec
  '';
in
{
  programs.niri = { enable = true; useNautilus = false; };
  # A new Dux starts at the next login. Restarting it during a switch would kill the terminal its
  # updater opened, and `nuxos update` in it, halfway.
  programs.dux-shell = { enable = true; systemd.restartIfChanged = false; };
  # While the screen is locked and off, Dux 2.2's render control with Niri 26.04 leaks graphics
  # memory until the kernel kills programs (duxlabs-dev/dux-shell#4705). Niri's next release fixes
  # it and ends this by itself; then delete this. Not Dux's own setting, which would stay behind.
  systemd.user.services.dms.environment = lib.mkIf (!lib.versionOlder "26.04" pkgs.niri.version) {
    QS_DISABLE_RENDER_CONTROL = "1";
  };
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

  # Every user's config.kdl includes this path. If it ever goes away, Niri rejects their whole config.
  environment.etc."nuxos/niri/defaults.kdl".source = niriDefaults;
  # Starter files, copied once at login if the user has none (nuxos-skel.sh). Only for what can't be
  # in /etc: Dux finds Niri's config.kdl, its binds and its own settings only in the home directory.
  # A user unit, not tmpfiles: per-user tmpfiles can't be derived from users.users
  # (NixOS implements them as users.users.<name>.packages), and plain user tmpfiles rules
  # also run for the dms-greeter system user, whose home isn't writable.
  environment.etc."nuxos/skel/.config/niri/config.kdl".source = niriConfig;
  environment.etc."nuxos/skel/.config/niri/dms/binds.kdl".source = niriBinds;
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
  # need that button.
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
    path = with pkgs; [ coreutils findutils gnugrep diffutils ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.bash}/bin/bash ${./nuxos-skel.sh} /etc/nuxos/skel";
      StateDirectory = "nuxos"; # ~/.local/state/nuxos
    };
  };

  # At login and after each switch, so that Dux's launcher shows a new app at once and drops a removed one.
  # Dux doesn't notice a new /run/current-system, but looks at all apps again when this folder changes.
  # It only watches the folder if it's there when Dux starts.
  system.userActivationScripts.nuxos-launcher = "mkdir -p ~/.local/share/applications && touch ~/.local/share/applications";
  systemd.user.services.nixos-activation.before = [ "niri.service" ];

  # Qt settings for Qt apps: user services and, through niri.service, everything Niri
  # spawns get them from the user manager (environment.d). Not
  # sessionVariables: those go through PAM into the greeter too, where Qt's gtk3 theme asks
  # the portal for the colour scheme at startup, and the greeter's portal start fails
  # because its graphical-session.target never starts ("Dependency failed for Portal
  # service"). Dux's own apps set gtk3 themselves when unset.
  # Qt makes a bold that comes from a variable font, such as Noto Sans, bold a second time. The last
  # line stops that. Fonts without a bold of their own, for a few scripts and symbols, then have none
  # in Qt apps. Delete it once https://qt-project.atlassian.net/browse/QTBUG-136353 is fixed and released.
  environment.etc."environment.d/90-nuxos-qt.conf".text = ''
    QT_QPA_PLATFORM=wayland;xcb
    QT_QPA_PLATFORMTHEME=gtk3
    QT_QPA_PLATFORMTHEME_QT6=gtk3
    QT_NO_SYNTHESIZED_BOLD=1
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
    ffmpeg-headless ffmpegthumbnailer # Dux's video wallpapers and its launcher's video previews
    glycin-thumbnailer # Dux Files' thumbnails of HEIC, AVIF and JPEG XL images
    smartmontools # the full SMART report on Dux's disk page, which runs it with pkexec
    xdg-user-dirs # creates Downloads, Documents and the rest at login
    dux-gop # the dgop command, for terminals and scripts. Dux itself has the same built in
  ];
}
