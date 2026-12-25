# The disk password in a box on an otherwise quiet screen, instead of among boot messages. Escape
# shows the text behind it. Adding plymouth.enable=0 in the boot menu (e) brings the text prompt back,
# and shows why a start fails, which Plymouth hides.
{ config, lib, pkgs, ... }:
let
  inherit (config.services.xserver) xkb;
  # Plymouth prints this name under the box, up to the first - _ or dot: "us,ara".
  keyMap = "${xkb.layout}_${xkb.variant}";
in
{
  boot.plymouth = {
    enable = lib.mkDefault true;
    # Draws on the picture the firmware set up. Otherwise Plymouth waits 8 seconds for a graphics
    # driver, which the initrd doesn't have. It's better off without one: this way the prompt doesn't
    # depend on the card, and NVIDIA's driver, once loaded, refuses to resume a hibernated system
    # (NVIDIA/open-gpu-kernel-modules#1343).
    extraConfig = "UseSimpledrm=1";
  };
  boot.kernelParams = lib.mkIf config.boot.plymouth.enable [ "quiet" ];

  # The keymap NixOS makes for useXkbConfig, but with a name. Plymouth would print its store path.
  console = lib.mkIf (config.boot.plymouth.enable && config.console.useXkbConfig) {
    keyMap = lib.mkOverride 90 keyMap; # over the store path, but not over a user's mkForce
    packages = [ (pkgs.runCommand "console-keymap" { nativeBuildInputs = [ pkgs.ckbcomp ]; } ''
      mkdir -p $out/share/keymaps
      ckbcomp -model '${xkb.model}' -layout '${xkb.layout}' -variant '${xkb.variant}' \
        -option '${xkb.options}' >$out/share/keymaps/${lib.escapeShellArg keyMap}.map
    '') ];
  };
}
