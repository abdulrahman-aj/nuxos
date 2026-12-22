#!/usr/bin/env bash
# run-suites.sh [SUITE...]: build the VM suites (all four by default) and run them side by
# side, each once vm-gate.sh finds room for it. They run outside the Nix sandbox, because
# the guest needs PyPI, mise and Flathub. Each suite's log, results.json and screenshots go
# to out/TIME/SUITE. Fails if any suite does.
set -u
here=$(cd "$(dirname "$0")" && pwd)
P=$(cd "$here/../.." && pwd) # the repository, which ignores out/
out=$P/out/$(date +%m%d-%H%M%S)
(($#)) || set -- desktop distro distro-negative desktop-negative # longest first
mkdir -p "$out" "$P/out/tmp" # out/tmp holds the guests' disks; it may link to another drive

installables=("${@/#/path:$P/distro#checks.x86_64-linux.}")
nix build --out-link "$out/driver" "${installables[@]/%/.driver}" || exit 1
mesa=$(nix build --print-out-paths --out-link "$out/mesa" github:NixOS/nixpkgs/278fc0985ac9e8660f513971a9192699f0b63dd1#mesa) || exit 1
echo "built in $SECONDS s; evidence in $out"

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

run() {
    local dir=$out/$1 tmp status start=$SECONDS driver
    driver=$(readlink -f "$out"/driver* | grep -- "-nuxos-$1$")
    mkdir -p "$dir"
    tmp=$(mktemp -d "$P/out/tmp/XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    # The driver puts the guest's disk in XDG_RUNTIME_DIR before TMPDIR, and /run/user is
    # a small tmpfs.
    TMPDIR=$tmp XDG_RUNTIME_DIR=$tmp "$here/vm-gate.sh" 4 8 "$tmp" "$driver/bin/nixos-test-driver" -o "$dir" >"$dir/log" 2>&1
    status=$?
    # The suites raise unless exactly the expected checks fail, so the driver's status is the
    # verdict. A run that recorded nothing proves nothing, whatever its status.
    [[ -s $dir/results.json ]] || status=1
    echo "$( ((status)) && echo FAIL || echo PASS) $1, $((SECONDS - start)) s, failed checks:" \
        "$(jq -r '[.[] | select(.status == "fail") | .check] | join("; ")' "$dir/results.json")"
    return $status
}

trap 'trap - TERM; kill 0' TERM INT
for suite; do run "$suite" & sleep 1; done # in this order, if there's room for all
status=0
for job in $(jobs -p); do wait "$job" || status=1; done
exit $status
