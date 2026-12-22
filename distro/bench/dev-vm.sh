#!/usr/bin/env bash
# Try one change on a VM that stays up, instead of booting a suite.
#   dev-vm.sh start                    boot this checkout's test machine and log in
#   dev-vm.sh run [--clean] [CHECK...] build this checkout, switch the VM to it, run the checks;
#                                      --clean first gives the user an empty home and a new login
#   dev-vm.sh stop                     also happens after an hour without a run
set -u
here=$(cd "$(dirname "$0")" && pwd)
P=$(cd "$here/../.." && pwd) # the repository, which ignores out/
dir=$P/out/dev-vm
export DEV_VM_SOCKET=$dir/socket DEV_VM_TEST=$P/distro/test
mkdir -p "$dir" "$P/out/tmp"
running() { ! flock -n "$dir/lock" true; } # the VM's processes hold it

case ${1-} in
start)
    running && { echo "already running"; exit; }
    nix build --out-link "$dir/driver" "path:$P/distro#dev-vm" || exit 1
    rm -f "$DEV_VM_SOCKET"
    touch "$dir/used"
    setsid "$0" keep >"$dir/log" 2>&1 </dev/null &
    until [[ -S $DEV_VM_SOCKET ]]; do
        sleep 1
        kill -0 $! 2>/dev/null || { tail "$dir/log"; echo "the VM didn't start; see $dir/log"; exit 1; }
    done
    echo "ready after $SECONDS s, $(grep vm-gate: "$dir/log")"
    ;;
keep) # what start leaves running
    exec 8>"$dir/lock"
    flock -n 8 || exit
    . "$here/vm-env.sh" "$dir" || exit 1
    tmp=$(mktemp -d "$P/out/tmp/XXXXXX")
    TMPDIR=$tmp XDG_RUNTIME_DIR=$tmp "$here/vm-gate.sh" 3 8 "$tmp" "$dir/driver/bin/nixos-test-driver" -o "$dir" &
    echo $! >"$dir/pid"
    while kill -0 $! 2>/dev/null; do
        [[ $(find "$dir/used" -mmin -60) ]] || kill $!
        sleep 5
    done
    rm -rf "$tmp" "$DEV_VM_SOCKET"
    ;;
run)
    shift
    if ! running || [[ ! -S $DEV_VM_SOCKET ]]; then echo "no VM; run dev-vm.sh start first"; exit 1; fi
    touch "$dir/used"
    clean=
    [[ ${1-} == --clean ]] && clean=1 && shift
    system=$(nix build --out-link "$dir/system" --print-out-paths "path:$P/distro#dev-vm-system") || exit 1
    echo "-- build done after $SECONDS s"
    python3 -c 'import json, socket, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.sendall(json.dumps(sys.argv[2:]).encode() + b"\n")
for line in s.makefile(): print(line, end="", flush=True)
sys.exit(line != "PASS\n")' "$DEV_VM_SOCKET" "$system" "$clean" "$@"
    status=$?
    touch "$dir/used"
    echo "-- $SECONDS s in all. This isn't a suite pass. The VM doesn't see changes to boot, the kernel, the initrd or its
   virtual hardware, or a reboot. What earlier edits and checks left can make a check pass: --clean resets the
   home and the login but not /var, where Flatpak, for one, keeps its remotes. Only a new VM starts empty."
    exit $status
    ;;
stop)
    running || { echo "not running"; exit; }
    kill "$(<"$dir/pid")"
    while running; do sleep 0.5; done
    echo stopped
    ;;
*)
    sed -n '2,/^set/{/^set/!s/^# \?//p}' "$0"
    echo "Checks: $(sed -n '/^CHECKS/,/^}/s/^    "\([^"]*\)".*/\1/p' "$P/distro/test/dev-vm.py" | paste -sd' ')"
    ;;
esac
