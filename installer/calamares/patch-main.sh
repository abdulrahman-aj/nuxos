# source patch-main.sh MAIN_PY BUILD_ON_DISK (in a stdenv builder, for substituteInPlace): two
# replacements in the stock nixos job. It installs the host flake at the fixed selector #nuxos,
# without copying the live system's nixpkgs as a channel: a flake host never reads it, and
# the copy took 50 s of a 4.5 min install in a VM. And it no longer writes its own
# configuration.nix, since nuxosconfig wrote NuxOS's.
# Without a network Nix turns off every substituter, the live system's own store included, unless
# the command line sets `substitute`. A nix.conf doesn't count. And many small derivations refuse
# substitutes, so Nix would build them again, with tools that the stick doesn't carry.
# Nix builds on the target's disk instead of in memory (build-on-disk.sh), and compiles each package
# with as many processes as nuxoscheck's FREE_MEMORY was measured with, whatever the processor.
# Everything else stays stock: nixos-generate-config, its fixes, progress and the install.
# Sourced, so a failed patch returns from this file rather than relying on set -e.
main=$1
patch_once() {
  # --replace-fail rejects zero matches but replaces every match, so require exactly one.
  # grep -o counts occurrences; grep -c would count lines.
  local n
  n=$(grep -oF "$1" "$main" | wc -l)
  [ "$n" = 1 ] || { echo "patch-main.sh: expected 1 '$1' in $main, found $n" >&2; return 1; }
  substituteInPlace "$main" --replace-fail "$1" "$2"
}
patch_once '"nixos-install",' \
  '"unshare", "--mount", "bash", "'"$2"'", root_mount_point, "nixos-install", "--flake", root_mount_point + "/etc/nixos#nuxos", "--no-channel-copy", "--option", "substitute", "true", "--option", "always-allow-substitutes", "true", "--cores", "4",' || return 1
patch_once 'libcalamares.utils.host_env_process_output(["cp", "/dev/stdin", config], None, cfg)' \
  'pass  # NuxOS: the nuxosconfig job wrote configuration.nix' || return 1
