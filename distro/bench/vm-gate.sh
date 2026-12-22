#!/usr/bin/env bash
# vm-gate.sh MEM_GIB DISK_GIB CMD...: run CMD, which starts a VM with MEM_GIB of memory and
# writes up to DISK_GIB, once this host has room for it. Every VM job on a shared host should
# start through this gate. `vm-gate.sh` alone prints the memory to spare.
#
# CMD keeps its disks in TMPDIR, a new directory that is gone when CMD ends. They all go under
# ~/.cache/nuxos-vm. To use another drive on some host, make that a link; don't pass a path.
set -u
root=~/.cache/nuxos-vm
mkdir -p "$root"
chattr +C "$root" 2>/dev/null # Btrfs would fragment disk images
# GiB left for whoever works on the host. A CI runner, which nobody shares, sets both to 0.
keep_mem=${KEEP_MEM_GIB:-3}
keep_disk=${KEEP_DISK_GIB:-$(df --output=size -BG "$root/" | awk 'NR == 2 {fifth = int($1 / 5); print fifth < 50 ? fifth : 50}')}

# A guest takes its memory as it touches it, so count what each running QEMU, whoever
# started it, may still take, swapped pages included. The suites' guests peaked at 276 MiB
# above their -m, which is QEMU's own, so count 512.
spare_mem() {
    local free owed=0 pid size rss
    free=$(awk '/^MemAvailable/ {print int($2 / 1024)}' /proc/meminfo)
    for pid in $(pgrep qemu-system); do
        size=$(tr '\0' '\n' <"/proc/$pid/cmdline" | awk 'last == "-m" {print int($0)} {last = $0}')
        rss=$(awk '/^VmRSS/ {print int($2 / 1024)}' "/proc/$pid/status")
        ((size + 512 > rss)) && ((owed += size + 512 - rss))
    done 2>/dev/null
    echo $(((free - owed) / 1024 - keep_mem))
}
# The share of the last 10 seconds in which every busy process waited for a disk. On a SATA SSD it
# was under 10 with three VM jobs, and 20 to 41 once the drive was busy all the time. Another job
# would then slow all of them down. Some kernels don't report it.
disk_wait() { awk -F '[= ]' '/^full/ {full = int($3)} END {print full + 0}' /proc/pressure/io 2>/dev/null || echo 0; }
spare_disk() { echo $(($(df --output=avail -BG "$root/" | tail -1 | tr -dc 0-9) - keep_disk)); }

(($#)) || { spare_mem; exit; }
[[ $1 =~ ^[0-9]+$ && $2 =~ ^[0-9]+$ && $# -gt 2 && ! -d $3 ]] || { sed -n '2,/^set/s/^# \?//p' "$0"; exit 2; }
mem=$1 disk=$2
shift 2

# One job starts at a time, holding the lock until its QEMU shows up above. A waiting job lets
# go between looks, so a smaller one that fits goes first. After 10 minutes it keeps the lock,
# so that small jobs can't hold up a large one for good, and no longer waits for a quieter disk.
exec 9>>~/.cache/nuxos-vm-gate.lock
room() { (($(spare_mem) > mem && $(spare_disk) >= disk && (SECONDS >= 600 || $(disk_wait) < 20))); }
# Look twice, because a suite's QEMU is gone for a moment when its guest restarts.
told=-300 # say so now and then, because a silent log looks like a job that hangs
until flock 9 && room && sleep 3 && room; do
    ((SECONDS - told < 300)) || { told=$SECONDS; echo "vm-gate: waiting at $(date +%T) for over $mem GiB of memory and $disk GiB of disk; $(spare_mem) and $(spare_disk) to spare, processes wait for the disk $(disk_wait)% of the time (under 20 to start)"; }
    ((SECONDS < 600)) && flock -u 9
    sleep 5
done
echo "vm-gate: starting at $(date +%T), $(spare_mem) GiB of memory and $(spare_disk) GiB of disk to spare"
# Each job holds a lock on its directory, so one that nobody holds was left by a job that got killed.
for old in "$root"/job.*/; do flock -n "$old" rm -rf "$old"; done 2>/dev/null
dir=$(mktemp -d "$root/job.XXXXXX")
exec 8<"$dir"
flock 8
trap 'rm -rf "$dir"' EXIT
# Priorities only count between groups with the same parent, so VMs run in the user manager,
# where batch jobs have a group of low weight. Without a user manager, as on a CI runner, run
# CMD directly. The test driver puts the guest's disk in XDG_RUNTIME_DIR before TMPDIR, and
# /run/user is a small tmpfs, so only systemd-run may see the real one.
in_slice=(env "XDG_RUNTIME_DIR=/run/user/$UID" systemd-run --user --scope --quiet --collect
    --slice=nuxos.slice --expand-environment=no)
"${in_slice[@]}" true 2>/dev/null || in_slice=()
set -m # its own process group, to find its QEMU and to stop all of it
"${in_slice[@]}" env TMPDIR="$dir" XDG_RUNTIME_DIR="$dir" "$@" 9>&- &
job=$!
trap 'kill -- -$job' TERM INT
for _ in {1..60}; do
    pgrep -g $job qemu-system >/dev/null && break
    kill -0 $job 2>/dev/null || break
    sleep 1
done
exec 9>&-
wait $job
status=$?
kill -- -$job 2>/dev/null # a driver that was killed leaves its QEMU running
exit $status
