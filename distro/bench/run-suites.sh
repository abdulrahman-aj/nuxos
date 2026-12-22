#!/usr/bin/env bash
# run-suites.sh [SUITE...]: build the VM suites (all five by default) and run them side by
# side, each once vm-gate.sh finds room for it. They run outside the Nix sandbox, because
# the guest needs PyPI, npm and Flathub. Each suite's log, results.json and screenshots go
# to out/TIME/SUITE. Fails if any suite does.
set -u
here=$(cd "$(dirname "$0")" && pwd)
P=$(cd "$here/../.." && pwd) # the repository, which ignores out/
out=$P/out/$(date +%m%d-%H%M%S)
(($#)) || set -- cases distro desktop distro-negative desktop-negative # longest first
mkdir -p "$out" "$P/out/tmp" # out/tmp holds the guests' disks; it may link to another drive

installables=("${@/#/path:$P/distro#checks.x86_64-linux.}")
nix build --out-link "$out/driver" "${installables[@]/%/.driver}" || exit 1
. "$here/vm-env.sh" "$out" || exit 1
echo "built in $SECONDS s; evidence in $out"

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
