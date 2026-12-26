# `nuxos update`, `nuxos rollback` and `nuxos edit`, and Dux's update button running it.
{ lib, pkgs, ... }:
{
  environment.systemPackages = [
    (pkgs.writeShellApplication { name = "nuxos"; runtimeInputs = [ pkgs.jq ]; text = builtins.readFile ./nuxos.sh; })
  ];
  systemd.tmpfiles.rules = [ "f /run/nuxos-update.lock 0644 root root" ]; # `nuxos edit` opens it as the user
  services.fwupd.enable = lib.mkDefault true; # `nuxos update` tells about new firmware
  # Dux's own updater only knows Flatpak here. A starter file (desktop.nix), so users can
  # change it in Dux's Settings. Dux runs the command in a terminal and waits for Enter.
  environment.etc."nuxos/skel/.config/dms/config.d/00-nuxos-update.json".text = builtins.toJSON {
    updaterUseCustomCommand = true;
    updaterCustomCommand = "nuxos update";
  };
}
