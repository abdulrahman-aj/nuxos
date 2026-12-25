# Test harness only; the system under test is ./node.nix.
# Run the driver outside the Nix sandbox so the guest reaches the internet.
# `negative = true` is the negative control: it breaks what the first session checks, and passes
# only if exactly those checks fail, each in the way that desktop.py's CONTROLS says.
{ negative ? false }:
{
  name = if negative then "nuxos-desktop-negative" else "nuxos-desktop";
  nodes.machine = { lib, pkgs, ... }: {
    imports = [ ./node.nix (lib.mkIf negative {
      environment.etc."nuxos-test/negative".text = "";
      # GTK's chooser only, above desktop.nix's mkForce (50). No portal for the color scheme.
      xdg.portal.config.niri."org.freedesktop.impl.portal.FileChooser" = lib.mkOverride 10 [ "gtk" ];
      xdg.portal.config.niri."org.freedesktop.impl.portal.Settings" = "none";
      # Starter files as links into /etc, which the user can't edit. And a config.kdl that includes
      # neither Dux's files nor the user's, but for one of Dux's, through a system file.
      systemd.user.services.nuxos-skel.serviceConfig.ExecStart = lib.mkForce "${pkgs.coreutils}/bin/cp -rsT /etc/nuxos/skel %h";
      environment.etc."nuxos/skel/.config/niri/config.kdl".source = lib.mkForce
        (pkgs.writeText "config.kdl" ''
          include "/etc/nuxos/niri/defaults.kdl"
          include "/etc/nuxos-test/layout.kdl"
        '');
      environment.etc."nuxos-test/layout.kdl".text = ''include optional=true "~/.config/niri/dms/layout.kdl"'';
      # A service that can't start. No restarts: it's active for a moment at each.
      systemd.user.services.dsearch.serviceConfig = { ExecStart = [ "" "${pkgs.coreutils}/bin/false" ]; Restart = "no"; };
      # The keyring without our patch: its daemon dies, and the next one is locked.
      nixpkgs.overlays = lib.mkAfter [ (_: prev: { inherit (import prev.path { inherit (prev) system; }) gnome-keyring; }) ];
      # A default font the way NixOS sets it, which binds strongly, and the wrong one.
      fonts.fontconfig.defaultFonts.monospace = [ "DejaVu Sans Mono" ];
      # The wrong apps.
      xdg.mime.defaultApplications = lib.genAttrs [ "x-scheme-handler/https" "application/pdf" "image/png" ] (_: "org.gnome.TextEditor.desktop")
        // lib.genAttrs [ "text/plain" "video/mp4" ] (_: "org.gnome.Loupe.desktop");
      # Packages that desktop.nix forgot.
      environment.extraSetup = "rm -r $out/share/icons/Adwaita $out/etc/xdg/autostart/xdg-user-dirs.desktop";
    }) ];
    # What apps.py opens: Dux's printer test page, a text file, and a test pattern as an image
    # and a video.
    environment.etc."nuxos-test/media".source = pkgs.runCommand "media" { nativeBuildInputs = [ pkgs.ffmpeg-headless ]; } ''
      mkdir $out
      cp ${pkgs.dux-shell.src}/core/internal/config/embedded/testpage.pdf $out/sample.pdf
      echo "A text file" > $out/sample.txt
      ffmpeg -loglevel error -f lavfi -i testsrc2=size=640x360 -frames:v 1 $out/sample.png
      ffmpeg -loglevel error -f lavfi -i testsrc2=size=640x360 -t 30 -pix_fmt yuv420p $out/sample.mp4
    '';
    environment.etc."nuxos-test/niri-overrides.kdl".source = ./fixture/niri-overrides.kdl;
    # Stands in for an ordinary `nixos-rebuild switch` to a changed system.
    specialisation = lib.mkIf (!negative) { rebuilt.configuration.environment.systemPackages = [ pkgs.hello ]; };
  };
  extraPythonPackages = p: [ p.pillow ];
  # QMPSession.send is annotated dict[str, str]; input-send-event needs nested lists.
  skipTypeCheck = true;
  testScript = builtins.readFile ./common.py + builtins.readFile ./predicates.py + builtins.readFile ./desktop.py
    + builtins.readFile ./apps.py + (if negative then "" else builtins.readFile ./desktop-rest.py) + "finish(CONTROLS)\n";
}
