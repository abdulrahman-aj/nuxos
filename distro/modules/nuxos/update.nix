# The `nuxos` command, and Dux's update button running `nuxos update`.
{ config, lib, options, pkgs, ... }:
let
  # For Tab, which can't wait for Nix. The names without nixpkgs's old ones, some of which only say that they're gone.
  packages = builtins.attrNames (import pkgs.path { inherit (pkgs.stdenv.hostPlatform) system; inherit (pkgs) overlays; config.allowAliases = false; });
  settings = (import ./lookup.nix { inherit config options pkgs; }).settings;
  lines = name: names: pkgs.writeText "nuxos-${name}" (lib.concatLines names);
  limit = config.boot.loader.systemd-boot.configurationLimit;
in
{
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "nuxos";
      runtimeInputs = [ pkgs.jq ];
      runtimeEnv = {
        NUXOS_LOOKUP = "${./lookup.nix}"; NUXOS_PACKAGES = lines "packages" packages; NUXOS_SETTINGS = lines "settings" settings;
        # How many systems the boot menu offers, for `head -n`, where -0 is all of them.
        NUXOS_MENU = if limit == null || limit == 0 then "-0" else limit;
      };
      text = builtins.readFile ./nuxos.sh;
    })
    (pkgs.runCommand "nuxos-completions" { nativeBuildInputs = [ pkgs.installShellFiles ]; } ''
      installShellCompletion --cmd nuxos --bash ${./completion.bash} --fish ${./completion.fish}
    '')
  ];
  systemd.tmpfiles.rules = [ "f /run/nuxos-update.lock 0640 root wheel" ]; # `nuxos edit` opens it as the user
  services.fwupd.enable = lib.mkDefault true; # `nuxos update` tells about new firmware
  # Dux's own updater only knows Flatpak here. A starter file (desktop.nix), so users can
  # change it in Dux's Settings. Dux runs the command in a terminal and waits for Enter.
  environment.etc."nuxos/skel/.config/dms/config.d/00-nuxos-update.json".text = builtins.toJSON {
    updaterUseCustomCommand = true;
    updaterCustomCommand = "nuxos update";
  };
}
