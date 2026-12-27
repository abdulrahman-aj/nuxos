#!/usr/bin/env bash
# try.sh [--fresh] [installer [ISO]]: open this checkout, or its installer, in a window. See the README.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dir=~/.local/share/nuxos/try
fresh=
[[ ${1-} == --fresh ]] && fresh=1 && shift
installer=${1:+-installer}
iso=${2:+$(realpath -e "$2")}
disk=$dir/${installer:+iso-}disk.qcow2
mkdir -p "$dir"
exec 9>"$dir/lock"
flock -n 9 || { echo "A try VM is already open."; exit 1; }
# The gate's figure already leaves the host 3 GiB. With a person at the screen, 1 will do.
free=$(($("$here/vm-gate.sh") + 3)) mem=4
((mem < free)) || mem=$((free - 1))
need=${installer:+4} need=${need:-3} # the installer refuses a machine with less memory free
((mem >= need)) || { echo "Not enough memory: this needs $((need + 1)) GiB and $free are free. Close something and try again."; exit 1; }
[[ $fresh ]] && rm -f "$disk" "$disk.vars"
[[ $fresh && ! $installer ]] && rm -rf "$dir/nixos"

TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT
display=${DISPLAY-} opts=${QEMU_OPTS-}
. "$here/vm-env.sh" "$dir"
# QEMU offers the guest IPv6 even when the host has no route for it. pip, for one, then waits minutes
# for each IPv6 address before it tries an IPv4 one.
export QEMU_NET_OPTS=ipv6=off
export DISPLAY=$display NIX_DISK_IMAGE=$disk TMPDIR USE_TMPDIR=1 RUST_LOG=off
QEMU_OPTS="-vga none -device virtio-vga-gl,xres=1600,yres=900 -display gtk,gl=on,clipboard=on
    -device virtio-serial -chardev qemu-vdagent,id=vdagent,name=vdagent,clipboard=on
    -device virtserialport,chardev=vdagent,name=com.redhat.spice.0 -machine dump-guest-core=off $opts"
cat <<END
Disk: $disk (kept; make try$installer-fresh starts over)
Memory: $mem GiB, from the $free GiB this host has free
Ctrl+Alt+G gives the window every key, Super too, and takes them back. Ctrl+Alt+F turns full screen
on and off; Ctrl+Alt+G can't take the keys back until it's off.
Shut down from the desktop: closing the window cuts the power.
END
if [[ ! $installer ]]; then
    export TRY_NIXOS=$dir/nixos TRY_NUXOS=${here%/*}
    if [[ ! -e $TRY_NIXOS ]]; then
        new=$(nix build --no-link --print-out-paths "path:$TRY_NUXOS#try-nixos")
        (umask 022; cp -r --no-preserve=mode "$new" "$TRY_NIXOS") # the VM's user may be another one than the host's
    fi
    # The VM has this checkout in /nuxos. Here, Nix finds what the lock names in its store.
    nix flake lock "path:$TRY_NIXOS" --override-input nuxos "path:$TRY_NUXOS"
    sed -i "s|\"$TRY_NUXOS\"|\"/nuxos\"|" "$TRY_NIXOS/flake.lock"
    nix build --out-link "$dir/vm" "path:$TRY_NIXOS#nixosConfigurations.nuxos.config.system.build.vm" ||
        { echo "Your settings for the VM are in $TRY_NIXOS. make try-fresh starts over."; exit 1; }
    echo "Restarting closes the window. The next make try keeps your apps and settings, but undoes nuxos rollback."
    echo "User: nuxos   Password: nuxos"
    # The memory is fixed in the script Nix writes.
    sed "s/-m 2048 /-m $((mem * 1024)) /; s/size=2048M/size=${mem}G/" "$dir"/vm/bin/run-*-vm >"$TMPDIR/run"
    bash "$TMPDIR/run" -no-reboot # QEMU would start the system from before your changes again
    exit
fi
nix build --out-link "$dir/tools" "path:$here/..#try-tools"
if [[ ! $iso ]]; then
    echo "Building the installer. The first time takes several minutes, a 4 GB download and 16 GB of disk."
    nix build --out-link "$dir/installer" "path:$here/../../installer#iso"
    iso=$(realpath -e "$dir"/installer/iso/*.iso)
fi
cat <<END
"Erase disk" in the installer is safe here: the only disk it sees is the file above. Once NuxOS is
installed, that disk starts instead of the installer.
END
[[ -e $disk ]] || "$dir/tools/bin/qemu-img" create -q -f qcow2 "$disk" 40G
[[ -e $disk.vars ]] || install -m 644 "$dir/tools/FV/OVMF_VARS.fd" "$disk.vars"
# The disk goes first: while it's empty, the firmware moves on to the ISO.
# shellcheck disable=SC2086
"$dir/tools/bin/qemu-system-x86_64" -machine q35,accel=kvm -cpu host -smp 4 -m $((mem * 1024)) -device qemu-xhci -device usb-tablet \
    -drive "if=pflash,format=raw,readonly=on,file=$dir/tools/FV/OVMF_CODE.fd" -drive "if=pflash,format=raw,file=$disk.vars" \
    -drive "if=none,id=disk,file=$disk" -device virtio-blk,drive=disk,bootindex=1 \
    -drive "if=none,id=iso,format=raw,readonly=on,file=$iso" -device usb-storage,drive=iso,bootindex=2 \
    -nic user,model=virtio-net-pci,ipv6=off $QEMU_OPTS
