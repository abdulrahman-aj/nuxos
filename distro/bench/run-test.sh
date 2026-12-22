#!/usr/bin/env bash
# run-test.sh NAME [driver args]: run the VM test outside the Nix sandbox
# (the guest needs PyPI, mise and Flathub), with outputs under out/NAME.
set -u
P=$(cd "$(dirname "$0")/../.." && pwd) # the repository, which ignores out/ and result-*
out=$P/out/$1
shift
mkdir -p "$out" "$P/out/tmp/$(basename "$out")"
cg=/sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)
avail=$(awk '/MemAvailable/ {print int($2 / 1048576)}' /proc/meminfo)
# Inside a memory-limited cgroup the host's MemAvailable overstates what the VM can use.
max=$(cat "$cg/memory.max" 2>/dev/null || echo max)
if [[ $max != max ]]; then
    room=$(( (max - $(cat "$cg/memory.current")) / 1073741824 ))
    ((room < avail)) && avail=$room
fi
# VM images go under $P/out/tmp, which may not be on /.
avail_disk=$(df --output=avail -BG "$P" | tail -1 | tr -dc 0-9)
{
    echo "usable memory ${avail} GiB (MemAvailable, capped by cgroup memory.max $max)"
    df -h "$P"
} | tee "$out/preflight.txt"
((avail >= 12)) || { echo "need 12 GiB usable memory for an 8 GiB guest" >&2; exit 1; }
# A full distro run writes about 4 GB of guest image; lower MIN_DISK_GB only on a host
# whose other users leave the disk alone while the run lasts.
min_disk=${MIN_DISK_GB:-15}
((avail_disk >= min_disk)) || { echo "need $min_disk GB free disk under $P" >&2; exit 1; }
export TMPDIR=$P/out/tmp/$(basename "$out")
# The driver puts VM state (the guest disk) in XDG_RUNTIME_DIR before TMPDIR. Under
# systemd-run --user that is the host user's 3 GiB /run/user tmpfs: it filled and the guest got EIO.
export XDG_RUNTIME_DIR=$TMPDIR
"$P/result-driver/bin/nixos-test-driver" -o "$out" "$@"
status=$?
# The suites raise when their recorded results aren't the expected ones, so the driver's
# status is the verdict. A run that recorded nothing proves nothing, whatever its status.
[[ -s $out/results.json ]] || { echo "no results.json in $out" >&2; exit 1; }
echo "driver exit $status; failed checks: $(jq -r '[.[] | select(.status == "fail") | .check] | join("; ")' "$out/results.json")"
exit "$status"
