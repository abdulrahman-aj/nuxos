# shellcheck shell=bash
# . vm-env.sh DIR: the environment a test driver needs outside the Nix sandbox. Keeps a link
# to Mesa in DIR, from a fixed nixpkgs: it's the host's side of the test, not NuxOS's.
mesa=$(nix build --print-out-paths --out-link "$1/mesa" github:NixOS/nixpkgs/278fc0985ac9e8660f513971a9192699f0b63dd1#mesa) || return

# A virgl GPU backed by the host's render node: Niri finds no allocator on virtio-gpu without
# it, so the greeter would stay black. The rest lets nixpkgs' QEMU find a GL driver on a host
# that isn't NixOS.
export QEMU_OPTS="-vga none -device virtio-vga-gl,xres=1920,yres=1080 -display egl-headless,rendernode=${RENDER_NODE:-/dev/dri/renderD128}"
# Flushes only guard the guest's disk against the host crashing, and the run deletes it.
QEMU_OPTS+=" -set drive.drive1.cache.no-flush=on"
# This QEMU crashes in EGL's cleanup whenever it exits, and is gone only when the host has saved
# a core dump. With the guest's memory in it, that took up to 114 seconds.
QEMU_OPTS+=" -machine dump-guest-core=off"
export __EGL_VENDOR_LIBRARY_FILENAMES=$mesa/share/glvnd/egl_vendor.d/50_mesa.json
export GBM_BACKENDS_PATH=$mesa/lib/gbm
export LIBGL_DRIVERS_PATH=$mesa/lib/dri
# The driver adds -nographic, which conflicts with -display, unless it sees a display.
export DISPLAY=:none
# QEMU offers the guest IPv6 even when the host has no route for it. pip then waits minutes
# for each IPv6 address of PyPI before it tries an IPv4 one.
export QEMU_NET_OPTS=ipv6=off
