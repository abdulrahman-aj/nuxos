# The `nuxos` command, and Dux's update button running `nuxos update`.
{ config, lib, options, pkgs, ... }:
let
  # For Tab, which can't wait for Nix. The names without nixpkgs's old ones, some of which only say that they're gone.
  packages = builtins.attrNames (import pkgs.path { inherit (pkgs.stdenv.hostPlatform) system; inherit (pkgs) overlays; config.allowAliases = false; });
  settings = (import ./lookup.nix { inherit config options pkgs; }).settings;
  lines = name: names: pkgs.writeText "nuxos-${name}" (lib.concatLines names);
in
{
  environment.etc."nuxos/skills/nuxos".source = ./skills/nuxos;
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "nuxos";
      runtimeInputs = [ pkgs.jq ];
      runtimeEnv = { NUXOS_LOOKUP = "${./lookup.nix}"; NUXOS_PACKAGES = lines "packages" packages; NUXOS_SETTINGS = lines "settings" settings; };
      text = builtins.readFile ./nuxos.sh;
    })
    (pkgs.runCommand "nuxos-completions" { nativeBuildInputs = [ pkgs.installShellFiles ]; } ''
      installShellCompletion --cmd nuxos --bash ${./completion.bash} --fish ${./completion.fish}
    '')
  ];
  # NixOS links these only with programs.fish.enable. A fish from Home Manager or `nuxos add` looks here,
  # too, and would complete neither `nuxos` nor any other program of the system.
  environment.pathsToLink = lib.optional config.programs.fish.vendor.completions.enable "/share/fish/vendor_completions.d";
  # How many systems this one's boot menu offers, or 0 for all, because `nuxos rollback` has an old system write the menu.
  environment.etc."nuxos/menu-limit".text = toString (lib.defaultTo 0 config.boot.loader.systemd-boot.configurationLimit);
  services.fwupd.enable = lib.mkDefault true; # `nuxos update` tells about new firmware
  # Dux's own updater only knows Flatpak here. A starter file (desktop.nix), so users can
  # change it in Dux's Settings. Dux runs the command in a terminal and waits for Enter.
  environment.etc."nuxos/skel/.config/dms/config.d/00-nuxos-update.json".text = builtins.toJSON {
    updaterUseCustomCommand = true;
    updaterCustomCommand = "nuxos update";
  };
}
