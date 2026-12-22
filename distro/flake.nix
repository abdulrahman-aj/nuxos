{
  description = "NuxOS: a NixOS distro with the Niri and Dux desktop, pragmatic (no Home Manager)";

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
    in
    {
      nixosModules.default = ./modules/nuxos;

      templates.host = {
        path = ./templates/host;
        description = "A NuxOS machine: what the installer generates";
      };

      checks.x86_64-linux = builtins.mapAttrs (_: pkgs.testers.runNixOSTest) {
        distro = import ./test/distro.nix { };
        distro-negative = import ./test/distro.nix { negative = true; };
        desktop = import ./test/desktop.nix { };
        desktop-negative = import ./test/desktop.nix { negative = true; };
      } // {
        # The template's flake, unchanged apart from its nuxos input, builds a system.
        template = host.nixosConfigurations.nuxos.config.system.build.toplevel;
        # `nixos-rebuild switch --flake .` picks the hostname: a renamed host must still match.
        template-hostname =
          let names = builtins.attrNames renamed.nixosConfigurations;
          in assert nixpkgs.lib.assertMsg (names == [ "nuxos" "nuxos-test" ]) "host outputs: ${toString names}";
          pkgs.runCommand "template-hostname" { } "echo ${toString names} > $out";
        skel = pkgs.runCommand "nuxos-skel-test" { } ''
          bash ${./test/test_skel.sh} ${./modules/nuxos/nuxos-skel.sh} && touch $out
        '';
        predicates = pkgs.runCommand "nuxos-predicates-test" { nativeBuildInputs = [ pkgs.python3 ]; } ''
          cd ${./test} && python3 -B test_predicates.py && touch $out
        '';
      };
    };
}
