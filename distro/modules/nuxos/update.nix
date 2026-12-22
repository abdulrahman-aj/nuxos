# `nuxos update`, and Dux's update button running it.
{ pkgs, ... }:
{
  environment.systemPackages = [
    (pkgs.writeShellApplication { name = "nuxos"; text = builtins.readFile ./nuxos.sh; })
  ];
  # Dux's own updater only knows Flatpak here. A starter file (desktop.nix), so users can
  # change it in Dux's Settings. Dux runs the command in a terminal and waits for Enter.
  environment.etc."nuxos/skel/.config/dms/config.d/00-nuxos-update.json".text = builtins.toJSON {
    updaterUseCustomCommand = true;
    updaterCustomCommand = "nuxos update";
  };
}
