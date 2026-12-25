# The notification about a NuxOS update, against a "GitHub" served inside the VM and a stand-in for
# Dux that logs what it's asked to show. It needs no network, so `nix flake check` runs it.
{
  name = "nuxos-update-notice";
  nodes.machine = { lib, pkgs, ... }: {
    imports = [ ../modules/nuxos/update-notice.nix ];
    # The way to turn it off that the module and the README give.
    specialisation.off.configuration.systemd.user.timers.nuxos-update-notice.enable = false;
    system.switch.enable = true; # off in test VMs
    # A fixed time, hours before the timer is due. test/generations.nix says why rtc_cmos.
    virtualisation.qemu.options = [ "-rtc base=2027-01-05T13:00:00" ];
    boot.initrd.kernelModules = [ "rtc_cmos" ];
    # The same, with less waiting.
    systemd.user.timers.nuxos-update-notice.timerConfig.RandomizedDelaySec = lib.mkForce 0;
    systemd.user.services.nuxos-update-notice = {
      serviceConfig.RestartSec = lib.mkForce "5s";
      startLimitBurst = lib.mkForce 1000; # the test starts it more often than the timer does
    };

    users.users.tester = { isNormalUser = true; extraGroups = [ "wheel" ]; linger = true; };
    systemd.user.targets.test-session = { wantedBy = [ "default.target" ]; bindsTo = [ "graphical-session.target" ]; };
    systemd.user.services.notifications = {
      wantedBy = [ "graphical-session.target" ];
      serviceConfig = {
        Type = "dbus";
        BusName = "org.freedesktop.Notifications";
        ExecStart = "${pkgs.python3.withPackages (p: [ p.python-dbusmock ])}/bin/python3 -um dbusmock --template notification_daemon --logfile %h/notifications";
      };
    };

    programs.git = {
      enable = true;
      config = { url."git://localhost/".insteadOf = "https://github.com/"; safe.directory = "*"; };
    };
    services.gitDaemon = { enable = true; basePath = "/srv"; exportAll = true; };
    systemd.tmpfiles.rules = [ "d /srv 0755 root root" ];
  };
  testScript = builtins.readFile ./update-notice.py;
}
