# The live session: NuxOS's own desktop, from the same module and nixpkgs as the installed system.
{ config, lib, pkgs, nuxos, calamaresPkgs, ... }:
let
  noVolumes = "activation/volume_list = []";
  json = name: value: pkgs.writeText name (builtins.toJSON value);
  # Starter files, which NuxOS's nuxos-skel copies into the home directory before Niri starts.
  skel = lib.mapAttrs' (path: source: lib.nameValuePair "nuxos/skel/${path}" { inherit source; });
  drawsInHardware = pkgs.runCommandCC "draws-in-hardware" { buildInputs = with pkgs; [ libgbm libglvnd ]; } ''
    mkdir -p $out/bin
    $CC -O2 -Wall -Werror ${./live/draws-in-hardware.c} -lgbm -lEGL -o $out/bin/draws-in-hardware
  '';
  session = pkgs.writeShellApplication {
    name = "nuxos-live-session";
    runtimeInputs = [ pkgs.cage drawsInHardware ];
    # niri-session, bash and systemctl come from the system, as in any login.
    text = builtins.readFile ./live/session.sh;
  };
in
{
  imports = map (name: "${nuxos}/modules/nuxos/${name}.nix") [ "desktop" "fonts" ];

  # The installed system's kernel, whose modules and firmware are on the stick anyway. ZFS often
  # doesn't build for the newest one.
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.supportedFilesystems.zfs = false;

  # A pair that works together (flake.nix), with the helper that Calamares changes disks through.
  nixpkgs.overlays = lib.mkBefore [ (final: _: {
    inherit (calamaresPkgs) calamares;
    calamares-nixos-extensions = calamaresPkgs.calamares-nixos-extensions.override { inherit (final) glibcLocales; };
  }) ];
  programs.partition-manager.package = calamaresPkgs.kdePackages.partitionmanager;
  # KPMcore runs only its own nixpkgs' mkfs.fat, cryptsetup and so on. Their paths are UTF-16 in its
  # library, where Nix doesn't see them, but its postPatch leads to a list of them.
  system.extraDependencies = [ (pkgs.writeText "kpmcore-tools" calamaresPkgs.kdePackages.kpmcore.postPatch) ];

  # Trying the stick must not write to the machine's disks. By itself Linux finishes the
  # synchronization of a RAID that was interrupted, unless RAIDs start read-only, until the first
  # write to them. They still run, so that the wizard sees that their disks are in use. bcache
  # has no such mode: finding one replays its journal and writes its data back.
  boot.kernelParams = [ "md_mod.start_ro=1" ];
  boot.bcache.enable = false;
  # Nor do the RAIDs of the firmware, Intel's and DDF, whose synchronization goes on at once. So
  # they aren't started, and nuxoscheck refuses their disks, which then look like ordinary ones.
  boot.swraid.mdadmConf = "AUTO -imsm -ddf";
  # Activating an LVM volume can roll it back to a snapshot, or synchronize its mirror. Empty, this
  # list allows none, neither to udev, already in the initrd, nor to Calamares, which tries each.
  # The wizard still sees that the disk is in use. The running system gets the list below.
  boot.initrd.systemd.contents."/etc/lvm/lvm.conf".text = noVolumes;

  # A hibernated NuxOS or NixOS keeps the place of its session in an EFI variable. This service takes
  # it for the stick's own and stale, and deletes it. Then the session is lost.
  systemd.services.systemd-hibernate-clear.enable = false;

  # The way out of a black screen: the firmware's picture, without any graphics driver.
  specialisation.basic-graphics.configuration = {
    # The menu cuts longer names off.
    isoImage.appendToMenuLabel = "";
    isoImage.configurationName = "(if the screen stays black)";
    boot.kernelParams = [ "nomodeset" ];
  };

  # No login screen. greetd starts the session again if it ends.
  services.displayManager.dux-greeter.enable = lib.mkForce false;
  services.greetd = {
    enable = true;
    settings.default_session = { user = "nixos"; command = lib.getExe session; };
  };
  # Not before the graphics drivers are loaded: they remove the firmware's picture, and a Niri that
  # started on it stays black (niri-wm/niri#4647).
  systemd.services.greetd = { wants = [ "systemd-udev-settle.service" ]; after = [ "systemd-udev-settle.service" ]; };

  # For a screen reader, and the VM tests read the wizard through it.
  services.gnome.at-spi2-core.enable = true;

  # Nothing here installs, plans or searches files.
  programs.dux-files.enable = lib.mkForce false;
  programs.dux-calendar.enable = lib.mkForce false;
  programs.dux-search.enable = lib.mkForce false;
  xdg.portal.config.niri."org.freedesktop.impl.portal.FileChooser" = lib.mkOverride 40 [ "gtk" ];

  environment.etc = { "lvm/lvm.conf".text = noVolumes; } // skel {
    ".config/niri/overrides.kdl" = ./live/niri.kdl;
    # The starter settings of an installed system lock the screen. Here nothing may: the live user
    # has no password, and the lock screen doesn't say that Enter alone unlocks it.
    ".config/dms/config.d/00-nuxos-lock.json" = lib.mkForce (json "no-lock.json" { });
    # A settings file keeps Dux's welcome window away, and this one its "What's new" window.
    ".config/dms/.changelog-${lib.versions.majorMinor config.programs.dux-shell.package.version}" = json "seen" true;
    ".config/dms/settings.json" = json "settings.json" {
      barConfigs = [{
        id = "default"; name = "Main Bar"; enabled = true; position = 0;
        screenPreferences = [ "all" ]; showOnLastDisplay = true;
        leftWidgets = [ "launcherButton" "appsDock" ];
        centerWidgets = [ "clock" ];
        # What an install may need: Wi-Fi (in the control center) and the keyboard's layout.
        rightWidgets = [ "systemTray" "keyboard_layout_name" "battery" "controlCenterButton" ];
      }];
      # Without this Dux shows its dock, which here has only a second launcher button.
      dockConfigs = [{ id = "dock"; name = "Dock"; enabled = false; }];
    };
    ".local/state/dms/session.json" = json "session.json" {
      barPinnedApps = [ "calamares" "gparted" "firefox" "Alacritty" ];
      showConfigReloadToast = false; # it would cover the wizard's picture of each layout picked
    };
  };

  # Apps that need root (Calamares, GParted) run as root on the user's X server, which has no
  # password file to hand them.
  systemd.user.services.live-root-windows = {
    description = "Let root's apps open windows";
    wantedBy = [ "graphical-session.target" ];
    after = [ "niri.service" ];
    before = [ "app-calamares@autostart.service" ];
    serviceConfig = { Type = "oneshot"; ExecStart = "${lib.getExe pkgs.xhost} +si:localuser:root"; };
  };

  # Calamares sets the layout the user picks for GNOME, in dconf. Tell Niri, which doesn't look there.
  programs.dconf.enable = true;
  # A session variable, because it also has to reach the gsettings that Calamares runs with sudo.
  environment.sessionVariables.NIX_GSETTINGS_OVERRIDES_DIR =
    "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}/glib-2.0/schemas";
  systemd.user.services.live-keyboard = {
    description = "Use the keyboard layout chosen in the installer";
    wantedBy = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    path = [ pkgs.glib ];
    script = builtins.readFile ./live/keyboard.sh;
  };
}
