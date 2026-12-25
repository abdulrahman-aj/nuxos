# Tell the user, once per release, that NuxOS has an update. update-notice.nix puts
# `set -euo pipefail` in front.

# The lock is what's compared, not the running system: `nuxos update` moves both together, and
# whoever changed only the lock already knows about the update. It may be a link into someone's
# dotfiles, so it can be missing or unreadable.
lock=/etc/nixos/flake.lock
[[ -r $lock ]] || exit 0
# The host's own source, so a fork or another branch is compared with itself. Empty for what can't
# be asked this way, such as a local path, and for a host that chose one revision.
source=$(jq -r '.nodes[.nodes[.root].inputs.nuxos | strings]
    | select(.original.type == "github" and (.original | has("rev") | not))
    | "https://\(.original.host // "github.com")/\(.original.owner)/\(.original.repo)"
      + " \(.original | if .ref then "refs/heads/\(.ref)" else "HEAD" end) \(.locked.rev)"' "$lock")
[[ $source ]] || exit 0
read -r url ref locked <<<"$source"

# Not GitHub's API, and so not `nix flake metadata`: it allows 60 calls an hour from one address,
# which an office or a university shares. Git must not find the user's own settings, which could
# log in or rewrite the address, nor open a window that asks for a password. System-wide settings
# in /etc/gitconfig still apply, because a proxy may be set there.
latest=$(HOME=/var/empty XDG_CONFIG_HOME=/var/empty GIT_ASKPASS='' git -C / ls-remote "$url" "$ref")
latest=${latest%%[[:space:]]*}
[[ $latest && $latest != "$locked" ]] || exit 0
# Installed before, so the user went back from it, and `nuxos update` wouldn't install it either.
! grep -qsF "$latest" /nix/var/nix/profiles/system-*-link/etc/nuxos/flake.lock || exit 0

announced=$STATE_DIRECTORY/announced-release
[[ $latest != "$(cat "$announced" 2>/dev/null)" ]] || exit 0
echo "$latest" >"$announced" # first, so that a full disk can't repeat the notification
notify-send --app-name=NuxOS --hint=boolean:suppress-sound:true "NuxOS update available" \
    "To install it, run this in a terminal: nuxos update" || { rm "$announced"; exit 1; }
