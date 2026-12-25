# Distro checks on the host template filled in for a generic test machine: Dux comes up,
# the Bluetooth, rtkit and UPower services run, no unit fails, the agents and uv work in
# every launch context, and real key presses reach Dux's binds. Test harness only.
{
  name = "nuxos-distro";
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
      imports = [ ./node.nix ];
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
  testScript = builtins.readFile ./common.py + builtins.readFile ./setup.py + builtins.readFile ./distro.py;
}
