# The disk password in a box on an otherwise quiet screen, instead of among boot messages. Escape
# shows the text behind it. Adding plymouth.enable=0 in the boot menu (e) brings the text prompt back,
# and shows why a start fails, which Plymouth hides.
{ config, lib, options, pkgs, ... }:
let
  inherit (config.boot) plymouth;
  inherit (config.services.xserver) xkb;
  # console.useXkbConfig makes a keymap, whose store path Plymouth would print under the box. Of this
  # name it prints "us,ara": all up to the first - _ or dot, or only "dvorak" if the name has that.
  keyMap = "${xkb.layout}_${xkb.variant}";
  made = lib.head options.console.keyMap.definitions;
  rename = plymouth.enable && lib.isDerivation made;
  # NixOS's line lacks the "-", so it fails when Plymouth isn't running, and no emergency screen opens:
  # after plymouth.enable=0, and the second time in one start. Remove this once nixpkgs has the "-"
  # (preStartQuitFixup in its plymouth.nix).
  emergency = lib.mkIf plymouth.enable (lib.genAttrs [ "emergency" "rescue" ] (_: {
    serviceConfig.ExecStartPre = lib.mkForce [ "" "-${lib.getExe' plymouth.package "plymouth"} quit --wait" ];
  }));
in
{
  options.console.keyMap = lib.mkOption { apply = map: if rename then keyMap else map; };

  config = {
    boot.plymouth = {
      enable = lib.mkDefault true;
      # Draws on the picture the firmware set up. Otherwise Plymouth waits 8 seconds for a graphics
      # driver, which the initrd doesn't have. It's better off without one: this way the prompt doesn't
      # depend on the card, and NVIDIA's driver, once loaded, refuses to resume a hibernated system
      # (NVIDIA/open-gpu-kernel-modules#1343). With 1 it would still wait when that picture is
      # 640x480, 800x600 or 1024x768.
      extraConfig = "UseSimpledrm=2";
    };
    # Ask the EFI stub for the largest picture the firmware offers. Put this first so a
    # resolution in personal.nix or at the end of the line in the boot menu wins.
    boot.kernelParams = lib.mkIf plymouth.enable (lib.mkBefore [ "quiet" "video=efifb:auto" ]);
    console.packages = lib.mkIf rename [ (pkgs.runCommand "console-keymap" { } ''
      install -Dm444 ${made} $out/share/keymaps/${lib.escapeShellArg keyMap}.map
    '') ];
    systemd.services = emergency;
    boot.initrd.systemd.services = emergency;
  };
}
