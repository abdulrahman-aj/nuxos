# Fonts: Noto for text, JetBrains Mono with Nerd Font icons for monospace. Everything here
# yields to a user's ~/.config/fontconfig/fonts.conf. Apps from Flathub get these fonts but not
# the rules, because Flatpak gives them its own /etc/fonts.
{ lib, pkgs, ... }:
let
  # One Han character has a different shape in Japanese, Chinese and Korean. Text that names its
  # language gets that language's face, in the style asked for; the aliases below cover Japanese.
  # Each face goes just before the generic family, so a font the user or the app put first still
  # wins. "zh" matches every Chinese tag, so it comes last: the first match ends up in front.
  cjk = lib.concatMapStrings ({ lang, face }: lib.concatMapStrings ({ generic, noto }: ''
    <match>
      <test name="lang" compare="contains"><string>${lang}</string></test>
      <test name="family"><string>${generic}</string></test>
      <edit name="family" mode="prepend" binding="strong"><string>${noto} CJK ${face}</string></edit>
    </match>
  '') [
    { generic = "sans-serif"; noto = "Noto Sans"; }
    { generic = "serif"; noto = "Noto Serif"; }
    { generic = "monospace"; noto = "Noto Sans Mono"; }
  ]) [
    { lang = "ko"; face = "KR"; }
    { lang = "zh-hk"; face = "HK"; }
    { lang = "zh-mo"; face = "HK"; }
    { lang = "zh-tw"; face = "TC"; }
    { lang = "zh-hant"; face = "TC"; }
    { lang = "zh"; face = "SC"; }
  ];
in
{
  fonts.packages = with pkgs; [
    noto-fonts adwaita-fonts # NixOS already adds Noto CJK
    # Only the family we use: 41 of the package's 240 MB. From its source, because that is 6 MiB to
    # download and the package 125.
    (runCommand "jetbrains-mono-nerd-font" { } ''
      mkdir -p $out/share/fonts
      tar -xf ${nerd-fonts.jetbrains-mono.src} -C $out/share/fonts --wildcards 'JetBrainsMonoNerdFont-*'
    '')
  ];
  # The default families, weakly bound. NixOS's own defaultFonts binds its families strongly,
  # so a user's plain `<alias><prefer>` rule would lose to it.
  # The CJK entries are for text that names no language; without them fontconfig picks the
  # Korean face, which draws some Japanese kanji wrong. Tagged text gets its own language's
  # face from the rules above.
  # Firefox tries only three fonts of a family before it looks for one by script, which finds
  # Naskh for Arabic. A third font without Arabic keeps DejaVu Sans out of the three.
  fonts.fontconfig.defaultFonts = lib.genAttrs [ "sansSerif" "serif" "monospace" ] (_: lib.mkDefault [ ]);
  fonts.fontconfig.aliases = lib.mapAttrs (_: prefer: { binding = "weak"; inherit prefer; }) {
    sans-serif = [ "Noto Sans" "Noto Sans CJK JP" "Adwaita Sans" ];
    serif = [ "Noto Serif" "Noto Serif CJK JP" ];
    monospace = [ "JetBrainsMono Nerd Font" "Noto Sans Mono CJK JP" ];
  };
  # Naskh for Arabic without moving the Latin default (arch-niri-dux 50-arabic.conf, verbatim).
  # 48-naskh-fallback.conf covers what it misses in Electron apps and Chromium.
  fonts.fontconfig.localConf = builtins.readFile ./fonts/50-arabic.conf;
  fonts.fontconfig.confPackages = lib.mapAttrsToList (name: text: pkgs.writeTextDir "etc/fonts/conf.d/${name}" text) {
    "48-naskh-fallback.conf" = builtins.readFile ./fonts/48-naskh-fallback.conf;
    "49-ui-monospace.conf" = builtins.readFile ./fonts/49-ui-monospace.conf;
    "51-cjk.conf" = ''<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig>${cjk}</fontconfig>'';
  };
}
