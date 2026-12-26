# Tell the user, once per release, that NuxOS has an update, or that none has come for long.
# update-notice.nix puts `set -euo pipefail` in front.

# The lock is what's compared, not the running system: `nuxos update` moves both together, and
# whoever changed only the lock already knows about the update. It may be a link into someone's
# dotfiles, so it can be missing or unreadable.
lock=/etc/nixos/flake.lock
[[ -r $lock ]] || exit 0
# The host's own source, so a fork or another branch is compared with itself. Empty for what can't
# be asked this way, such as a local path, and for a host that chose one revision. The installer
# writes the type git, and github is Nix's short form.
# The last field is the date of nixpkgs, which the programs come from. NuxOS's own date can be newer,
# because an urgent fix can be released without newer programs. "now" if the host gave NuxOS
# another nixpkgs.
source=$(jq -r '.nodes as $nodes | $nodes[$nodes[.root].inputs.nuxos | strings] | .locked.rev as $rev
    | ($nodes[.inputs.nixpkgs | strings].locked.lastModified // "now") as $programs | .original
    | select(has("rev") | not)
    | (if .type == "github" then "https://\(.host // "github.com")/\(.owner)/\(.repo)"
       elif .type == "git" then .url | select(startswith("https://")) else empty end)
      + " \(.ref // "HEAD" | if . == "HEAD" or startswith("refs/") then . else "refs/heads/\(.)" end) \($rev) \($programs)"' "$lock")
[[ $source ]] || exit 0
read -r url ref locked programs <<<"$source"

# Not GitHub's API, and so not `nix flake metadata`: it allows 60 calls an hour from one address,
# which an office or a university shares. Git must not find the user's own settings, which could
# log in or rewrite the address, nor open a window that asks for a password. System-wide settings
# in /etc/gitconfig still apply, because a proxy may be set there.
latest=$(HOME=/var/empty XDG_CONFIG_HOME=/var/empty GIT_ASKPASS='' git -C / ls-remote "$url" "$ref")
latest=${latest%%[[:space:]]*}
[[ $latest ]] || exit 0
if [[ $latest != "$locked" ]]; then
    ! grep -qsxF "$latest" /var/lib/nuxos/left || exit 0 # `nuxos update` wouldn't install it either
    news=$latest title="NuxOS update available" text="To install it, run this in a terminal: nuxos update"
else
    # Releases come every week. A clock that no time server has set could be months ahead, so it's
    # read only after this.
    [[ $programs != now && $(timedatectl show -P NTPSynchronized) == yes ]] || exit 0
    age=$((($(date +%s) - programs) / 86400))
    ((age >= 45)) || exit 0
    news="$latest is old" title="NuxOS has had no program updates for $age days"
    # Dux shows two lines of about 55 letters.
    text="Programs such as the browser may lack security fixes. To see why: $url"
fi

announced=$STATE_DIRECTORY/announced-release
[[ $news != "$(cat "$announced" 2>/dev/null)" ]] || exit 0
echo "$news" >"$announced" # first, so that a full disk can't repeat the notification
notify-send --app-name=NuxOS --hint=boolean:suppress-sound:true "$title" "$text" || { rm "$announced"; exit 1; }
