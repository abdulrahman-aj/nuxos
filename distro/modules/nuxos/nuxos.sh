# nuxos: add apps, change this machine's settings, update NuxOS, or undo an update. update.nix checks it
# with shellcheck and puts `set -euo pipefail` in front.
profile=/nix/var/nix/profiles/system

# Applying a change would switch to the installed version, which may be the one that somebody just
# left through the boot menu.
installed_runs() {
    [[ ! $profile -ef /run/current-system ]] || return 0
    echo "A change can't be applied now, because the running version isn't the installed one. Wait for a running update, or restart. If that doesn't help, run: nuxos update
If you started an older version from the boot menu and want to stay on it, run: nuxos rollback" >&2
    return 1
}

# As the user, whose editor it is. It gets a copy, because the file may change while it's open, such as
# by `nuxos add`. apply_edit does what needs root.
edit() {
    local answer='' status=0
    ((EUID)) || { echo "Run this without sudo. It asks for the password itself." >&2; return 1; }
    installed_runs
    set -- "${1#/etc/nixos/}"
    file=$(realpath -e "/etc/nixos/$1")
    dir=$(mktemp -d)
    copy=$dir/copy/${file##*/} # with its name, for the editor's colors
    tee "$dir/first" "$dir/last" <"$file" | install -Dm600 /dev/stdin "$copy" # last is what the file should have now
    # Not local, because the trap runs outside. It tells where a text is that isn't in the file, whatever the reason.
    # The folder stays, and /tmp loses it by age: an editor may save beside the copy, under a name that the user
    # chose, or after somebody closed the terminal.
    trap 'cmp -s "$copy" "$file" || { cmp -s "$copy" "$dir/first" && cmp -s "$copy" "$dir/last"; } ||
        echo "$file does not have your text now. It is kept in $copy"' EXIT
    open_editor || status=$?
    if cmp -s "$copy" "$dir/last"; then
        ((status == 0)) || { echo "The editor failed. Nothing changed."; return "$status"; }
        echo "Nothing changed. To apply an earlier edit, run: nuxos apply"
        return
    fi
    echo "Applying the settings. If an update is running, this waits for it."
    while true; do
        sudo "$0" apply-edit "$1" "$file" "$dir" && return
        cmp -s "$copy" "$file" || return 1 # not written, and the reason is above
        read -rp "Edit again (e), undo the edit (u), or leave it for later (Enter)? " answer
        case $answer in
        e) open_editor || true ;; # it may have saved something
        u) cp "$dir/first" "$copy" ;;
        *)
            still "$1" "$copy" || return
            if cmp -s "$copy" "$dir/first"; then
                echo "The edit is undone, but the old settings could not be applied. To try again, run: sudo nixos-rebuild switch"
            else
                echo "The edit stays in $file. To apply it later, run: nuxos apply. Until it works, other nuxos commands may fail too."
            fi
            return 1
            ;;
        esac
    done
}
# The part of `edit` that runs as root: one process, so that nobody gets in between writing the file and applying it.
apply_edit() { # NAME FILE DIR, as in `edit`
    take_lock
    file=$2 copy=$3/copy/${2##*/}
    still "$1" "$3/last" || exit
    # The guard again, because a rollback may have run while the editor was open. Undoing only puts the text back,
    # and after this edit's own failed switch, the installed version may not be the running one.
    cmp -s "$copy" "$3/first" || [[ -e $3/partly ]] || installed_runs || exit
    stage "$file" "$copy"
    cp "$copy" "$3/last"
    mv "$staged" "$file"
    if cmp -s "$file" "$3/first"; then
        echo "The edit is undone."
        [[ -e $3/partly ]] || exit 0 # otherwise the system has to go back too
    fi
    apply_settings
    ((status == 0)) || [[ ! $profile -ef $tmp/system ]] || touch "$3/partly"
}
# still NAME TEXT: whether /etc/nixos/NAME is the same file as at the start, and has the text in TEXT.
still() {
    [[ $(realpath "/etc/nixos/$1") != "$file" ]] || ! cmp -s "$file" "$2" || return 0
    echo "/etc/nixos/$1 was changed elsewhere meanwhile, so it stays as it is now. To go on, run nuxos edit again."
    return 1
}
open_editor() { sh -c "${VISUAL:-${EDITOR:-nano}} \"\$1\"" editor "$copy"; } # the shell splits off its arguments

# In apps.nix as the template has it, an app is a line of the list, and a setting a line with two
# spaces. What a person writes in another way isn't touched, but `settings` finds it, to say so.
list='/^  environment\.systemPackages = with pkgs; \[$/,/^  \]/'

# What can come next, for Tab: the last word may be there in part. completion.bash and completion.fish ask.
choices() {
    case $#:${1-} in
    1:*) printf '%s\n' update rollback add remove enable disable edit apply run shell ;;
    *:add | *:enable)
        printf '%s\n' -y --yes
        if [[ $1 == add ]]; then cat "$NUXOS_PACKAGES"; return; fi
        echo --join-group=
        local word
        for word in "${@:2:$#-2}"; do [[ $word == -* ]] || return 0; done
        cat "$NUXOS_SETTINGS" ;;
    *:shell | 2:run) cat "$NUXOS_PACKAGES" ;;
    *:remove) sed -nE "$list s/^    (pkgs\.)?([A-Za-z0-9_.-]+)( *#.*)?\$/\2/p" /etc/nixos/apps.nix ;;
    2:disable) sed -nE 's/^ *(([A-Za-z0-9_-]+\.)*([A-Za-z0-9_-]+))\.enable *= *true *;.*/\1\n\3/p' /etc/nixos/apps.nix ;;
    2:edit) (cd /etc/nixos && printf '%s\n' *.nix) ;;
    esac
}

[[ ${2-} != @(-h|--help) || $1 == complete ]] || set -- help
original=("$@")
yes=false join=
if [[ ${1-} == @(add|enable|remove|disable) ]]; then
    args=("$1")
    for arg in "${@:2}"; do
        case $1:$arg in
        add:-y | add:--yes | enable:-y | enable:--yes) yes=true ;;
        enable:--join-group=?*) [[ ! $join ]] || { args=(help); break; }; join=${arg#*=} ;;
        *:-*) args=(help); break ;;
        *) args+=("$arg") ;;
        esac
    done
    set -- "${args[@]}"
fi

# Everything else starts this again as root, so sudo asks for the password once. An update leaves
# root only for the caller's own Flatpak apps.
case ${1-}:$# in
edit:1 | edit:2) edit "${2-personal.nix}"; exit ;;
apply-edit:4) ;; # only for `edit`, which runs it as root
complete:*) choices "${@:2}"; exit ;;
run:[!1]* | run:1?* | shell:[!1]* | shell:1?*) ;; # as the user
update:1 | rollback:1 | apply:1 | enable:2 | disable:2 | add:[!1]* | add:1?* | remove:[!1]* | remove:1?*)
    if [[ $1 == @(add|enable) && ! -t 0 ]] && ! $yes; then
        echo "Without a terminal, use nuxos $1 -y to confirm the change." >&2
        exit 1
    fi
    ((EUID == 0)) || exec sudo "$0" "${original[@]}" ;;
*)
    echo "usage: nuxos update         update the system and Flatpak apps
       nuxos rollback       go back to the version before, or stay on one started from the boot menu
       nuxos add [-y] NAME...  add apps and other programs
       nuxos remove NAME... take out what you added
       nuxos enable [-y] [--join-group=NAME] NAME  have NixOS set something up, such as docker
       nuxos disable NAME   undo what enable did
       nuxos run NAME [ARGUMENTS]...  start a program without installing it
       nuxos shell NAME...  open a shell that has these programs, until you type exit
       nuxos edit [FILE]    change personal.nix, or another file in /etc/nixos, and apply it
       nuxos apply          apply what you changed in /etc/nixos in another way, without an update

  -y, --yes          add or enable without asking, without joining any group
  --join-group=NAME  also join this setting's named group without asking" >&2
    exit 2
    ;;
esac

# Dux's update button and a terminal can start two at once.
take_lock() { # [--nonblock]
    exec {running}>/run/nuxos-update.lock
    flock "$@" "$running" || { echo "Another nuxos command is changing the system." >&2; exit 1; }
    # Nix fetches with Git, which would tidy up its cache in the background and keep the lock open meanwhile.
    export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=maintenance.autoDetach GIT_CONFIG_VALUE_0=false
}

left=/var/lib/nuxos/left # what the user went back from: NuxOS revisions and systems, one on each line
rolled_back=/run/nuxos-rolled-back # the system that `nuxos rollback` chose for the next start
tmp=$(mktemp -d)
staged=
copy= # of $flake with a change, for Nix
trap 'rm -rf "$tmp" "$left.new" ${staged:+"$staged"}' EXIT
trap 'exit 130' INT # or Ctrl+C would stop one step and start the next
trap 'exit 129' HUP # or a closed terminal could leave the files above behind
status=0
results=() # printed last, together
fail() { status=1 results+=("$1"); }
unchanged() { printf '%s\n' '' "${results[@]}" "Nothing changed."; exit 0; }

# /etc/nixos may be a link into someone's dotfiles.
flake=$(dirname "$(realpath /etc/nixos/flake.nix)")
lock=$(realpath "$flake/flake.lock")

# stage FILE NEW: beside FILE, with its owner, to be renamed later: a full disk stops everything here.
stage() { staged=$(mktemp "$1.XXXXXX") && cp -p --attributes-only "$1" "$staged" && cat "$2" >"$staged"; }

# The NuxOS revision that a lock names. Nothing if the host's input has no revision or another name.
revision() { jq -r '.nodes[.nodes[.root].inputs.nuxos].locked.rev // empty' "$1" 2>/dev/null || true; }
# A system's lines in the list. The user's own changes make another system of the same revision.
lines() { realpath "$1" && revision "$1/etc/nuxos/flake.lock"; }
was_left() { grep -qsxFf - "$left"; } # any of the lines it reads

kernel_notice() {
    if ! [[ /run/booted-system/kernel -ef /run/current-system/kernel &&
        /run/booted-system/kernel-modules -ef /run/current-system/kernel-modules ]]; then
        echo "Restart to use the new kernel."
    fi
}

# build_and_switch WHAT DONE NAME: to the system with $tmp/new instead of $tmp/old as NAME in $flake.
# The messages say that WHAT is or isn't DONE.
build_and_switch() {
    local file new source dir unseen installed switched=true
    # Built from a copy, because each system keeps the lock it finds there. Nix makes the copy,
    # without files that Git doesn't track, and would download a registry for it. The lock always
    # has to be there, or Nix would take the newest NuxOS.
    # `nuxos` is the name that every host keeps, whatever its hostname (lib.host in flake.nix).
    if ! { nix flake prefetch --flake-registry "" --json "$flake" >"$tmp/flake.json" &&
        source=$(jq -r .storePath "$tmp/flake.json") && dir=$(jq -r '.locked.dir // ""' "$tmp/flake.json") &&
        cp -r "$source" "$tmp/source" && cp --remove-destination "$flake/flake.lock" "$tmp/source/$dir/" &&
        cp --remove-destination "$tmp/new" "$tmp/source/$dir/$3" &&
        copy="path:$tmp/source?dir=$dir" &&
        nix build "$copy#nixosConfigurations.nuxos.config.system.build.toplevel" --out-link "$tmp/system" --no-write-lock-file; }; then
        fail "$1: not $2, because the new system could not be built. Nothing changed."
        # From a copy, Nix can't tell that a file is missing because of Git.
        unseen=$(git -C "$flake" ls-files --others -- '*.nix' 2>/dev/null | paste -sd ' ') || true
        [[ ! $unseen ]] || results+=("Nix sees only files that Git tracks, so not: $unseen. If the system needs that, run git add with it first.")
        return 1
    fi
    if ! cmp -s "$flake/$3" "$tmp/old"; then
        fail "$1: not $2, because $flake/$3 was edited meanwhile. Run this again."
        return 1
    fi
    file=$(realpath "$flake/$3")
    if ! stage "$file" "$tmp/new"; then
        fail "$1: not $2, because $file could not be written. Nothing changed."
        return 1
    fi
    new=$(realpath "$tmp/system")
    # The file goes with the installed system, also when switching fails: with the old lock and the
    # new system, the next nixos-rebuild would quietly go back. So Ctrl+C or a closed terminal
    # can't stop this part.
    trap '' INT HUP
    if [[ $(realpath /run/current-system "$profile" | uniq) != "$new" ]]; then
        if [[ $2 == updated ]]; then
            nixos-rebuild switch --store-path "$new" --diff || switched=false
        else
            echo "Applying changes..."
            # A failed unit makes the switch fail too. Keep the whole report, including the
            # version changes, for that case.
            nixos-rebuild switch --store-path "$new" --diff >"$tmp/switch" 2>&1 || switched=false
        fi
    fi
    installed=$(realpath "$profile")
    if [[ $installed == "$new" ]] && ! cmp -s "$tmp/old" "$tmp/new"; then mv "$staged" "$file"; fi
    trap 'exit 130' INT
    trap 'exit 129' HUP
    if $switched; then
        [[ $2 == updated ]] || kernel_notice
        return 0
    fi
    [[ ! -f $tmp/switch ]] || cat "$tmp/switch" >&2
    if [[ $installed != "$new" ]]; then
        fail "$1: not $2, because the new system could not be installed. The error is above. Nothing changed."
    else
        fail "$1: $2 in the installed system, but switching to it failed. The error is above. The boot menu still has the previous system."
    fi
    return 1
}

# lookup FLAKE CALL [OPTIONS]...: what lookup.nix says about FLAKE's system, or else Nix's reason, without the
# trace and without its ways around an insecure package.
lookup() {
    nix eval --json --no-write-lock-file "${@:3}" "$1#nixosConfigurations.nuxos" \
        --apply "system: (($(<"$NUXOS_LOOKUP")) system).$2" >"$tmp/answer" 2>"$tmp/error" && return
    awk '/^ *error:/ { text = "" } /You can install it anyway/ { exit } { text = text $0 "\n" } END { printf "%s", text }' "$tmp/error" >&2
    return 1
}
# The same for an answer with a text, which it prints. Fails if there is nothing to go on with.
explain() { lookup "$flake" "$1" --reference-lock-file "$lock" && jq -r '.text[]' "$tmp/answer" && jq -e .ok "$tmp/answer" >/dev/null; }

confirm() { # QUESTION DEFAULT
    local answer
    read -rp "$1 " answer || { echo; return 1; }
    [[ ${answer:-$2} == [Yy]* ]]
}

app() { local name=${1#pkgs.}; echo "^    (pkgs\.)?${name//./\\.}( *#.*)?\$"; }
in_list() { sed -n "$list p" "$tmp/old" | grep -qE "$(app "$1")"; }
drop() { sed -Ei "$list { /$(app "$1")/d }" "$tmp/new"; }
settings() { sed -nE "s/^ *(([A-Za-z0-9_.-]+\.)?${1//./\\.})\.enable *= *true *;.*/\1/p" "$tmp/old"; }
a_name='^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*$'
insert() { # ADDRESS CLOSING LINE...: before the line CLOSING
    local lines
    lines=$(printf '\\n%s' "${@:3}")
    sed -i "$1 s/^$2\$/${lines#\\n}\n&/" "$tmp/new"
    ! cmp -s "$tmp/old" "$tmp/new" ||
        fail "$flake/apps.nix isn't written as expected. To add this yourself, run: nuxos edit apps.nix${lines//\\n/$'\n'}"
}

# Asks, and makes the change in $tmp/new. Fails if there is nothing to build.
change_apps() {
    local command=$1 name names new=() lines=() package group groups=() on member user=${SUDO_USER-}
    shift
    mapfile -t names < <(printf '%s\n' "$@" | awk '{ name = $0; sub(/^pkgs\./, "", name) } !seen[name]++') # each once
    set -- "${names[@]}"
    [[ $command != *able ]] || set -- "${1%.enable}" # as the options are written
    what=$* hints=() note= # for the messages
    cp "$flake/apps.nix" "$tmp/old" && cp "$tmp/old" "$tmp/new" || return
    if grep -q '^[^#]*/\*' "$tmp/old"; then # the list could be inside it
        fail "$flake/apps.nix has a block comment (/* */), which this command can't read. To change the file yourself, run: nuxos edit apps.nix"
        return 1
    fi
    for name; do
        if [[ ! $name =~ $a_name ]]; then
            fail "$name can't be a name."
        elif [[ $command == add ]]; then
            if in_list "$name"; then results+=("$name is in your apps already."); else new+=("$name"); fi
        elif [[ $command == remove ]]; then
            if in_list "$name"; then
                drop "$name"
            elif [[ $(settings "${name%.enable}") ]]; then
                fail "$name is a setting. To turn it off: nuxos disable $name"
            else
                fail "$name has no line in your list of apps. To look for it: nuxos edit apps.nix"
            fi
        fi
    done
    ((status == 0)) || return
    case $command in
    add)
        set -- "${new[@]}"
        # Not an error, because the apps are there, as with other package managers.
        (($#)) || unchanged
        what=$*
        explain "add [ $(printf '"%s" ' "$@")]" || return
        $yes || confirm "Add to your apps? [Y/n]" y || return
        set -- "${@#pkgs.}"
        insert "$list" '  \];' "${@/#/    }"
        ;;
    enable)
        explain "enable \"$1\"" || return
        { read -r what; read -r package; read -r on; } < <(jq -r '.setting, .package, .on' "$tmp/answer")
        if [[ $join ]]; then
            if [[ ! $user || $user == root ]]; then
                fail "Run this as yourself so that NuxOS knows who to add to the group."
                return 1
            elif ! jq -e --arg g "$join" '.groups | has($g)' "$tmp/answer" >/dev/null; then
                fail "$what doesn't offer the group $join."
                return 1
            fi
            groups=("$join")
        elif $yes || [[ $on == false && $user && $user != root ]]; then
            mapfile -t groups < <(jq -r '.groups | keys[]' "$tmp/answer")
        fi
        if [[ $package ]] && in_list "$package"; then
            echo "Takes $package out of your list of apps, because this brings its own copy."
        else
            package=
        fi
        if ! $on; then
            $yes || confirm "Enable it? [y/N]" n || return
            lines=("  $what.enable = true;${package:+ # instead of the app $package}")
        fi
        local options=
        $yes && options="-y "
        for group in "${groups[@]}"; do
            if jq -e --arg g "$group" --arg u "$user" '.groups[$g].members | index($u)' "$tmp/answer" >/dev/null; then
                echo "You're already in the group $group."
                continue
            fi
            if [[ $join ]] || ! $yes; then
                echo
                if [[ $what == virtualisation.docker && $group == docker ]]; then
                    echo "The docker group lets you use Docker without sudo."
                else
                    jq -r --arg g "$group" '.groups[$g].says' "$tmp/answer"
                fi
                echo "With some groups, such as docker, any program you run could then
take over the system without a password."
            fi
            member="  users.groups.$group.members = [ \"${user:-YOUR_USER}\" ];"
            if $on && [[ $(settings "$what") != "$what" ]]; then
                echo "This was enabled elsewhere. To join, run nuxos edit and add:"
                echo "$member"
                [[ ! $join ]] || return 1
            elif [[ $join ]] || { ! $yes && confirm "Join the group $group? [y/N]" n; }; then
                # The comment has `disable` take it out too. On the setting's own line, a formatter would split them.
                lines+=("$member # with $what")
                note=" You join the group $group at your next login."
                hints=()
                break
            else
                hints+=("To join $group: nuxos enable ${options}--join-group=$group $1")
            fi
        done
        ((${#lines[@]})) || { results+=("${hints[@]}"); unchanged; }
        if ((${#groups[@]} == 1 && ${#hints[@]})) && [[ $user ]]; then note=" You're not in its group."; fi
        # Blank lines may follow. In a UTF-8 locale, grep would also skip a line that isn't valid UTF-8.
        insert "$(LC_ALL=C grep -an '[^[:space:]]' "$tmp/new" | tail -n1 | cut -d: -f1)" '}' "${lines[@]}"
        [[ ! $package ]] || drop "$package" # last, because insert looks for a difference
        ;;
    disable)
        what=$(settings "$1")
        if [[ $what == *$'\n'* ]]; then
            fail "Several settings have that name. Run one of these:"$'\n'"  nuxos disable ${what//$'\n'/$'\n'  nuxos disable }"
        elif [[ $what ]]; then
            name=${what//./\\.}
            package=$(sed -n "s/^  $name\.enable = .*# instead of the app //p" "$tmp/old")
            [[ ! $package ]] || note=" That took $package away too, which was one of your apps before. To get it back, run: nuxos add pkgs.$package"
            sed -Ei "/^  $name\.enable = true;( *#.*)?\$/d" "$tmp/new"
            ! cmp -s "$tmp/old" "$tmp/new" ||
                fail "The line with $what.enable isn't written as expected. To change it yourself, run: nuxos edit apps.nix"
            sed -Ei "/^  users\.groups\.[^ ]+\.members = \[ \"[^\" ]+\" \]; # with $name\$/d" "$tmp/new"
            # Whatever else may make somebody a member, unless it goes with another setting.
            group=$(sed -nE "/# with $name\$/! { /# with [^ ]+\.[^ ]+\$/d }; s/^[^#]*(users\.groups\.[^ =]+) *=.*/\1/p" "$tmp/new" | paste -sd ' ')
            [[ ! $group ]] || note+=" Your apps.nix still has $group, so those members stay. To change that, run: nuxos edit apps.nix"
        elif in_list "$1"; then
            fail "$1 is one of your apps. To take it out: nuxos remove $1"
        else
            explain "disable \"$1\"" || return
        fi
        ;;
    esac
    ((status == 0))
}

# /etc/nixos as it is. NuxOS stays the same, because only a new or changed input in flake.nix changes the lock.
apply_settings() {
    local before
    # Without a lock, such as in a new clone, every input is a new one. The lock then stays, even if the build fails.
    if ! { if [[ -e $lock ]]; then cp "$lock" "$tmp/old"; else echo '{"nodes":{"root":{}},"root":"root","version":7}' >"$tmp/old"; fi &&
        nix flake lock "$flake" --reference-lock-file "$tmp/old" --output-lock-file "$tmp/new" &&
        { [[ -e $lock ]] || { stage "$flake/flake.nix" "$tmp/new" && mv "$staged" "$lock" && cp "$tmp/new" "$tmp/old"; }; }; }; then
        fail "Settings: not applied, because flake.nix, flake.lock or a new input doesn't work. The error is above. Nothing changed."
        return
    fi
    before=$(realpath /run/current-system "$profile" | uniq)
    build_and_switch Settings applied flake.lock || return 0
    if [[ $before == "$(realpath "$tmp/system")" ]]; then
        results+=("Settings: applied already. Nothing changed.")
    else
        results+=("Settings: applied.")
    fi
}

update_system() {
    local new before changed latest locked name programs age
    # Up to the switch, everything works on a copy of the lock. The empty cache is for being
    # offline: Nix would take a cached version for the latest, with only a warning.
    if ! { cp "$flake/flake.lock" "$tmp/old" &&
        XDG_CACHE_HOME=$tmp/cache nix flake update --flake "$flake" --output-lock-file "$tmp/new"; }; then
        fail "System: not updated, because the new version could not be downloaded. Nothing changed."
        return
    fi
    latest=$(revision "$tmp/new") locked=$(revision "$tmp/old")
    if [[ $latest != "$locked" ]] && was_left <<<"$latest"; then
        results+=("System: not updated, because the newest NuxOS is the version that you went back from. The next one installs as usual.")
        return
    elif [[ $latest && $latest == "$locked" && ! $profile -ef /run/current-system ]]; then
        # After an update that failed at the boot menu, a restart wouldn't start the installed one.
        if ! "$profile/bin/switch-to-configuration" boot; then
            fail "System: the installed version isn't the running one, and the boot menu could not be set to start it. The error is above."
            return
        fi
        results+=("System: not updated. There is no newer NuxOS, and the running version isn't the installed one, which starts after a restart."
            "If you started an older version from the boot menu and want to stay on it, run: nuxos rollback")
        return
    fi
    before=$(realpath /run/current-system "$profile" | uniq)
    if ! build_and_switch System updated flake.lock; then
        # An app may be the reason, which only this version of nixpkgs no longer has.
        if [[ $copy && ! -e $tmp/system ]] && cp "$flake/apps.nix" "$tmp/old" &&
            lookup "$copy" "broken [ $(sed -nE "$list s/^    (pkgs\.)?([A-Za-z0-9_.-]+)( *#.*)?\$/\"\2\"/p" "$tmp/old" | tr '\n' ' ')]" 2>/dev/null; then
            for name in $(jq -r '.[]' "$tmp/answer"); do
                results+=("nixpkgs removed $name or marked it insecure. Run: nuxos remove $name, then update again.")
            done
        fi
        return
    fi
    new=$(realpath "$tmp/system")
    if [[ $before == "$new" ]]; then
        results+=("System: already up to date.")
        # The same rule as in update-notice.sh, which has the reasons.
        programs=$(jq -r '.nodes as $nodes | $nodes[$nodes[.root].inputs.nuxos | strings].inputs.nixpkgs
            | strings | $nodes[.].locked.lastModified // empty' "$lock")
        if [[ $programs && $(timedatectl show -P NTPSynchronized) == yes ]] &&
            age=$((($(date +%s) - programs) / 86400)) && ((age >= 45)); then
            results+=("NuxOS has had no program updates for $age days, so programs such as the browser may lack security fixes.")
        fi
    else
        changed=$(nix store diff-closures "${before%%$'\n'*}" "$new" | grep -c →) || true # grep fails on 0
        results+=("System: updated. Packages changed, listed above: $changed.")
    fi
}

# Only for the next start, because going back while everything runs could break the session.
rollback_system() {
    local link number limit place=0 target='' older=false version
    if [[ $rolled_back -ef $profile && ! $profile -ef /run/current-system ]]; then
        results+=("System: already rolled back. Restart to use the previous version.")
        return
    fi
    # From the newest: the running version, if it was started from the boot menu. Otherwise the
    # first one older than the installed version that wasn't left before.
    # The chosen one writes the boot menu, with as many of the newest as its own limit allows. If it's
    # older than those, it leaves itself out, and the newest starts. Without the file, it isn't NuxOS.
    for link in $(printf '%s\n' "$profile"-[0-9]*-link | sort -rV); do
        limit=$(cat "$link/etc/nuxos/menu-limit" 2>/dev/null) || limit=-1
        place=$((place + 1))
        if [[ $link -ef $profile ]]; then
            older=true
        elif ((limit && place > limit)); then
            continue
        elif [[ $link -ef /run/current-system ]] || { $older && [[ $profile -ef /run/current-system ]] &&
            ! lines "$link" | was_left; }; then
            target=$link number=${link##*system-}
            break
        fi
    done
    if [[ ! $target ]]; then
        fail "System: not rolled back, because there is no earlier version that you haven't left before, or the one to go back to is too old for its boot menu. To choose another one yourself, start it from the boot menu and run this there."
        return
    fi
    # The new list has the installed version, if it's newer than the target, but not the target.
    if ! { stage "$lock" "$target/etc/nuxos/flake.lock" && install -d "${left%/*}" && touch "$left" &&
        { cat "$left" && { ! $older || lines "$profile"; }; } |
        awk 'NR == FNR { seen[$0]++; next } !seen[$0]++' <(lines "$target") - >"$left.new" && chmod a+r "$left.new"; }; then
        fail "System: not rolled back. The error is above. Nothing changed."
        return
    fi
    version=$(revision "$profile/etc/nuxos/flake.lock")
    # The profile goes last: if this is cut off before, running it again does the same.
    trap '' INT HUP
    if ! { "$target/bin/switch-to-configuration" boot && mv "$left.new" "$left" && mv "$staged" "$lock" &&
        ln -sfn "$(realpath "$target")" "$rolled_back" && nix-env -p "$profile" --switch-generation "${number%-link}"; }; then
        fail "System: not rolled back, or only partly. The error is above. Run this again."
        return
    elif [[ $target -ef /run/current-system ]]; then
        results+=("System: the running version stays, also after a restart.")
    else
        results+=("System: rolled back to the version installed on $(date -d "@$(stat -c %Y "$target")" +%F). Restart to use it.")
        if [[ $version && $version == "$(revision "$lock")" ]]; then
            results+=("NuxOS itself stays the same, because the last change was your own. To go further back, restart and run: nuxos rollback")
        fi
    fi
    results+=("Your own settings in /etc/nixos, Flatpak apps and firmware stay as they are.")
}

# With a local bridge, nm-online can report success even while Wi-Fi is down.
network_ready() {
    [[ $(ip -4 route show default) || $(ip -6 route show default) ]] &&
        grep -qs '^nameserver[[:space:]]' /etc/resolv.conf
}

update_flatpaks() {
    command -v flatpak >/dev/null || return 0 # a host may turn Flatpak off
    local ok=true deadline=$((SECONDS + 30))
    # Switching can restart wpa_supplicant. Wait only for a connection we had before.
    while $was_online && ((SECONDS < deadline)) && ! network_ready; do sleep 1; done
    try_flatpaks --system || ok=false
    [[ -z ${SUDO_USER-} ]] || try_flatpaks --user sudo -u "$SUDO_USER" || ok=false
    if $ok; then results+=("Flatpak apps: up to date."); else fail "Flatpak apps: not all updated. The error is above."; fi
}

# try_flatpaks --system|--user [COMMAND...]: COMMAND runs flatpak as someone else. Listing the
# updates fails when a remote can't be reached, where `flatpak update` only warns.
try_flatpaks() {
    "${@:2}" flatpak remote-ls "$1" --updates && "${@:2}" flatpak update "$1" --assumeyes --noninteractive
}

# start run NAME [ARGUMENTS]... | start shell NAME...
start() {
    local name names=("${@:2}") build program
    [[ $1 == shell ]] || names=("$2")
    for name in "${names[@]}"; do
        [[ $name =~ $a_name ]] || { echo "$name can't be a name." >&2; exit 1; }
    done
    name=$(printf '"%s" ' "${names[@]}")
    [[ $1 == run ]] || name="[ $name]"
    [[ -O $flake ]] || flake=path:$flake # Nix refuses a Git repository of root's
    explain "$1 $name" >&2 || exit
    mapfile -t build < <(jq -r '.build[]' "$tmp/answer")
    program=$(jq -r .program "$tmp/answer")
    rm -r "$tmp" # because exec skips the trap
    [[ $1 == run ]] || exec nix shell "${build[@]}"
    nix build --no-link "${build[@]}"
    exec "$program" "${@:3}"
}

case $1 in
run | shell) start "$@" ;;
update | rollback) take_lock --nonblock ;;
apply-edit) apply_edit "${@:2}" ;;
apply)
    take_lock --nonblock
    installed_runs || exit
    apply_settings
    ;;
*)
    installed_runs || exit
    if change_apps "$@"; then
        take_lock --nonblock
        installed_runs || exit # again, because a rollback may have run during the question
        if build_and_switch "$what" "${1%e}ed" apps.nix; then
            if [[ $1 == enable ]]; then results+=("${2%.enable} is on.$note" "${hints[@]}")
            else results+=("$what: ${1%e}ed.$note"); fi
        fi
    else
        fail "Nothing changed."
    fi
    ;;
esac
[[ $1 != rollback ]] || rollback_system
if [[ $1 != update ]]; then
    printf '%s\n' '' "${results[@]}"
    exit "$status"
fi
was_online=false
network_ready && was_online=true
update_system
exec {running}>&- # or a helper that Flatpak leaves behind would keep the lock
update_flatpaks
printf '\n'
printf '%s\n' "${results[@]}"
kernel_notice
# Only a hint, because firmware should never change unnoticed, and `fwupdmgr update` without a
# terminal installs it without asking. Also without a terminal, fwupdmgr leaves out firmware that
# needs a step by hand, so `script` gives it one. fwupd usually isn't running, and if D-Bus starts it
# for fwupdmgr, that fails when it takes more than 25 seconds.
if ((status == 0)) && timeout --foreground 60 systemctl start fwupd &>/dev/null &&
    timeout --foreground 30 script -ec "fwupdmgr get-updates --no-metadata-check --no-unreported-check" \
        /dev/null </dev/null &>/dev/null; then
    echo "Firmware updates are available. To install them: fwupdmgr update"
fi
exit "$status"
