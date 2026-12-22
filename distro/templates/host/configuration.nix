# This machine's own settings. The installer fills in the values below; everything
# else comes from NuxOS (nuxos.nixosModules.default) and hardware-configuration.nix.
{ ... }:
let
  hostName = "nuxos";
  userName = "nuxos";
  fullName = "NuxOS user";
  timeZone = "UTC";
  locale = "en_US.UTF-8";
  keyboardLayout = "us"; # comma-separated, such as "us,ara"
  keyboardOptions = ""; # such as "grp:alts_toggle"
in
{
  networking.hostName = hostName;
  time.timeZone = timeZone;
  i18n.defaultLocale = locale;
  services.xserver.xkb = { layout = keyboardLayout; options = keyboardOptions; };

  users.users.${userName} = {
    isNormalUser = true;
    description = fullName;
    extraGroups = [ "wheel" "networkmanager" ];
    # No password here, plain or hashed: this file lives in a git repository. The installer
    # sets it in the installed system's /etc/shadow (chpasswd in the target), and with
    # users.mutableUsers at its default (true) rebuilds keep it.
  };

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # The NixOS release this machine was installed with. Don't change it on upgrades.
  system.stateVersion = "27.05";
}
