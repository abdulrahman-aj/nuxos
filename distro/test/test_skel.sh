#!/usr/bin/env bash
# test_skel.sh SCRIPT: a home gets each starter file once, and nothing of the user's changes.
set -eu
script=$(realpath "$1") tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
skel=$tmp/skel config=.config/niri/config.kdl binds=.config/niri/dms/binds.kdl
lock=.config/dms/config.d/00-nuxos-lock.json settings=.config/dms/settings.json
fail() { echo "FAIL: $*" >&2; exit 1; }
# Before the first login in it, a home can get files of the user's.
new_home() { root=$tmp/$1; mkdir -p "$root/.local/state/nuxos"; }
login() { HOME=$root STATE_DIRECTORY=$root/.local/state/nuxos bash "$script" "$skel"; }
ship() { install -Dm444 <(echo "$2") "$skel/$1"; }
put() { install -Dm644 <(echo "$2") "$root/$1"; }
has() { local f; for f; do cmp -s "$skel/$f" "$root/$f" || fail "$root lacks $f"; done; }
hasnt() { local f; for f; do [[ ! -e $root/$f ]] || fail "$root has $f"; done; }
for f in .bash_profile "$binds" "$lock"; do ship "$f" "starter $f"; done
ship "$config" 'include "/etc/nuxos/niri/defaults.kdl"'

new_home used
login
has .bash_profile "$config" "$binds" "$lock"
[[ -w $root/$config && ! -L $root/$config ]] || fail "the user can't edit the copy"
echo mine >>"$root/$config"
put "$settings" '{}' # as Dux does when any setting changes
rm "$root/.bash_profile" "$root/$binds"
: >"$root/$lock"
login
hasnt .bash_profile "$binds"
[[ ! -s $root/$lock ]] || fail "a file that the user emptied is back"
grep -q mine "$root/$config" || fail "the user's change is gone"

new_home before # the list existed: its files are recognized, so that deleting one works at once
cp -r --no-preserve=mode "$skel/." "$root"
login
rm "$root/.bash_profile" "$root/$binds"
login
hasnt .bash_profile "$binds"

new_home own
put "$config" mine
put "$settings" '{}'
ln -s /nonexistent "$root/.bash_profile"
login
hasnt "$binds" "$lock"
[[ $(<"$root/$config") == mine ]] || fail "the user's file was replaced"
[[ $(readlink "$root/.bash_profile") == /nonexistent ]] || fail "the user's link was replaced"
rm "$root/$config" "$root/$settings" "$root/.bash_profile"
login
has .bash_profile "$config" "$binds" "$lock"

new_home dotfiles # linked before the first login, and removed later
mkdir -p "$root/dotfiles" "$root/.config/niri/dms"
echo mine >"$root/dotfiles/config.kdl"
ln -s ../../dotfiles/config.kdl "$root/$config"
login
: >"$root/$binds" # as Dux does when it's missing
login
[[ ! -s $root/$binds ]] || fail "the user's config.kdl got NuxOS's shortcuts"
rm "$root/$config"
login
has "$config" "$binds"
[[ $(<"$root/dotfiles/config.kdl") == mine ]] || fail "the dotfiles changed"

new_home elsewhere # a home that is itself a link
ln -s elsewhere "$tmp/alias"
root=$tmp/alias
login
has .bash_profile "$config" "$binds" "$lock"

new_home linked # as Stow does with a folder that only the dotfiles have
mkdir -p "$root/dotfiles/niri" "$root/.config"
ln -s ../dotfiles/niri "$root/.config/niri"
login
[[ ! $(ls -A "$root/dotfiles/niri") ]] || fail "the dotfiles got a starter file"
has "$lock"
rm "$root/.config/niri"
login
has "$config" "$binds"

new_home filled # one of Dux's Niri files has the user's own shortcuts, and another file is still empty
put "$binds" mine
: >"$root/.bash_profile"
login
has "$config"
[[ $(<"$root/$binds") == mine ]] || fail "the user's shortcuts were replaced"
[[ ! -s $root/.bash_profile ]] || fail "a file that a program was about to fill was replaced"

new_home busy # a program of the user's writes the file just before ours goes in its place
# shellcheck disable=SC2329 # the script calls it
mv() { echo mine >"${@: -1}"; command mv "$@"; }
export -f mv
login
unset -f mv
for f in .bash_profile "$config" "$binds" "$lock"; do
    [[ $(<"$root/$f") == mine ]] || fail "the user's new $f was replaced"
    [[ ! -e $root/$f.nuxos-new ]] || fail "a copy of $f stayed behind"
done

new_home interrupted # the power goes when a file is there but still empty
# shellcheck disable=SC2329 # the script calls it
install() { command install -D /dev/null "${@: -1}"; kill -9 "$BASHPID"; }
export -f install
login || true
unset -f install
hasnt .bash_profile "$config" "$binds" "$lock"
login
has .bash_profile "$config" "$binds" "$lock"

# An update brings new files, also beside a changed config.kdl and the settings.json that Dux wrote.
root=$tmp/used
ship .config/niri/dms/new.kdl new
ship .config/dms/config.d/new.json new
login
has .config/niri/dms/new.kdl .config/dms/config.d/new.json
hasnt .bash_profile "$binds"

# The guide arrives in an update. One link was already in place when a login was interrupted.
skill=$tmp/skills/nuxos shared=.agents/skills/nuxos claude=.claude/skills/nuxos
[[ ! -L $root/$shared && ! -L $root/$claude ]] || fail "linked a missing guide"
mkdir -p "$skill" "$root/.git" "$root/.claude/skills"
ln -s "$skill" "$root/$claude"
login
for f in "$shared" "$claude"; do [[ $root/$f -ef $skill ]] || fail "wrong guide at $f"; done
rm "$root/$shared" "$root/$claude"
login
hasnt "$shared" "$claude"

new_home personal
put "$claude/SKILL.md" mine
login
[[ $root/$shared -ef $skill ]] || fail "a personal Claude skill blocked the shared guide"
[[ $(<"$root/$claude/SKILL.md") == mine ]] || fail "replaced a personal skill"

new_home managed
mkdir -p "$root/dotfiles" "$root/.claude"
ln -s "$root/dotfiles" "$root/.agents"
ln -s "$root/dotfiles" "$root/.claude/skills"
login
[[ ! $(ls -A "$root/dotfiles") ]] || fail "linked into dotfiles"
rm "$root/.agents" "$root/.claude/skills"
mkdir -p "$root/.agents/skills/.git" "$root/.claude/.git"
login
hasnt "$shared" "$claude"
rm -r "$root/.agents/skills/.git" "$root/.claude/.git"
ln -s /nonexistent "$root/$shared"
login
[[ $(readlink "$root/$shared") == /nonexistent ]] || fail "replaced a broken skill link"
[[ $root/$claude -ef $skill ]] || fail "skipped guide never offered again"
echo ok
