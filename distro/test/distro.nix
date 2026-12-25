# Distro checks on the host template filled in for a generic test machine: Dux comes up,
# the Bluetooth, rtkit and UPower services run, no unit fails, the agents and uv work in
# every launch context, and real key presses reach Dux's binds. Test harness only.
# `negative = true` is the negative control: it breaks what boot 1 checks, and passes only if
# exactly those checks fail, each in the way that distro.py's CONTROLS says.
{ negative ? false }:
{
  name = if negative then "nuxos-distro-negative" else "nuxos-distro";
  nodes.machine = { lib, pkgs, ... }:
    let
      # BlueZ's controller emulator, test only: QEMU has no Bluetooth device, and
      # bluetooth.service only starts once a controller appears.
      btvirt = pkgs.bluez.overrideAttrs (old: {
        configureFlags = old.configureFlags ++ [ "--enable-testing" ];
        postInstall = (old.postInstall or "") + "\ninstall -Dm755 emulator/btvirt $out/bin/btvirt\n";
        doCheck = false;
      });
    in
    {
      imports = [ ./node.nix (lib.mkIf negative {
        environment.etc."nuxos-test/negative".text = "";
        # No stock binds: the three key checks.
        environment.etc."nuxos/niri/binds.kdl".source = lib.mkForce (pkgs.writeText "no-binds.kdl" "");
        # No Qt theme from NuxOS for Qt apps (Dux's own apps default to gtk3 regardless).
        environment.etc."environment.d/90-nuxos-qt.conf".enable = lib.mkForce false;
        # Each day-one default taken away, as if NuxOS had never set it.
        services.xserver.xkb.layout = lib.mkForce "us";
        environment.etc."flatpak/remotes.d/flathub.flatpakrepo".enable = lib.mkForce false;
        environment.etc."nuxos/skel/.bash_profile".enable = lib.mkForce false;
        environment.etc."nuxos/skel/.config/dms/config.d/00-nuxos-lock.json".text = lib.mkForce (builtins.toJSON {
          lockBeforeSuspend = false;
          acLockTimeout = 0;
          batteryLockTimeout = 0;
          acPostLockMonitorTimeout = 0;
          batteryPostLockMonitorTimeout = 0;
          batterySuspendTimeout = 0;
        });
        networking.networkmanager.settings.main.firewall-backend = "nftables"; # its default
        # Starter files as links into /etc, where Dux can't store a changed setting.
        systemd.user.services.nuxos-skel.serviceConfig.ExecStart = lib.mkForce "${pkgs.coreutils}/bin/cp -rsT /etc/nuxos/skel %h";
        # A lock screen that doesn't take the password, and a service that can't start.
        security.pam.services.dankshell.unixAuth = false;
        systemd.services.rtkit-daemon.serviceConfig.ExecStart = lib.mkForce [ "" "${pkgs.coreutils}/bin/false" ];
        services.power-profiles-daemon.enable = false;
        environment.etc.npmrc.text = lib.mkForce "";
        # The greeter portal bug's mechanism: a client in the greeter's session activates the
        # portal, whose start then fails there. "-": the client's own failure is beside the point.
        systemd.user.services.nuxos-greeter-portal = {
          wantedBy = [ "default.target" ];
          after = [ "dbus.socket" ];
          unitConfig.ConditionUser = "dms-greeter";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "-${pkgs.glib}/bin/gdbus call --session --timeout 30 --dest org.freedesktop.portal.Desktop "
              + "--object-path /org/freedesktop/portal/desktop --method org.freedesktop.portal.Settings.ReadOne "
              + "org.freedesktop.appearance color-scheme";
          };
        };
      }) ];
      boot.kernelModules = [ "hci_vhci" ];
      environment.etc."nuxos-test/udhcpc".source = lib.getExe' pkgs.busybox "udhcpc"; # guest/hotspot.sh
      systemd.services.btvirt = {
        description = "Virtual Bluetooth controller (test only)";
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${btvirt}/bin/btvirt -l1";
      };
      # A sound card for PipeWire, so the volume key has a sink to step.
      virtualisation.qemu.options = [ "-audiodev none,id=snd0" "-device intel-hda" "-device hda-duplex,audiodev=snd0" ];
      services.openssh.enable = true;
      # Whether Dux has locked the session by the time the machine goes to sleep: logind starts
      # this target once apps have released their sleep delays, before it suspends.
      systemd.services.lock-at-sleep = {
        wantedBy = [ "sleep.target" ];
        before = [ "sleep.target" ];
        serviceConfig = { Type = "oneshot"; StandardOutput = "truncate:/run/lock-at-sleep"; };
        script = "/run/wrappers/bin/su - tester -c '. /etc/nuxos-test/guest/session-env; dms ipc call lock isLocked'";
      };
    };
  extraPythonPackages = p: [ p.pillow ];
  # QMPSession.send is annotated dict[str, str]; input-send-event needs nested lists.
  skipTypeCheck = true;
  testScript = builtins.readFile ./common.py + builtins.readFile ./setup.py + builtins.readFile ./predicates.py + builtins.readFile ./distro.py;
}
