# The disk password on a real boot: a VM with an encrypted disk, firmware graphics and, like real
# machines, no graphics driver in the initrd. It needs no network, so `nix flake check` runs it.
{ lib, ... }: {
  name = "nuxos-disk-password";
  nodes.machine = { pkgs, ... }: {
    imports = [ ../modules/nuxos/plymouth.nix ./disk-image.nix ];
    # A layout that types other letters than the default one, which a prompt could fall back to.
    services.xserver.xkb.layout = "de";
    console.useXkbConfig = true; # desktop.nix, in NuxOS
    boot.loader.systemd-boot.enable = true;
    boot.kernelPackages = pkgs.linuxPackages_latest; # hardware.nix, in NuxOS
    # Plymouth shows only text while the kernel logs to a serial port, as it does for the test driver.
    boot.kernelParams = [ "plymouth.ignore-serial-consoles" ];
    environment.systemPackages = [ pkgs.cryptsetup ];
    virtualisation = {
      emptyDiskImages = [ 512 ];
      useBootLoader = true;
      useEFIBoot = true;
      mountHostNixStore = true; # for a root file system without a system on it
      # A size at which Plymouth waits for a graphics driver unless told otherwise.
      qemu.options = [ "-device VGA,xres=1024,yres=768" ];
    };
    specialisation.encrypted.configuration = {
      boot.initrd.luks.devices = lib.mkVMOverride { cryptroot.device = "/dev/vdb"; };
      virtualisation.rootDevice = "/dev/mapper/cryptroot";
      boot.initrd.systemd.services.panic-on-fail.enable = false; # tests crash instead of an emergency screen
    };
  };
  extraPythonPackages = p: [ p.pillow ];
  skipTypeCheck = true;
  testScript = { nodes, ... }: ''
    ENCRYPTED = "${nodes.machine.specialisation.encrypted.configuration.system.build.toplevel}"
  '' + builtins.readFile ./disk-password.py;
}
