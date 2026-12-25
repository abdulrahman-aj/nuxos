# Old systems: how many the boot menu offers, and when Nix deletes them.
{ config, lib, ... }:
let
  limit = config.boot.loader.systemd-boot.configurationLimit;
in
{
  # Every new kernel and initrd pair takes about 70 MB of /boot, and a full /boot fails the
  # next rebuild.
  boot.loader.systemd-boot.configurationLimit = lib.mkDefault 10;
  # Cleaning counts systems, as the menu does, because cleaning by age breaks the menu: on a
  # machine nobody updated for a month it deletes every system but the current one, and the
  # menu still lists them until the next rebuild. nh cleans users' `nix profile` generations
  # by the same count. Without a limit (null or 0) the menu lists every system, so all stay.
  # --no-gcroots: otherwise nh also deletes every `result` link and direnv shell.
  programs.nh.clean = {
    enable = lib.mkDefault (limit != null && limit > 0);
    extraArgs = lib.mkDefault "--keep ${toString limit} --no-gcroots";
  };
}
