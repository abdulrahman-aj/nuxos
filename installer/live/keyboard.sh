# Write the layouts in GNOME's setting, which look like [('xkb', 'us'), ('xkb', 'de+nodeadkeys')],
# where Niri reads them. Niri loads the file again by itself when it changes.
schema=org.gnome.desktop.input-sources
apply() {
    local list options
    list=$(gsettings get $schema sources | grep -o "'[^']*')" | tr -d "')") || true
    [ -n "$list" ] || return 0 # nothing chosen yet
    options=$(gsettings get $schema xkb-options | grep -o "'[^']*'" | tr -d "'" | paste -sd,) || true
    printf 'input { keyboard { xkb { layout "%s"; variant "%s"; options "%s"; }; }; }\n' \
        "$(cut -d+ -f1 <<<"$list" | paste -sd,)" "$(sed 's/^[^+]*+\?//' <<<"$list" | paste -sd,)" "$options" \
        >~/.config/niri/live-keyboard.kdl
}
apply
gsettings monitor $schema | while read -r _; do apply; done
