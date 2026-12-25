# This machine's values, which the installer fills in, and its apps. Your own settings go in
# personal.nix; everything else comes from NuxOS (nuxos.nixosModules.default) and
# hardware-configuration.nix.
{ pkgs, ... }:
let
  hostName = "nuxos";
  userName = "nuxos";
  fullName = "NuxOS user";
  timeZone = "UTC";
  locale = "en_US.UTF-8"; # language of messages and menus
  formatsLocale = "en_US.UTF-8"; # numbers, dates, currency and measurements, such as "ar_JO.UTF-8"
  # The console and the disk-unlock prompt follow the keyboard too.
  keyboardLayout = "us"; # comma-separated, such as "us,ara"
  keyboardVariant = ""; # one per layout, such as "dvorak" or "," for two defaults
  keyboardOptions = ""; # such as "grp:alt_shift_toggle", which also works on the console
in
{
  imports = [ ./personal.nix ];

  networking.hostName = hostName;
  time.timeZone = timeZone;
  i18n.defaultLocale = locale;
  i18n.extraLocaleSettings = {
    LC_ADDRESS = formatsLocale;
    LC_IDENTIFICATION = formatsLocale;
    LC_MEASUREMENT = formatsLocale;
    LC_MONETARY = formatsLocale;
    LC_NAME = formatsLocale;
    LC_NUMERIC = formatsLocale;
    LC_PAPER = formatsLocale;
    LC_TELEPHONE = formatsLocale;
    LC_TIME = formatsLocale;
  };
  services.xserver.xkb = { layout = keyboardLayout; variant = keyboardVariant; options = keyboardOptions; };

  users.users.${userName} = {
    isNormalUser = true;
    description = fullName;
    extraGroups = [ "wheel" "networkmanager" ];
    # No password here, plain or hashed: this file lives in a git repository. The installer
    # sets it at install time, writing the hash to the installed system's /etc/shadow
    # (usermod -p in the target, after nixos-install). With users.mutableUsers at its
    # default (true), rebuilds keep it. Change it with `passwd`.
  };

  # Your apps. Add or delete a line, then run: sudo nixos-rebuild switch
  environment.systemPackages = with pkgs; [
    firefox
    bazaar # installs apps from Flathub
    loupe # images
    celluloid # video and music
    gnome-text-editor
    gnome-calculator
    neovim
  ];
  programs.gpu-screen-recorder.enable = true; # lets the Quick Capture plugin in Dux record your screen

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Allows packages with proprietary licenses, such as vscode. Delete it to allow only free ones.
  nixpkgs.config.allowUnfree = true;

  # The NixOS release this machine was installed with. Don't change it on upgrades.
  system.stateVersion = "27.05";
}
