# build-on-disk.sh ROOT COMMAND...: run nixos-install with Nix's builds on the disk mounted at ROOT.
# Runs in a mount namespace of its own (patch-main.sh), so the mount lasts until the last process in
# it ends. After a normal end or a killed Nix, none is left to keep the disk busy for a retry.
# The stock job has Nix build in the live system's /nix/var/nix/builds, which is in memory. NVIDIA's
# driver takes 1.9 GB there, and with 4 GB of memory the kernel killed Nix. Nix refuses to build
# below ROOT itself, because that is in /tmp, which anyone can write to.
set -eu
builds=/nix/var/nix/builds
mkdir -p "$1$builds" "$builds"
mount --bind "$1$builds" "$builds"
shift
exec "$@"
