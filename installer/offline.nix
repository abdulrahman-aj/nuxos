# Carries the NuxOS system on the stick, so an install copies it from there and downloads only
# what is missing, which is nothing on most machines.
{ offlineHost, lib, pkgs, ... }:
let
  nvidia = offlineHost.config.hardware.nvidia.package;
in
{
  # NVIDIA's license (1.1d) allows the original archive on the stick. nixpkgs patches
  # the binaries, so only the machine being installed builds the userspace driver.
  isoImage.contents = [{
    target = "/NVIDIA-LICENSE.txt";
    source = pkgs.runCommand "NVIDIA-LICENSE.txt" { nativeBuildInputs = [ pkgs.zstd ]; } ''
      sh ${nvidia.src} --extract-only --target driver >/dev/null
      cp driver/LICENSE "$out"
    '';
  }];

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
    # The open kernel module builds from its own source, without the driver's binaries.
    nvidia.src nvidia.open acpid nvidia-modprobe nvidia-vaapi-driver
    egl-gbm egl-wayland egl-wayland2 egl-x11 libarchive.dev
  ])
  # The driver builds its 32-bit libraries even on a 64-bit-only system.
  ++ map builtins.dirOf (lib.splitString ":" nvidia.libPath32);
}
