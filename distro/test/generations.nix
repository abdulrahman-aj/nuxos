# Old systems on a real boot menu: a VM with its own disk, systemd-boot and Nix store, and 12
# systems that differ only in their number. It needs no network, so `nix flake check` runs it.
{
  name = "nuxos-generations";
  nodes.machine = { config, pkgs, ... }: {
    imports = [ ../modules/nuxos/generations.nix ];
    nix.settings.experimental-features = [ "nix-command" ]; # friction.nix, in NuxOS
    # nixpkgs builds the disk image in a VM whose module loader misses zlib since kmod 34. Delete this
    # once nixos-unstable has nixpkgs' commit 252b151d9.
    nixpkgs.overlays = [ (_: prev: {
      vmTools = prev.vmTools.override {
        kmod = prev.kmod.overrideAttrs (old: { mesonFlags = old.mesonFlags ++ [ "-Dzlib=disabled" ]; });
      };
    }) ];
    nix.enable = true; # off in test VMs, as is the next one
    system.switch.enable = true;
    virtualisation = { useBootLoader = true; useEFIBoot = true; diskSize = 6144; memorySize = 2048; };
    # A fixed date, so that 8 days later is never a new month, when a monthly job would pass too.
    virtualisation.qemu.options = [ "-rtc base=2027-01-05T12:00:00" ];
    # The guest starts on the host's date until this driver loads. Loaded late, on a slow host,
    # it moves the clock after the weekly timer has started, and the cleaning runs at once.
    boot.initrd.kernelModules = [ "rtc_cmos" ];
    boot.loader.systemd-boot.enable = true;
    boot.loader.timeout = 0;
    users.users.tester = { isNormalUser = true; uid = 1000; };
    # On the disk, but nothing in the running system refers to them, so Nix may delete them.
    # A copied system still names the original in its own scripts and boot entry.
    virtualisation.additionalPaths = [
      (pkgs.linkFarm "systems" (builtins.genList (i: {
        name = toString (i + 1);
        path = pkgs.runCommand "system-${toString (i + 1)}" { base = config.system.build.toplevel; } ''
          cp -a $base $out
          chmod -R u+w $out
          grep -rlIZ --exclude-dir=specialisation "$base" $out | xargs -0 sed -i "s|$base|$out|g"
        '';
      }) 12))
    ];
  };
  testScript = builtins.readFile ./generations.py;
}
