# What a NuxOS puts in /etc/nuxos, and its Niri, for old-home.sh. FLAKE is a checkout's distro folder.
{ flake }:
let
  nuxos = builtins.getFlake flake;
  inherit ((import "${nuxos}/templates/host/flake.nix").outputs { inherit nuxos; inherit (nuxos.inputs) nixpkgs; }) nixosConfigurations;
  inherit (nixosConfigurations.nuxos) config pkgs;
  files = pkgs.lib.filterAttrs (name: _: pkgs.lib.hasPrefix "nuxos/" name) config.environment.etc;
in
{
  etc = pkgs.linkFarm "etc" (builtins.mapAttrs (_: file: file.source) files);
  inherit (pkgs) niri;
}
