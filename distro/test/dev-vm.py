# The VM's side of bench/dev-vm.sh, run by the test driver: log in once, then answer requests on
# a socket. The checks are the suites' own code, read again for each request.
import ast
import contextlib
import json
import os
import socket
import time
import traceback
from pathlib import Path

TEST = Path(os.environ["DEV_VM_TEST"])
USER = "tester"  # test/host.nix
# What `run` can check. For each: text in the suite's statement that makes the check, and where
# its setup starts, if it has one: the nearest line above with this text, or a blank one for "".
CHECKS = {
    "seed": ('seed_check("boot1"', None),
    "skel": ("boot1: skel copied", None),
    "keyring": ('keyring("boot1")', None),
    "keyring-clients": ("400 new clients", None),
    "units": ("session: dms, dsearch", None),
    "services": ("bluetooth, upower and rtkit-daemon running", ""),
    "failed-units": ('no_failed_units("boot1")', None),
    "portal-starts": ('journal_portal("boot1")', None),
    "portal": ("portal: Ctrl+O in GTK", "# A real client"),
    "theme": ("portal setting and window luminance", "# Light/dark"),
    "dux-settings": ('dux_settings("boot1")', "# Change three Dux settings"),
    "qt": ("boot1: Qt apps get the gtk3 theme", None),
    "fonts": ("fonts: fc-match table", None),
    "flathub": ("boot1: Flathub is there", None),
    "power-profile": ("boot1: Dux switches the power profile", None),
    "key-terminal": ("keys: Mod+T", ""),
    "key-launcher": ("keys: Mod+Space", ""),
    "key-volume": ("keys: the volume key", ""),
    "apps": ("guest/apps.sh {case}", None),  # or one of its cases, as in apps:neovim
}


def load():
    """The suites' functions and constants, and their other top-level statements in order."""
    names, statements = {**globals(), "results": []}, []
    for file in ("predicates", "common", "setup", "distro", "desktop", "desktop-rest", "apps"):
        source = (TEST / f"{file}.py").read_text()
        for node in ast.parse(source).body:
            constant = isinstance(node, ast.Assign) and ast.unparse(node.targets[0]).isupper()
            if constant or isinstance(node, (ast.Import, ast.ImportFrom, ast.FunctionDef)):
                exec(compile(ast.Module([node], []), file, "exec"), names)
            else:
                statements.append((source, node))
    return names, statements


def statements_for(name, statements):
    name, _, case = name.partition(":")
    text, start = CHECKS[name]
    source, node = next((s, n) for s, n in statements if text in ast.get_source_segment(s, n))
    if case:  # one entry of the table that the suite's loop goes through
        loop = ast.parse(ast.unparse(node)).body[0]
        table = loop.iter.func.value
        entry = [k.value for k in table.keys].index(case)
        table.keys, table.values = [table.keys[entry]], [table.values[entry]]
        return [loop]
    if start is None:
        return [node]
    above = source.splitlines()[:node.lineno - 1]
    first = max(i for i, line in enumerate(above) if (start in line if start else not line.strip()))
    return [n for s, n in statements if s is source and first < n.lineno <= node.lineno]


def clean_session(names):
    """A first login again. The journal goes too, because two checks search it for failures."""
    status, out = machine.execute(f"""exec 2>&1; set -ex
        systemctl stop greetd; pkill -KILL -u {USER} || true
        timeout 60 sh -c 'while pgrep -u {USER} >/dev/null; do sleep 0.2; done'
        systemctl stop user@$(id -u {USER}) user-runtime-dir@$(id -u {USER})
        find /home/{USER} -mindepth 1 -delete
        find /tmp /var/tmp -xdev -mindepth 1 -user {USER} ! -path /tmp/shared ! -path /tmp/xchg -delete  # the driver's mounts
        systemctl reset-failed; journalctl -q --rotate --vacuum-time=1s; systemctl start greetd""")
    if status:
        raise Exception(out)
    names["graphical_login"]("boot1")


def answer(system, clean, *checks):
    """Switch to SYSTEM and run CHECKS. Returns whether everything worked."""
    names, statements = load()
    plan = [(name, statements_for(name, statements)) for name in checks]
    start, ok = time.monotonic(), True
    done = lambda what: print(f"-- {what} done after {time.monotonic() - start:.1f} s")
    if machine.succeed("readlink /run/current-system").strip() != system:
        status, out = machine.execute(f"{system}/bin/switch-to-configuration test 2>&1", timeout=600)
        ok = status == 0
        print(out + ("" if ok else f"SWITCH FAILED, exit {status}"))
        done("switch")
    if machine.execute(f"for f in kernel initrd kernel-params; do cmp /run/booted-system/$f {system}/$f || exit; done")[0]:
        print("WARNING: the kernel, initrd or kernel parameters changed; this VM still runs the old ones")
    if clean:
        clean_session(names)
        done("clean session")
    for name, nodes in plan:
        # A window left by the last check could pass for the one this check waits for, and the
        # launcher keeps the keyboard.
        names["user"]("dms ipc call spotlight close; for _ in $(seq 20); do w=$(niri msg -j windows | jq '.[].id'); [ -z \"$w\" ] && break; "
                      "echo \"$w\" | xargs -n1 niri msg action close-window --id; sleep 0.5; done")
        before = len(names["results"])
        exec(compile(ast.Module(nodes, []), name, "exec"), names)
        ok = ok and len(names["results"]) > before
        done(name)
    return ok and all(r["status"] != "fail" for r in names["results"])


start_all()
machine.wait_for_unit("multi-user.target")
load()[0]["graphical_login"]("boot1")
server = socket.socket(socket.AF_UNIX)
server.bind(os.environ["DEV_VM_SOCKET"])
server.listen()
while True:
    conn, _ = server.accept()
    # OSError: whoever asked has gone.
    with contextlib.suppress(OSError), conn, conn.makefile("rw") as io, contextlib.redirect_stdout(io):
        io.reconfigure(line_buffering=True)
        try:
            print("PASS" if answer(*json.loads(io.readline())) else "FAIL")
        except Exception:
            traceback.print_exc(file=io)
            print("FAIL")
