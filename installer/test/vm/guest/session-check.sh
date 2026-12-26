#!/usr/bin/env bash
# session-check.sh: run in the installed system as its user by run.py, with P (the user's
# password), R and H (the NuxOS revision and narHash the installer pinned) and UPDATE (0 skips
# the update check) in the environment. Prints what each check found, then
# "VERDICT <name> PASS" or "VERDICT <name> FAIL: <why>".
#   rebuild   the generated flake rebuilds with --no-update-lock-file, the lock is untouched,
#             and the result equals the running system
#   pin       the lock as installed pins R with narHash H, and a fresh fetch of R from GitHub
#             has narHash H
#   update    `nuxos update` moves the pin to GitHub's newer revision and switches to it; after a
#             hostname edit, the flake has #nuxos and the new name, both the same system, which
#             builds. The password check then switches to #nuxos without the edit
#   password  no password hash in /etc/nixos; the shadow hash survives a switch
#   zone      the time zone from the wizard is still set after that switch
#   failed    no unit failed this boot (journal and systemctl, system and user)
set -uo pipefail
cd "$(mktemp -d)" || exit 1
exec 2>&1
sudo() { printf '%s\n' "$P" | command sudo -S -p '' "$@"; }
# NuxOS ships no jq; read locks with Nix.
lock() { nix eval --raw --impure --expr "(builtins.fromJSON (builtins.readFile /etc/nixos/flake.lock)).nodes.nuxos.locked.$1"; }
# github ATTRIBUTE rev|ref VALUE: that attribute of a fresh fetch from the repository this host follows.
github() {
  nix eval --raw --impure --expr "(builtins.fetchTree (removeAttrs (builtins.fromJSON (builtins.readFile /etc/nixos/flake.lock)).nodes.nuxos.original [ \"ref\" \"dir\" ] // { $2 = \"$3\"; })).$1"
}
verdict() { if [[ -z $2 ]]; then echo "VERDICT $1 PASS"; else echo "VERDICT $1 FAIL:$2"; fi; echo "at $SECONDS s"; }

why=
before=$(sha256sum </etc/nixos/flake.lock)
nixos-rebuild build --flake /etc/nixos --no-update-lock-file 2>&1 | tail -5
rc=${PIPESTATUS[0]}
after=$(sha256sum </etc/nixos/flake.lock)
result=$(readlink -f result) running=$(readlink -f /run/current-system)
echo "rc=$rc lock before=${before%% *} after=${after%% *}"
echo "result:  $result"
echo "running: $running"
[[ $rc == 0 ]] || why+=" build rc=$rc;"
[[ $before == "$after" ]] || why+=" lock changed;"
[[ $result == "$running" ]] || why+=" result differs from the running system;"
verdict rebuild "$why"

why=
rev=$(lock rev)
locked=$(lock narHash)
fetched=$(github narHash rev "$R")
echo "expected rev=$R narHash=$H"
echo "installed rev=$rev narHash=$locked"
echo "fetched narHash=$fetched"
[[ -n $R && $rev == "$R" ]] || why+=" installed rev is not the expected one;"
[[ -n $H && $locked == "$H" ]] || why+=" installed narHash is not the expected one;"
[[ $fetched == "$H" ]] || why+=" fetched narHash differs;"
verdict pin "$why"

if ((UPDATE)); then
why=
before=$(lock rev) old=$(readlink -f /run/current-system)
sudo nuxos update 2>&1 | tail -25 # its exit status also depends on Flathub
after=$(lock rev)
server=$(github rev ref release)
echo "update: rev before=$before after=$after server=$server"
[[ $(readlink -f /run/current-system) != "$old" ]] || why+=" the old system still runs;"
[[ -n $server && $after == "$server" && $after != "$before" ]] || why+=" the pin did not move to the server's revision;"
sudo cp /etc/nixos/configuration.nix /etc/nixos/configuration.nix.orig
sudo sed -i 's/^\( *hostName = \)"[^"]*"/\1"nuxrenamed"/' /etc/nixos/configuration.nix
grep -n 'hostName = ' /etc/nixos/configuration.nix
echo "at $SECONDS s"
# The names and then the derivations of all systems in the flake, from one evaluation. Equal
# derivations are the same system, so building one of them is enough.
read -r -a got < <(nix eval --raw /etc/nixos#nixosConfigurations --apply \
  'c: toString (builtins.attrNames c ++ map (h: h.config.system.build.toplevel.drvPath) (builtins.attrValues c)) + "\n"')
echo "systems after a rename:"; printf '  %s\n' "${got[@]}"
[[ ${#got[@]} == 4 && ${got[*]:0:2} == "nuxos nuxrenamed" ]] || why+=" after a rename the flake doesn't have just #nuxos and #nuxrenamed;"
[[ -n ${got[2]:-} && ${got[2]} == "${got[3]:-}" ]] || why+=" the two selectors are different systems;"
echo "at $SECONDS s"
nix build --no-link --print-out-paths "${got[2]:-none}^out" 2>&1 | tail -1
rc=${PIPESTATUS[0]}
echo "build after rename rc=$rc"; [[ $rc == 0 ]] || why+=" build after rename rc=$rc;"
sudo mv /etc/nixos/configuration.nix.orig /etc/nixos/configuration.nix
verdict update "$why"
fi

why=
# The installer keeps password hashes out of the flake; the users job set the real hash
# in /etc/shadow, which a switch must not reset.
n=$(sudo grep -rlE '\$(y|6|2b)\$' /etc/nixos | wc -l)
echo "files with a hash in /etc/nixos: $n"
[[ $n == 0 ]] || why+=" a hash in /etc/nixos;"
field() { sudo getent shadow "$(id -un)" | cut -d: -f2; }
h() { field | sha256sum | cut -c1-16; }
before=$(h)
echo "shadow hash before switch: $before ($(field | cut -c1-4)...)"
[[ $(field) == '$'* ]] || why+=" no password hash in /etc/shadow;"
sudo nixos-rebuild switch --flake /etc/nixos#nuxos --no-update-lock-file 2>&1 | tail -2
rc=${PIPESTATUS[0]}
echo "switch rc=$rc"
after=$(h)
echo "shadow hash after switch:  $after"
[[ $rc == 0 ]] || why+=" switch rc=$rc;"
[[ $before == "$after" ]] || why+=" the switch changed the shadow hash;"
verdict password "$why"

why=
zone=$(timedatectl show -P Timezone)
echo "time zone: $zone"
[[ $zone == */* ]] || why+=" not one of the wizard's;" # the default is UTC, which the wizard never proposes
verdict zone "$why"

why=
journal=$(journalctl -b -q -o cat --no-pager MESSAGE_ID=d9b373ed55a64feb8242e02dbe79a49c)
units=$(systemctl --failed --no-legend --plain; systemctl --user --failed --no-legend --plain)
echo "journal (unit-failed messages this boot):"; [[ -z $journal ]] || echo "$journal"
echo "systemctl --failed:"; [[ -z $units ]] || echo "$units"
[[ -z $journal && -z $units ]] || why=" units failed;"
verdict failed "$why"
