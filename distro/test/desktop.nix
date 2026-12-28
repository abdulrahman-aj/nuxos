# Test harness only; the system under test is ./node.nix.
{
  name = "nuxos-desktop";
  nodes.machine = { pkgs, ... }: {
    imports = [ ./node.nix ];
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
    specialisation.rebuilt.configuration.environment.systemPackages = [
      pkgs.hello
      (pkgs.makeDesktopItem { name = "zebra"; desktopName = "Zebra"; exec = "touch /tmp/zebra-started"; })
    ];
  };
  extraPythonPackages = p: [ p.pillow ];
  # QMPSession.send is annotated dict[str, str]; input-send-event needs nested lists.
  skipTypeCheck = true;
  testScript = builtins.readFile ./common.py + builtins.readFile ./desktop.py + builtins.readFile ./apps.py
    + builtins.readFile ./desktop-rest.py + "finish()\n";
}
