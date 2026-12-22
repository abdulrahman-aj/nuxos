# The suites may wait only through common.py's until() and settle(). A bare sleep before a key
# press or a check guesses how long the desktop takes, and on a busy host the guess is wrong:
# the keys then go to another window. Run with `python3 test_waits.py`.
import ast
import re
import sys
from pathlib import Path

SHELL_SLEEP = re.compile(r"(?<![\w/])sleep [\d.]+(?![\d.]|\s*;\s*done)")  # unless it paces a loop
HELP = """  To wait for a state: until(test, timeout), or in shell a loop that ends in `sleep 0.5; done`.
  If nothing shows that it's done: settle(seconds, why). Both are in distro/test/common.py."""


def bad_waits(source):
    """Line numbers of the fixed waits in a suite's SOURCE."""
    allowed = set()
    lines = set()
    for node in ast.walk(ast.parse(source)):  # outer nodes come before the ones inside them
        if isinstance(node, ast.FunctionDef) and node.name in ("until", "settle"):
            allowed.update(map(id, ast.walk(node)))
        if id(node) in allowed:
            continue
        if isinstance(node, ast.Call) and "sleep" in (getattr(node.func, "attr", ""), getattr(node.func, "id", "")):
            lines.add(node.lineno)
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and SHELL_SLEEP.search(node.value):
            lines.add(node.lineno)
    return sorted(lines)


for source, want in {
    "time.sleep(3)\nmachine.send_chars('x')": [1],  # d7ed61d: typed before the launcher was open
    "user('systemctl --user restart dms.service; sleep 15; dms ipc call settings get k')": [1],  # d43ea6f
    "user(f'sleep 2; grim {x}')": [1],
    "from time import sleep\nsleep(1)": [2],
    "machine.sleep(5)": [1],
    "def until(t):\n    time.sleep(1)": [],
    "settle(3, 'why')\nuntil(lambda: True, 5)": [],
    "user('until test -e x; do sleep 0.5; done')": [],
    "build('/bin/sleep 7')": [],
}.items():
    assert bad_waits(source) == want, (source, bad_waits(source))

found = [f"{path.name}:{line}" for path in sorted(Path(__file__).parent.glob("*.py")) if not path.name.startswith("test_")
         for line in bad_waits(path.read_text())]
if found:
    sys.exit("Fixed waits in distro/test: " + ", ".join(found) + "\n" + HELP)
