{
  # Written by the NuxOS installer. The installer also wrote configuration.nix, personal.nix
  # and hardware-configuration.nix next to this file, and pinned NuxOS in flake.lock.
  #   Update NuxOS:            nuxos update
  #   Undo a bad update:       nuxos rollback
  #   Apply your own changes:  sudo nixos-rebuild switch
  inputs.nuxos.url = "@nuxosUrl@";
  inputs.nixpkgs.follows = "nuxos/nixpkgs";

  outputs = { nuxos, nixpkgs, ... }:
    let
      host = nixpkgs.lib.nixosSystem {
        # NuxOS's templates.host, plus the boot layout below. hardware-configuration.nix
        # sets nixpkgs.hostPlatform.
        modules = [
          nuxos.nixosModules.default
          ./hardware-configuration.nix
          ./configuration.nix
          {
            # The installer mounts the existing ESP at /efi for the boot loader alone and puts
            # kernels on a separate XBOOTLDR partition at /boot, so a small Windows ESP suffices.
            boot.loader.efi.efiSysMountPoint = nixpkgs.lib.mkDefault "/efi";
            boot.loader.systemd-boot.xbootldrMountPoint = nixpkgs.lib.mkDefault "/boot";
          }
          # Each system keeps the lock it was built from. `nuxos rollback` puts it back, and
          # `nuxos update` learns from it which versions you had.
          (nixpkgs.lib.optionalAttrs (builtins.pathExists ./flake.lock) {
            environment.etc."nuxos/flake.lock".text = builtins.readFile ./flake.lock;
          })
        ];
      };
    in
    {
      # `nuxos` is the stable selector the installer and the docs use. The hostname alias
      # makes a bare `nixos-rebuild switch` work. After a rename, switch once with `#nuxos`.
      # `//` rather than one attrset literal, so a host named "nuxos" isn't a duplicate key.
      nixosConfigurations = { nuxos = host; } // { ${host.config.networking.hostName} = host; };
    };
}
