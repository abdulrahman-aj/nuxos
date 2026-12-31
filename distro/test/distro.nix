# Distro checks on the host template filled in for a generic test machine: Dux comes up,
# no unit fails, programs made for other distributions run, and real key presses reach Dux's
# binds. Test harness only.
{
  name = "nuxos-distro";
  nodes.machine = { pkgs, ... }:
    let
      # A program as other distributions build them: it looks for its loader and libstdc++ where
      # NixOS has neither.
      foreign = pkgs.runCommandCC "foreign-program" { } ''
        mkdir -p $out/bin
        echo '#include <iostream>
        int main() { std::cout << "a foreign program runs" << std::endl; }' >main.cc
        c++ main.cc -o $out/bin/foreign-program -Wl,--dynamic-linker=/lib64/ld-linux-x86-64.so.2
        patchelf --remove-rpath $out/bin/foreign-program
      '';
    in
    {
      imports = [ ./node.nix ];
      # A sound card for PipeWire, so the volume key has a sink to step.
      virtualisation.qemu.options = [ "-audiodev none,id=snd0" "-device intel-hda" "-device hda-duplex,audiodev=snd0" ];
      environment.systemPackages = [ foreign pkgs.nodejs ]; # guest/friction.sh
      # A lid, and a logind that never reacts to it: as in a laptop's first 30 seconds after a resume,
      # but without a limit, so that a slow host can't miss them.
      services.logind.settings.Login.HoldoffTimeoutSec = "1h";
      systemd.services.lid = {
        wantedBy = [ "multi-user.target" ];
        script = "rm -f /run/lid; mkfifo /run/lid; exec ${pkgs.python3.withPackages (p: [ p.evdev ])}/bin/python3 ${./guest/lid.py} <>/run/lid";
      };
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
  testScript = builtins.readFile ./common.py + builtins.readFile ./distro.py;
}
