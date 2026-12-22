# Placeholder. The installer replaces this file with `nixos-generate-config` output
# for the machine: file systems, LUKS devices, initrd modules and the CPU. The layout
# matches the installer's: the ESP at /efi, kernels on an XBOOTLDR partition at /boot.
{ lib, ... }:
{
  fileSystems."/" = { device = "/dev/disk/by-label/nixos"; fsType = "ext4"; };
  fileSystems."/efi" = { device = "/dev/disk/by-label/ESP"; fsType = "vfat"; };
  fileSystems."/boot" = { device = "/dev/disk/by-label/XBOOTLDR"; fsType = "vfat"; };
  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
