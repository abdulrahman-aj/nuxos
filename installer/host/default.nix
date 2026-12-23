# The host flake the installer writes to /etc/nixos: every file of NuxOS's own templates.host,
# with the nuxos URL filled in in flake.nix, and a flake.lock that pins NuxOS to the exact
# revision this ISO was built from. The nuxosconfig job fills in configuration.nix, and
# nixos-generate-config replaces the placeholder hardware-configuration.nix. The lock is
# assembled here rather than by `nix flake lock`, which needs the network in the sandbox.
{ pkgs, nuxos, nuxosUrl }:
let
  inherit (pkgs) lib;
  nuxosLock = lib.importJSON "${nuxos}/flake.lock";
  # What the host's flake.nix says. `original` must equal it, or Nix sees a stale lock.
  original = builtins.parseFlakeRef nuxosUrl;
  # The installer's own pin. From the input itself, which --override-input can change.
  locked = removeAttrs original [ "ref" ] // { inherit (nuxos) rev narHash lastModified; };
  # NuxOS's own lock nodes become the host's, below a new `nuxos` node. Follows paths are
  # relative to the lock root, so each gets the `nuxos` prefix.
  prefixFollows = node: node // lib.optionalAttrs (node ? inputs) {
    inputs = lib.mapAttrs (_: v: if lib.isList v then [ "nuxos" ] ++ v else v) node.inputs;
  };
  lock = {
    version = 7;
    root = "root";
    nodes = lib.mapAttrs (_: prefixFollows) (removeAttrs nuxosLock.nodes [ nuxosLock.root ]) // {
      nuxos = prefixFollows { inherit (nuxosLock.nodes.${nuxosLock.root}) inputs; inherit locked original; };
      root.inputs = { nuxos = "nuxos"; nixpkgs = [ "nuxos" "nixpkgs" ]; };
    };
  };
in
assert lib.assertMsg (!(nuxosLock.nodes ? nuxos)) "NuxOS's own lock has a node named nuxos";
pkgs.runCommand "nuxos-host-flake" { } ''
  cp -r --no-preserve=mode ${nuxos}/templates/host $out
  substituteInPlace $out/flake.nix --replace-fail @nuxosUrl@ ${lib.escapeShellArg nuxosUrl}
  cp ${pkgs.writeText "flake.lock" (builtins.toJSON lock)} $out/flake.lock
''
