# NuxOS, the distro module (nixosModules.default): what every NuxOS user gets without
# asking. A host adds only what an installer generates (templates/host): its hardware
# configuration, identity, users, locale and where the boot loader goes.
{ lib, ... }:
{
  imports = [
    ./desktop.nix ./fonts.nix ./apps.nix ./hardware.nix ./nvidia.nix ./friction.nix ./generations.nix
    ./plymouth.nix ./update.nix ./update-notice.nix ./swap.nix ./trim.nix
  ];

  # The name in the boot menu, on the console and in PRETTY_NAME of /etc/os-release. Its ID and NAME
  # stay NixOS's, because programs go by them. VS Code, for one, refuses to connect over SSH otherwise.
  system.nixos = { distroName = "NuxOS"; extraOSReleaseArgs.NAME = "NixOS"; };

  boot.loader.systemd-boot.enable = lib.mkDefault true;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
}
