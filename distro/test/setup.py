# A typical user's home setup on a fresh machine, as a step of the desktop and distro
# suites: a mise manifest of agent CLIs and Node (test/fixture/home), then `mise install`. Nothing
# here puts mise on PATH; that is the distro's job.


def home_setup():
    # -L: /etc/nuxos-test/home is a link into the store; without it cp tries to replace ~.
    status, _ = check("setup: home fixture copied", "cp -rLT --no-preserve=mode /etc/nuxos-test/home ~ && "
                      "ls ~/.config/mise/conf.d/agents.toml")
    if status != 0:
        raise Exception("home fixture not copied; nothing after this would mean anything")
    check("setup: mise installs the agent CLIs and Node", "set -o pipefail; time mise install 2>&1 | tail -20", timeout=1800)
    user("mkdir -p ~/.local/share/applications && printf '%s\\n' '[Desktop Entry]' 'Type=Application' "
         "'Name=NuxOS Cases' 'Exec=/etc/nuxos-test/guest/cases.sh launcher' 'Terminal=false' "
         "> ~/.local/share/applications/nuxos-cases.desktop")
