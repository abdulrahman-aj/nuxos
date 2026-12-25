# Swap and hibernation. When memory fills up, Linux first compresses it in place (zram), then
# writes to the swap file on disk, whose priority is lower. The installer adds that file to
# configuration.nix, because its size follows from the machine's memory and disk.
#
# Hibernation saves the memory to the file, never to zram. systemd notes the place in an EFI
# variable, and the initrd resumes from it once the disk is unlocked, so nothing here sets resume=.
{ config, lib, pkgs, ... }:
let
  hibernating = [ "systemd-hibernate.service" "systemd-hybrid-sleep.service" "systemd-suspend-then-hibernate.service" ];
in
{
  zramSwap.enable = lib.mkDefault true;
  # Dux offers to hibernate whenever the kernel supports it, even with nowhere to save to.
  boot.kernelParams = lib.mkIf (config.swapDevices == [ ]) [ "nohibernate" ];
  # Before Linux saves the memory it frees about half of it, and it tries once. What it moves to
  # zram stays in memory, so with much incompressible data that fails. This turns zram off first,
  # unless the file could then get too full for the saved memory. Failing returns to the session.
  systemd.services.nuxos-hibernate-swap = lib.mkIf (config.zramSwap.enable && config.swapDevices != [ ]) {
    wantedBy = hibernating;
    before = hibernating;
    unitConfig.StopWhenUnneeded = true;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [ pkgs.gawk ];
    script = ''
      if awk '
        FILENAME == "/proc/swaps" { if ($1 ~ /^\// && $1 !~ /zram/) room += $3; next }
        /^(AnonPages|Shmem|SwapTotal):/ { used += $2 }
        /^(SwapFree|SwapCached):/ { used -= $2 }
        END { exit !(used < room * 0.9) }
      ' /proc/swaps /proc/meminfo; then
        systemctl stop dev-zram0.swap
      fi
    '';
    preStop = "systemctl start dev-zram0.swap";
  };
  # udev opens zram whenever something that could write to it closes it, and turning swap off does.
  # While it's open, the reset that follows fails, and zram stays off until a restart or a reset by
  # hand. So udev shouldn't watch it. Remove this once zram-generator tries the reset again (its
  # issue 226).
  services.udev.extraRules = lib.mkIf config.zramSwap.enable ''
    KERNEL=="zram*", OPTIONS+="nowatch"
  '';
  # What an almost empty battery does, or a shutdown on machines that can't hibernate. The
  # default, hybrid sleep, also leaves the machine suspended, which the 580 NVIDIA driver refuses:
  # nixpkgs tells it only about plain suspend and hibernation.
  services.upower.criticalPowerAction = lib.mkDefault "Hibernate";
}
