# Test harness only; the system under test is ./node.nix.
# Run the driver outside the Nix sandbox so the guest reaches PyPI, npm and Flathub.
# `negative = true` is the negative control: Open/Save no longer prefers Dux Files, and the
# run passes only if the portal check catches it (desktop.py DESKTOP_NEGATIVE_FAILS).
{ negative ? false }:
{
  name = if negative then "nuxos-desktop-negative" else "nuxos-desktop";
  nodes.machine = { lib, pkgs, ... }: {
    imports = [ ./node.nix (lib.mkIf negative {
      environment.etc."nuxos-test/negative".text = "";
      # Above desktop.nix's mkForce (50): GTK's chooser only.
      xdg.portal.config.niri."org.freedesktop.impl.portal.FileChooser" = lib.mkOverride 10 [ "gtk" ];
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
    specialisation.rebuilt.configuration = {
      environment.etc."nuxos-rebuilt".text = "rebuilt\n";
      environment.systemPackages = [ pkgs.hello ];
      # A changed shipped seed must not overwrite the user's edited config.kdl.
      environment.etc."nuxos/skel/.config/niri/config.kdl".source = lib.mkForce
        (pkgs.writeText "config.kdl" (builtins.readFile ../modules/nuxos/niri/config.kdl + "// nuxos-rebuilt-seed\n"));
    };
  };
  extraPythonPackages = p: [ p.pillow ];
  # The friction cases download from Flathub, PyPI and others into a fresh VM; with a slow
  # Flathub (~600 kB/s in desktop7) the run outlasts the driver's default hour.
  globalTimeout = 4 * 3600;
  # QMPSession.send is annotated dict[str, str]; input-send-event needs nested lists.
  skipTypeCheck = true;
  testScript = builtins.readFile ./common.py + builtins.readFile ./setup.py + builtins.readFile ./predicates.py
    + (if negative then "" else "home_setup()\nagents_setup()\n" + builtins.readFile ./desktop-setup.py)
    + builtins.readFile ./desktop.py
    + (if negative then "" else builtins.readFile ./desktop-rest.py + builtins.readFile ./apps.py)
    + "finish(DESKTOP_NEGATIVE_FAILS if NEGATIVE else ())\n";
}
