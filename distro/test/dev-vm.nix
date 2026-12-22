# The warm VM for trying one change (bench/dev-vm.sh): the distro and desktop suites' machines in one.
let machine = suite: (import suite { }).nodes.machine;
in {
  name = "nuxos-dev-vm";
  nodes.machine = { lib, ... }: {
    imports = [ (machine ./distro.nix) (machine ./desktop.nix) ];
    # Only the rebuild checks use it, and it means evaluating the system twice. Without one, a
    # test machine doesn't get switch-to-configuration unless it asks.
    specialisation = lib.mkForce { };
    system.switch.enable = true;
    virtualisation.memorySize = lib.mkForce 3072; # bench/dev-vm.sh asks the gate for as much
  };
  extraPythonPackages = p: [ p.pillow ];
  skipTypeCheck = true;
  globalTimeout = 24 * 3600;
  testScript = builtins.readFile ./dev-vm.py;
}
