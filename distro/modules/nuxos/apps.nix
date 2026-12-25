# What opens each kind of file and link, and printing. The apps themselves are a list in the
# host's configuration.nix (templates/host), so a user removes one by deleting its line.
{ config, lib, pkgs, ... }:
let
  # Tried in order. Apps that aren't installed are skipped, and Dux's "Open with" picker
  # comes last, so nothing breaks when a user removes one of ours. mkDefault lets a host
  # override single types.
  handles = apps: types: lib.genAttrs types (_: lib.mkDefault (map (app: "${app}.desktop") (apps ++ [ "dms-open" ])));
  firefoxImages = map (t: "image/${t}") [ "jpeg" "png" "gif" "webp" "avif" "jxl" "bmp" "svg+xml" "vnd.microsoft.icon" ];
  firefoxMedia = [
    "video/mp4" "video/webm" "video/matroska" "video/quicktime" "video/ogg"
    "audio/mpeg" "audio/mp4" "audio/aac" "audio/flac" "audio/ogg"
  ];
in
{
  # Celluloid's YouTube support brings yt-dlp and Deno, 253 MB, to play links nobody opens in
  # it. Without them it isn't in the binary cache, but it builds in seconds.
  nixpkgs.overlays = [ (_: prev: { celluloid = prev.celluloid.override { youtubeSupport = false; }; }) ];

  # This is /etc/xdg/mimeapps.list, which a user's own ~/.config/mimeapps.list overrides. It
  # covers the common types our apps open, because a removed app's other types open nothing.
  xdg.mime.defaultApplications =
    handles [ "firefox" ] [ "text/html" "application/xhtml+xml" "x-scheme-handler/http" "x-scheme-handler/https" "application/pdf" ]
    // handles [ "org.gnome.Loupe" ] (firefoxImages ++ [ "image/tiff" "image/heif" ])
    // handles [ "io.github.celluloid_player.Celluloid" ] (firefoxMedia ++ [
      "video/vnd.avi" "video/mpeg" "video/mp2t" "video/3gpp" "video/x-ms-wmv" "video/x-flv"
      "audio/vnd.wave" "audio/x-aiff" "audio/x-ms-wma"
    ])
    # Neovim claims these too.
    // handles [ "org.gnome.TextEditor" "dev.duxlabs.shell.notepad" ] [ "text/plain" "text/markdown" ];
  # Without the viewer, the picker offers Firefox for what it can open. Firefox isn't a default,
  # because it would then win over a viewer the user installed instead of ours.
  xdg.mime.addedAssociations = lib.genAttrs (firefoxImages ++ firefoxMedia) (_: "firefox.desktop");

  # Lets the Quick Capture plugin in Dux record the screen. The plugin needs ffmpeg to tell you that
  # a recording is saved, to record your microphone together with the sound, and to make GIFs.
  programs.gpu-screen-recorder.enable = lib.mkDefault true;
  environment.systemPackages = lib.optional config.programs.gpu-screen-recorder.enable pkgs.ffmpeg;

  # CUPS starts when something prints. Avahi finds network printers; it publishes nothing
  # by default, but its firewall opening (UDP 5353) must stay, because printers answer by
  # multicast, which connection tracking doesn't count as a reply.
  # CUPS lists driverless printers itself, so the cups-browsed daemon, on by default with
  # Avahi, isn't needed.
  services.printing = { enable = lib.mkDefault true; browsed.enable = lib.mkDefault false; };
  services.avahi = { enable = lib.mkDefault true; nssmdns4 = lib.mkDefault true; };
}
