#!/usr/bin/env bash
# run-virgl.sh NAME [driver args]: run-test.sh with a virgl GPU backed by the host's render node.
# Niri finds no allocator on virtio-gpu without virgl, so the greeter would stay black.
set -u
P=$(cd "$(dirname "$0")/../.." && pwd) # the repository, which ignores out/ and result-*
here=$(dirname "$0")
[[ -e $P/result-mesa ]] || nix build --out-link "$P/result-mesa" github:NixOS/nixpkgs/278fc0985ac9e8660f513971a9192699f0b63dd1#mesa
. "$here/host-gl-env.sh" "$(readlink -f "$P/result-mesa")"
export QEMU_OPTS="-vga none -device virtio-vga-gl,xres=1920,yres=1080 -display egl-headless,rendernode=${RENDER_NODE:-/dev/dri/renderD128}"
exec "$here/run-test.sh" "$@"
