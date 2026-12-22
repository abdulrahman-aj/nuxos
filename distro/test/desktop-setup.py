# The desktop suite's own home setup. A user Niri override, which niri_precedence checks wins:
user("mkdir -p ~/.config/niri && cp /etc/nuxos-test/niri-overrides.kdl ~/.config/niri/overrides.kdl")
# The launcher entry that runs the friction cases (desktop-rest.py).
user("mkdir -p ~/.local/share/applications && printf '%s\\n' '[Desktop Entry]' 'Type=Application' "
     "'Name=NuxOS Cases' 'Exec=/etc/nuxos-test/guest/cases.sh launcher' 'Terminal=false' "
     "> ~/.local/share/applications/nuxos-cases.desktop")
