# QEMU's clipboard agent knows only X11's clipboard, and most apps here use Wayland's. Run the
# agent, and copy text between the two whenever one changes.
x() { timeout 2 xclip -selection clipboard -t UTF8_STRING "$@" 2>/dev/null; }
if [[ ${1-} == to-x ]]; then # wl-paste passes what was copied
    text=$(cat)
    [[ $text == "$(x -o)" ]] || printf %s "$text" | x -i
    exit
fi
spice-vdagent -x &
wl-paste --type text --watch "$0" to-x &
while clipnotify; do
    text=$(x -o) || continue
    [[ $text == "$(wl-paste --no-newline --type text 2>/dev/null)" ]] || wl-copy -- "$text"
done
