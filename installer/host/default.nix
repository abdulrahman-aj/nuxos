# The host flake the installer writes to /etc/nixos: every file of NuxOS's own templates.host,
# with the nuxos URL filled in in flake.nix, and a flake.lock that pins NuxOS to the exact
# revision this ISO was built from. The nuxosconfig job fills in configuration.nix, and
# nixos-generate-config replaces the placeholder hardware-configuration.nix. The lock is
# assembled here rather than by `nix flake lock`, which needs the network in the sandbox. pin is
# the entry for NuxOS in the installer's own flake.lock, which Nix wrote.
{ pkgs, nuxos, pin }:
let
  inherit (pkgs) lib;
  nuxosLock = lib.importJSON "${nuxos}/flake.lock";
  # The host's flake.nix gets it as a URL. They must be equal, or Nix sees a stale lock.
  inherit (pin) original;
  # The revision comes from the input itself, which --override-input can change.
  locked = pin.locked // { inherit (nuxos) rev narHash lastModified; };
  # The NixOS release that this ISO installs. The template can only have a fixed one.
  inherit (nuxos.inputs.nixpkgs.lib.trivial) release;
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
  substituteInPlace $out/flake.nix --replace-fail @nuxosUrl@ ${lib.escapeShellArg (builtins.flakeRefToString original)}
  # The pinned NuxOS still sets the time zone there. Delete this once flake.lock has a newer one.
  sed -i /timeZone/d $out/configuration.nix
  sed -i 's/system\.stateVersion = ".*"/system.stateVersion = "${release}"/' $out/configuration.nix
  grep -qF 'system.stateVersion = "${release}";' $out/configuration.nix
  cp ${pkgs.writeText "flake.lock" (builtins.toJSON lock)} $out/flake.lock
''
