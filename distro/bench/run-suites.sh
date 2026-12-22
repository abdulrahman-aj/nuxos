#!/usr/bin/env bash
# run-suites.sh [SUITE...]: build the VM suites (all in flake.nix by default) and run them side by
# side, each once vm-gate.sh finds room for it. They run outside the Nix sandbox, because
# the guest needs PyPI, npm and Flathub. Each suite's log, results.json and screenshots go
# to out/TIME/SUITE. Fails if any suite does.
set -u
here=$(cd "$(dirname "$0")" && pwd)
P=$(cd "$here/../.." && pwd) # the repository, which ignores out/
out=$P/out/$(date +%m%d-%H%M%S)
if ((! $#)); then
    all=$(nix eval --raw "path:$P/distro#suites.x86_64-linux" --apply 's: toString (builtins.attrNames s)') || exit 1
    read -ra all <<<"$all"
    set -- "${all[@]}"
fi
mkdir -p "$out"

installables=("${@/#/path:$P/distro#suites.x86_64-linux.}")
nix build --out-link "$out/driver" "${installables[@]/%/.driver}" || exit 1
. "$here/vm-env.sh" "$out" || exit 1
# No more virtual CPUs than the host has threads. GitHub's runners have 2, and with node.nix's 8
# the first login there took 200 seconds instead of 69.
cpus=$(nproc)
export QEMU_OPTS+=" -smp $((cpus < 8 ? cpus : 8))"
echo "built in $SECONDS s; evidence in $out"

run() {
    local dir=$out/$1 status start=$SECONDS driver
    driver=$(readlink -f "$out"/driver* | grep -- "-nuxos-$1$")
    mkdir -p "$dir"
    "$here/vm-gate.sh" 4 8 "$driver/bin/nixos-test-driver" -o "$dir" >"$dir/log" 2>&1
    status=$?
    # The suites raise unless exactly the broken checks fail, so the driver's status is the
    # verdict. A run that recorded nothing proves nothing, whatever its status.
    [[ -s $dir/results.json ]] || status=1
    echo "$( ((status)) && echo FAIL || echo PASS) $1, $((SECONDS - start)) s, failed checks:" \
        "$(jq -r '[.[] | select(.status == "fail") | .check] | join("; ")' "$dir/results.json")"
    grep -aE '^(CONTROLS|UNPROVEN) ' "$dir/log" | sed 's/^/  /' # which checks nobody has seen fail
    return $status
}

trap 'trap - TERM; kill 0' TERM INT
jobs=() # not `jobs -p`, which forgets a suite that ends while others still start
for suite; do run "$suite" & jobs+=($!); sleep 1; done # in this order, if there's room for all
status=0
for job in "${jobs[@]}"; do wait "$job" || status=1; done
exit $status
