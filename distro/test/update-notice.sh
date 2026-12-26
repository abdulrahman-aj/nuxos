# update-notice.sh NOTICE: run the notification's program, with stand-ins for what it asks.
set -u
export STATE_DIRECTORY=$PWD URL=https://example.org/fork RELEASED=a SYNCED=yes
sed "s|/etc/nixos/flake.lock|$PWD/flake.lock|" "$1" >notice
git() { [[ $RELEASED ]] && echo "$RELEASED refs/heads/release"; } # fails without a network
timedatectl() { echo "$SYNCED"; }
notify-send() { printf '%s\n' "${@: -2}" >>shown; }
export -f git timedatectl notify-send

installed() { # REVISION, and the ages in days of NuxOS and of its packages
    jq -n --arg rev "$1" --arg url "$URL" --argjson own "$2" --argjson packages "$3" '
        def locked(days): { rev: $rev, lastModified: (now - days * 86400 | floor) };
        { root: "root", nodes: { root: { inputs: { nuxos: "nuxos" } }, nixpkgs: { locked: locked($packages) },
          nuxos: { inputs: { nixpkgs: "nixpkgs" }, locked: locked($own), original: { type: "git", url: $url, ref: "release" } } } }' >flake.lock
}
failed=0
expect() { # CASE, and a pattern for what is shown, nothing by default
    : >shown
    bash notice
    # shellcheck disable=SC2053 # a pattern
    if [[ $(<shown) == ${2-} ]]; then echo "ok   $1"; else echo "FAIL $1: $(<shown)"; failed=1; fi
}
old="*no program updates for 50 days*security fixes*$URL"

installed a 40 44; expect "up to date"
installed a 50 50
SYNCED=no expect "old by a clock that may be wrong"
RELEASED='' expect "old, without a network"
expect "old" "$old"
expect "old, a second time"
RELEASED=b expect "a release after that" "*update available*"
RELEASED=b expect "the same release again"
installed b 1 50
RELEASED=b expect "a release without newer packages" "$old"
installed c 50 -300
RELEASED=c expect "a clock that is behind"
installed c 50 50
sed -i 's/"nixpkgs": "nixpkgs"/"nixpkgs": ["nixpkgs"]/' flake.lock
RELEASED=c expect "a nixpkgs that the user chose"
exit $failed
