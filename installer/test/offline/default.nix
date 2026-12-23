# Fails, naming the packages, if installing one of these machines from the ISO would need the
# network. `nix build .#checks.x86_64-linux.offline -L` shows the result for each machine.
#
# The stick's contents have to exist, so the first run downloads or builds them, as building the
# ISO does. It doesn't build the ISO.
{ pkgs, host, storeContents }:
let
  inherit (pkgs) lib;
  # What the installer writes for a machine: the answers from the wizard, and the settings
  # that nixos-generate-config adds for hardware it finds.
  settings = locale: layout: variant: {
    i18n = { defaultLocale = lib.mkForce locale; extraLocaleSettings = lib.mkForce { LC_TIME = locale; }; };
    services.xserver.xkb = { layout = lib.mkForce layout; variant = lib.mkForce variant; };
    swapDevices = [ { device = "/swapfile"; size = 32 * 1024; options = [ "nofail" ]; } ];
  };
  disk.boot.initrd.luks.devices.luks-test.device = "/dev/disk/by-uuid/test";
  metal = cpu: { config, modulesPath, ... }: {
    imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];
    boot.kernelModules = [ "kvm-${cpu}" ];
    boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "ahci" "usbhid" "usb_storage" "sd_mod" ];
    hardware.cpu.${cpu}.updateMicrocode = config.hardware.enableRedistributableFirmware;
  };
  nvidia.services.xserver.videoDrivers = [ "nvidia" ];

  # Settings that add packages independently of each other share a machine, because each machine
  # takes 5 seconds to evaluate.
  machines = {
    vm.modules = [ ({ modulesPath, ... }: { imports = [ (modulesPath + "/profiles/qemu-guest.nix") ]; }) ];
    amd.modules = [ (metal "amd") (settings "ar_JO.UTF-8" "us,ara" ",") { boot.swraid.enable = true; } ];
    intel.modules = [ (metal "intel") (settings "de_DE.UTF-8" "de" "nodeadkeys")
      ({ modulesPath, ... }: {
        imports = [ (modulesPath + "/hardware/network/broadcom-43xx.nix") ];
        hardware.cpu.intel.npu.enable = true;
        networking.enableIntel2200BGFirmware = true;
      }) ];

    nvidia = {
      modules = [ (metal "amd") nvidia ];
      needsNetwork = "NVIDIA's license allows distributing only unmodified files, and nixpkgs patches them";
    };
    nvidia-legacy = {
      modules = [ (metal "intel") nvidia ({ pkgs, ... }: {
        hardware.nvidia.branch = "legacy_580";
        boot.kernelPackages = pkgs.linuxPackages;
      }) ];
      needsNetwork = "NVIDIA's license allows distributing only unmodified files, and nixpkgs patches them";
    };
    virtualbox = {
      modules = [ { virtualisation.virtualbox.guest.enable = true; } ];
      needsNetwork = "a VM gets its network from its host, and only this kind needs these guest additions";
    };
    hyperv.modules = [ { virtualisation.hypervGuest.enable = true; } ];
  };
  # Only the .drv files: with its usual context, a drvPath would have the machine itself built.
  drv = m: builtins.unsafeDiscardOutputDependency
    (host.extendModules { modules = [ disk ] ++ m.modules; }).config.system.build.toplevel.drvPath;
in
pkgs.runCommand "offline-installs" {
  nativeBuildInputs = [ pkgs.nix pkgs.python3 ];
  machines = builtins.toJSON (lib.mapAttrs (_: m: { drv = drv m; needsNetwork = m.needsNetwork or null; }) machines);
  stick = pkgs.closureInfo { rootPaths = storeContents; };
} ''
  python3 -I ${./check.py}
  touch $out
''
