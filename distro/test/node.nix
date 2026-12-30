# The VM shared by the test suites: NuxOS (the distro module), the host template filled
# in for a generic test machine, and harness inputs.
{ lib, pkgs, ... }: {
  imports = [ ../modules/nuxos (import ./host.nix { }) ];
  virtualisation = {
    memorySize = 4096; # bench/run-suites.sh asks the gate for as much
    cores = 8;
    diskSize = 20480; # sparse qcow2 on the host; keep well under host free space
    resolution = { x = 1920; y = 1080; };
    # GL-capable QEMU so runs can pick a virgl display through QEMU_OPTS (bench/run-suites.sh).
    qemu.package = lib.mkForce pkgs.qemu_kvm;
  };
  environment.etc."nuxos-test/guest".source = ./guest;
  environment.systemPackages = with pkgs; [ grim jq ]; # harness tools
}
