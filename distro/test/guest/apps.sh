#!/usr/bin/env bash
# apps.sh CHECK: one default-app check, as the desktop user. Files and links are opened with
# xdg-open from Niri, the way an app or the launcher opens them.
set -u
media=/etc/nuxos-test/media

# opens TARGET APP_ID TITLE: exactly one new window appears, from APP_ID, with TITLE in its
# title (the document's or the file's, so the target itself arrived). Dux's first-run Welcome
# may come late and doesn't count. Closes what it opened and waits for it to exit, because
# Firefox refuses to start while its last process is still shutting down.
opens() {
    local before new ok=1 deadline=$((SECONDS + 60))
    before=$(niri msg -j windows | jq -c 'map(.id)')
    niri msg action spawn -- xdg-open "$1"
    while ((ok && SECONDS < deadline)); do
        sleep 1
        new=$(niri msg -j windows | jq -c --argjson before "$before" 'map(select((.id | IN($before[]) | not) and .title != "Welcome") | {id, app_id, title, pid})')
        jq -e --arg app "$2" --arg title "$3" \
            'length == 1 and .[0].app_id == $app and (.[0].title | contains($title))' <<<"$new" >/dev/null && ok=0
    done
    echo "opened: $new"
    sleep 2 # let it draw, for the screenshot
    grim "/tmp/apps-$check.png"
    jq '.[].id' <<<"$new" | xargs -rn1 niri msg action close-window --id
    jq '.[].pid' <<<"$new" | xargs -rI{} timeout 30 tail --pid={} -f /dev/null
    return $ok
}

# terminal_fonts PREFIX TEXT: Alacritty, set to nothing, draws TEXT (a printf format) with the
# font whose files start with PREFIX. Prints the font files it loaded; a glyph that font lacks
# would load another one.
terminal_fonts() {
    local w id fonts
    niri msg action spawn -- alacritty --class nuxos-font -o font.size=60 -e sh -c "printf '\\033[?25l$2'; sleep 60"
    w=$(/etc/nuxos-test/guest/wait-window nuxos-font 30) || return 1
    sleep 2
    grim "/tmp/apps-$check.png"
    fonts=$(grep -oE '[^/]+\.(ttf|otf|ttc)$' "/proc/$(jq .pid <<<"$w")/maps" | sort -u)
    id=$(jq .id <<<"$w") && niri msg action close-window --id "$id"
    echo "loaded: $fonts"
    [[ -n $fonts ]] && ! grep -qv "^$1-" <<<"$fonts"
}

check=$1
case $check in
link) opens https://example.com/ firefox "Example Domain" ;;
pdf) opens $media/sample.pdf firefox "Test Page" ;;
image) opens $media/sample.png org.gnome.Loupe sample.png ;;
text) opens $media/sample.txt org.gnome.TextEditor sample.txt ;;
video) opens $media/sample.mp4 io.github.celluloid_player.Celluloid sample.mp4 ;;
own-default)
    # What a file manager's "always open with" writes.
    xdg-mime default firefox.desktop image/png
    opens $media/sample.png firefox sample.png
    ;;
icons)
    # The launcher's own lookup (Quickshell.iconPath in Dux's Paths.qml), in the environment
    # the shell gets. Entries without an Icon line show a letter by design.
    out=$(timeout 30 systemd-run --user --wait --pipe -q qs -p /etc/nuxos-test/guest/icons.qml 2>&1 | grep -o 'ICON .*')
    echo "$out"
    grep -q '^ICON ok' <<<"$out" && ! grep -q '^ICON missing' <<<"$out"
    ;;
neovim) # uses the desktop's clipboard, through wl-clipboard, which it leaves running behind it
    nvim --headless -c 'let @+ = "from nvim"' -c 'quitall!' || exit 1
    for _ in {1..20}; do [[ $(wl-paste) == "from nvim" ]] && exit; sleep 0.5; done
    exit 1
    ;;
web-fonts) timeout 60 python3 /etc/nuxos-test/guest/web-fonts.py /etc/nuxos-test/guest/fonts.html /tmp/apps-web-fonts.png ;;
terminal-font) terminal_fonts JetBrainsMonoNerdFont 'Mi \357\202\233' ;; # U+F09B, a Nerd Font icon
own-font)
    mkdir -p ~/.config/fontconfig
    printf '%s\n' '<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">' \
        '<fontconfig><alias><family>monospace</family><prefer><family>Liberation Mono</family></prefer></alias></fontconfig>' \
        >~/.config/fontconfig/fonts.conf
    terminal_fonts LiberationMono Mi # it has no icons
    s=$?
    rm ~/.config/fontconfig/fonts.conf
    exit $s
    ;;
home-folders)
    for d in DOWNLOAD DOCUMENTS PICTURES; do
        p=$(xdg-user-dir $d)
        echo "$d $p"
        [[ -d $p && $p != "$HOME" ]] || exit 1
    done
    ;;
*) echo "unknown check: $check" >&2; exit 2 ;;
esac
