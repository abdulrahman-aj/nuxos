# Carries the NuxOS system on the stick, so an install copies it from there and downloads only
# what is missing, which is nothing on most machines.
{ offlineHost, ... }:
{
  isoImage.storeContents = [
    # Its closure has NuxOS's nixpkgs source too, as every flake system's registry points to it.
    offlineHost.config.system.build.toplevel
  ] ++ (with offlineHost.pkgs; [
    # What builds the parts that differ between machines: the initrd, /etc, units, users and
    # locales. An update of NuxOS's nixpkgs can change what is needed here:
    # the flake's `offline` check then names what is missing.
    stdenv lndir texinfo libxslt.bin kmod.dev python3Minimal ckbcomp
    shellcheck-minimal libcap-text-verifier microcode-amd microcode-intel
    # Any locale but English (US) is compiled from glibc's source.
    glibc.src linuxHeaders bison
  ]);
}
