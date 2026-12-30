# For tests that start from their own disk. nixpkgs builds that disk in a VM whose module loader misses
# zlib since kmod 34. Delete this once nixos-unstable has nixpkgs' commit 252b151d9.
{
  nixpkgs.overlays = [ (_: prev: {
    vmTools = prev.vmTools.override {
      kmod = prev.kmod.overrideAttrs (old: { mesonFlags = old.mesonFlags ++ [ "-Dzlib=disabled" ]; });
    };
  }) ];
}
