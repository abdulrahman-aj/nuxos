# Cases suite (test/cases.nix): the third-party tools developers use, in a session with the
# README's tools and two agents installed. The cases run from the Dux launcher and probes run in
# two other contexts, then a reboot shows what the installers left on PATH.


def parse_cases(tsv):
    """cases.sh TSV rows (name, exit status, seconds, last line) as {name: (status, seconds, last)}."""
    rows = {}
    for line in tsv.splitlines():
        parts = line.split("\t")
        if len(parts) == 4 and parts[1].isdigit():
            rows[parts[0]] = (int(parts[1]), parts[2], parts[3])
    return rows


home_setup()
agents_setup()
# The launcher entry that runs the cases. It must exist before login, so the launcher indexes it.
user("mkdir -p ~/.local/share/applications && printf '%s\\n' '[Desktop Entry]' 'Type=Application' "
     "'Name=NuxOS Cases' 'Exec=/etc/nuxos-test/guest/cases.sh launcher' 'Terminal=false' "
     "> ~/.local/share/applications/nuxos-cases.desktop")
graphical_login("boot1")

# Experiments from the Dux launcher, where people start their apps. The other
# contexts have an environment of their own, neither larger nor smaller: the launcher adds
# ~/.local/bin to PATH itself, which would hide its absence elsewhere.
# cases.sh's cases, all expected in the table.
CASES = ["agent-claude", "agent-codex", "uv-numpy-scipy", "uv-torch-cpu",
         "venv-pip-numpy", "uv-venv-pip-numpy", "appimage-nvim", "vendor-tarball-node", "curl-bun-install",
         "bun-run", "curl-rustup-install", "rustc-run", "cargo-build-hello", "make-hello", "script-bin-bash",
         "script-usr-bin-git", "flatpak-install", "flatpak-launch"]
started = launch("NuxOS Cases", "/tmp/nuxos/launcher.tsv")
# Meanwhile, the other contexts. They don't repeat the downloads: the probe runs something that
# needs PATH, nix-ld's and uv's variables, one GUI app covers the terminal's display variables,
# and boot 2's bare names cover what the installers left. The rest of the case table runs only
# above.
for ctx, shell in (("terminal", "alacritty -e bash -i -c"), ("bash-c", "bash -c")):
    user(f"niri msg action spawn -- {shell} '{G}/probe.sh {ctx}'")
    judge_probe(f"context {ctx}", probe_file(ctx))

try:
    if not started:
        raise Exception("the launcher didn't start them")
    machine.wait_until_succeeds("test -e /tmp/nuxos/launcher.done", timeout=5400)  # room for a slow Flathub
    record("context launcher: cases finished", "pass")
except Exception as e:
    record("context launcher: cases finished", "fail", e)
shot("context-launcher")
machine.copy_from_machine("/tmp/nuxos/launcher.tsv", "cases")
machine.copy_from_machine("/tmp/nuxos/launcher", "cases")
status, tsv = machine.execute("cat /tmp/nuxos/launcher.tsv")
rows = parse_cases(tsv)
record("context launcher: case table complete", "pass" if status == 0 and set(CASES) <= set(rows) else "fail",
       f"read exit={status}; missing {sorted(set(CASES) - set(rows))}")
for name, (status, seconds, last) in rows.items():
    if name == "venv-pip-numpy":
        # Known limitation, not a check: nixpkgs' Python ignores nix-ld, so pip's NumPy
        # wheels in its venv can't load libstdc++. uv-venv-pip-numpy is the working path.
        record(f"context launcher: {name}", "info", f"exit={status} {seconds} s {last}")
    else:
        record(f"context launcher: {name}", "pass" if status == 0 else "fail", f"exit={status} {seconds} s {last}")

user("niri msg action spawn -- alacritty -e bash -i -c 'flatpak run com.github.tchx84.Flatseal'")
check("context terminal: a GUI app opens its window", f"{G}/wait-window Flatseal 60")
user("niri msg action close-window --id $(niri msg -j windows | jq '.[]|select(.app_id|test(\"Flatseal\")).id')")

machine.shutdown()
machine.start()
machine.wait_for_unit("multi-user.target")
graphical_login("boot2")
# Installers ran in boot 1; in this new session, do the bare names resolve?
user("rm -f /tmp/nuxos/bare-*.txt; niri msg action spawn -- bash -c '/etc/nuxos-test/guest/bare-names.sh bash-c'; "
     "niri msg action spawn -- alacritty -e bash -i -c '/etc/nuxos-test/guest/bare-names.sh terminal'")
check("boot2: bun, rustc, cargo by bare name in a new session",
      "cd /tmp/nuxos; for _ in $(seq 60); do [ \"$(cat bare-*.txt | wc -l)\" = 6 ] && break; sleep 0.5; done 2>/dev/null; cat bare-bash-c.txt bare-terminal.txt",
      ok=lambda s, o: s == 0 and len(o.splitlines()) == 6 and "missing" not in o)
finish()
