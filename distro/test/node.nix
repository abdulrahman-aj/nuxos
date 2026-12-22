# The VM shared by the test suites: NuxOS (the distro module), the host template filled
# in for a generic test machine, and harness inputs.
{ lib, pkgs, ... }: {
  imports = [ ../modules/nuxos ./host.nix ];
  virtualisation = {
    memorySize = 8192; # the host keeps room for other VMs; never more than 8 GiB
    cores = 8;
    diskSize = 20480; # sparse qcow2 on the host; keep well under host free space
    resolution = { x = 1920; y = 1080; };
    # GL-capable QEMU so runs can pick a virgl display through QEMU_OPTS (bench/run-test.sh).
    qemu.package = lib.mkForce pkgs.qemu_kvm;
  };
  # The only home setup the suites give their user: a mise manifest of agent CLIs.
  environment.etc."nuxos-test/home".source = ./fixture/home;
  environment.etc."nuxos-test/guest".source = ./guest;
  environment.systemPackages = with pkgs; [ grim jq file ]; # harness tools
}
