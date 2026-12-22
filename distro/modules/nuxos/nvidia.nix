# NVIDIA cards. A host names its driver with NixOS's own options, and the rest follows here:
#   services.xserver.videoDrivers = [ "nvidia" ];   any card the driver supports
#   hardware.nvidia.branch = "legacy_580";          Maxwell to Volta, such as GTX 9xx and 10xx
#   hardware.nvidia.prime.*BusId                    laptops with two GPUs. NixOS requires the IDs,
#                                                   but only X reads their values.
# The installer writes these for the card it finds. Cards older than that stay on nouveau: their
# last driver, 470, has no GBM, which Niri needs. Untested on hardware.
{ config, lib, ... }:
let
  cfg = config.hardware.nvidia;
  hybrid = cfg.prime.nvidiaBusId != "";
in
{
  config = lib.mkIf cfg.enabled {
    hardware.nvidia = {
      # Drivers after 580 support only Turing and newer. All of those run the open module, and
      # Blackwell runs no other. Older cards run only the proprietary one.
      open = lib.mkDefault (lib.versionAtLeast cfg.package.version "590");
      # Keeps video memory across suspend. Without it windows can come back corrupted.
      powerManagement.enable = lib.mkDefault true;
      # Programs run on the integrated GPU unless started with nvidia-offload, and the NVIDIA
      # one turns itself off when idle, which it can from Turing on.
      prime.offload.enable = lib.mkIf hybrid (lib.mkOverride 990 true); # over nixpkgs' mkDefault
      prime.offload.enableOffloadCmd = lib.mkDefault hybrid;
      powerManagement.finegrained = lib.mkDefault (hybrid && cfg.open);
      nvidiaSettings = lib.mkDefault false; # does little on Wayland, and every host compiles it
    };

    # Loads the driver before the greeter starts. Niri 26.04 otherwise may pick the firmware's
    # framebuffer, which the driver then removes, and stays black (niri-wm/niri#4647). NixOS
    # loads it this early only for X.
    boot.kernelModules = [ "nvidia_drm" ];

    # The 580 driver holds programs that use the GPU while it saves video memory, so systemd
    # can't freeze them before sleep. NVIDIA's own package has this setting, nixpkgs' doesn't
    # (NixOS/nixpkgs#371058).
    systemd.services = lib.mkIf (!cfg.powerManagement.kernelSuspendNotifier)
      (lib.genAttrs [ "systemd-suspend" "systemd-hibernate" ] (_: {
        environment.SYSTEMD_SLEEP_FREEZE_USER_SESSIONS = "false";
      }));

    # Niri's documented fix for a driver that keeps freed video memory, up to 1 GB of it. The
    # driver applies the same to Hyprland by itself, but not to Niri as of 620.85.02.
    environment.etc."nvidia/nvidia-application-profiles-rc.d/50-niri".text = builtins.toJSON {
      rules = [ { pattern = "niri"; profile = [ "GLVidHeapReuseRatio" 0 ]; } ];
    };
  };
}
