# What a NuxOS puts in /etc/nuxos, and its Niri, for old-home.sh. FLAKE is a checkout's distro folder.
{ flake }:
let
  nuxos = builtins.getFlake flake;
  inherit ((import "${nuxos}/templates/host/flake.nix").outputs { inherit nuxos; inherit (nuxos.inputs) nixpkgs; }) nixosConfigurations;
  inherit (nixosConfigurations.nuxos) config pkgs;
  files = builtins.filter (file: file.enable && pkgs.lib.hasPrefix "nuxos/" file.target) (builtins.attrValues config.environment.etc);
in
{
  etc = pkgs.linkFarm "etc" (map (file: { name = file.target; path = file.source; }) files);
  inherit (pkgs) niri;
}
