{
  description = "NuxOS: a NixOS-based distro with the Niri and Dux desktop";

  # nixos-unstable, the channel the hardware run passed on (Linux 7.3.9,
  # Mesa 26.3.2, Dux 2.1.2). The channel branch, not master, so everything substitutes
  # from cache.nixos.org.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      # The template's own flake, with its nuxos input pointed at this repo.
      hostWith = nuxos: (import ./templates/host/flake.nix).outputs { inherit nixpkgs nuxos; };
      host = hostWith self;
      # The same host renamed, as the installer does when the user picks a hostname.
      renamed = hostWith (self // {
        nixosModules.default = {
          imports = [ self.nixosModules.default ];
          networking.hostName = nixpkgs.lib.mkForce "nuxos-test";
        };
      });
      # The same host with what the installer adds for a laptop with an NVIDIA card.
      nvidia = branch: (hostWith (self // {
        nixosModules.default = {
          imports = [ self.nixosModules.default ];
          services.xserver.videoDrivers = [ "nvidia" ];
          hardware.nvidia = { inherit branch; prime = { nvidiaBusId = "PCI:1@0:0:0"; intelBusId = "PCI:0@0:2:0"; }; };
        };
      })).nixosConfigurations.nuxos.config.system.build.toplevel;
    in
    {
      nixosModules.default = ./modules/nuxos;

      templates.host = {
        path = ./templates/host;
        description = "A NuxOS machine: what the installer generates";
      };

      # runTest rather than pkgs.testers.runNixOSTest, which makes nixpkgs.config read-only and
      # so rejects the template's allowUnfree.
      checks.x86_64-linux = builtins.mapAttrs (_: test: nixpkgs.lib.nixos.runTest { imports = [ test ]; hostPkgs = pkgs; }) {
        distro = import ./test/distro.nix { };
        distro-negative = import ./test/distro.nix { negative = true; };
        desktop = import ./test/desktop.nix { };
        desktop-negative = import ./test/desktop.nix { negative = true; };
        generations = import ./test/generations.nix;
        update = import ./test/update.nix;
      } // {
        # The template's flake, unchanged apart from its nuxos input, builds a system and
        # accepts a package with a proprietary license.
        template = let t = host.nixosConfigurations.nuxos; in
          builtins.seq t.pkgs.vscode.drvPath t.config.system.build.toplevel;
        # Both NVIDIA drivers build against the pinned kernel. If one doesn't, hosts can't update.
        nvidia = pkgs.linkFarm "nvidia" { stable = nvidia "stable"; legacy_580 = nvidia "legacy_580"; };
        # `nixos-rebuild switch --flake .` picks the hostname: a renamed host must still match.
        template-hostname =
          let names = builtins.attrNames renamed.nixosConfigurations;
          in assert nixpkgs.lib.assertMsg (names == [ "nuxos" "nuxos-test" ]) "host outputs: ${toString names}";
          pkgs.runCommand "template-hostname" { } "echo ${toString names} > $out";
        skel = pkgs.runCommand "nuxos-skel-test" { nativeBuildInputs = [ pkgs.jq ]; } ''
          bash ${./test/test_skel.sh} ${./modules/nuxos/nuxos-skel.sh} && touch $out
        '';
        predicates = pkgs.runCommand "nuxos-predicates-test" { nativeBuildInputs = [ pkgs.python3 ]; } ''
          cd ${./test} && python3 -B test_predicates.py && touch $out
        '';
      };
    };
}
