# NuxOS, the distro module (nixosModules.default): what every NuxOS user gets without
# asking. A host adds only what an installer generates (templates/host): its hardware
# configuration, identity, users, locale and boot loader.
{
  imports = [
    ./desktop.nix ./fonts.nix ./apps.nix ./hardware.nix ./nvidia.nix ./friction.nix ./generations.nix
    ./update.nix ./swap.nix
  ];
}
