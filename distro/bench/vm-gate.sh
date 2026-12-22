#!/usr/bin/env bash
# vm-gate.sh MEM_GIB DISK_GIB DIR CMD...: run CMD, which starts a VM with MEM_GIB of memory
# and writes up to DISK_GIB under DIR, once this host has room for it. Every VM job on a
# shared host should start through this gate. `vm-gate.sh` alone prints the memory to spare.
set -u
# GiB left for whoever works on the host; a CI runner, which nobody shares, sets both to 0.
keep_mem=${KEEP_MEM_GIB:-3} keep_disk=${KEEP_DISK_GIB:-10}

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
spare_disk() { echo $(($(df --output=avail -BG "$1" | tail -1 | tr -dc 0-9) - keep_disk)); }

(($#)) || { spare_mem; exit; }
mem=$1 disk=$2 dir=$3
shift 3

# One job starts at a time, holding the lock until its QEMU shows up above. A waiting job lets
# go between looks, so a smaller one that fits goes first. After 10 minutes it keeps the lock,
# so that small jobs can't hold up a large one for good.
exec 9>>~/.cache/nuxos-vm-gate.lock
room() { (($(spare_mem) > mem && $(spare_disk "$dir") >= disk)); }
# Look twice, because a suite's QEMU is gone for a moment when its guest restarts.
until flock 9 && room && sleep 3 && room; do
    ((SECONDS < 600)) && flock -u 9
    sleep 5
done
echo "vm-gate: starting at $(date +%T), $(spare_mem) GiB of memory and $(spare_disk "$dir") GiB of disk to spare"
# Priorities only count between groups with the same parent, so VMs run in the user manager,
# where batch jobs have a group of low weight. Without a user manager, as on a CI runner, run
# CMD directly. Only systemd-run may see the real XDG_RUNTIME_DIR: the suites use another one.
in_slice=(env "XDG_RUNTIME_DIR=/run/user/$UID" systemd-run --user --scope --quiet --collect
    --slice=nuxos.slice --expand-environment=no
    env -u XDG_RUNTIME_DIR ${XDG_RUNTIME_DIR+"XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR"})
"${in_slice[@]}" true 2>/dev/null || in_slice=()
set -m # its own process group, to find its QEMU and to stop all of it
"${in_slice[@]}" "$@" 9>&- &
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
