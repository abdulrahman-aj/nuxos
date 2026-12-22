# Every check in the desktop and distro suites needs a control, which shows that it can fail, or
# unproven= with the reason why it has none. The suites check this too, but only at their end.
# Run with `python3 test_controls.py`.
import ast
import sys
from fnmatch import fnmatch
from pathlib import Path

from predicates import what

SUITES = ("common", "desktop", "desktop-rest", "apps", "distro")


def without_control(source, controls):
    """The checks in a suite's SOURCE with neither. CONTROLS are what() the proven ones check."""
    tree = ast.parse(source)
    tables = [value.value for d in ast.walk(tree) if isinstance(d, ast.Dict) for value in d.values if isinstance(value, ast.Constant)]
    names = []
    for call in ast.walk(tree):
        if (isinstance(call, ast.Call) and getattr(call.func, "id", "") in ("check", "record")
                and "unproven" not in [k.arg for k in call.keywords] and not isinstance(call.args[0], ast.Name)):
            parts = getattr(call.args[0], "values", [call.args[0]])  # an f-string's, or the string itself
            name = what("".join(getattr(part, "value", "*") if isinstance(part, ast.Constant) else "*" for part in parts))
            names += tables if name == "*" else [name]  # f"apps: {name}", from the table it loops over
    return [name for name in names if not any(fnmatch(control, name) for control in controls)]


for source, want in {
    "check('boot1: a', 'true')": [],
    "check('boot1: b', 'true')": ["b"],
    "check('boot1: b', 'true', unproven='why')": [],
    "record(f'{tag}: a', 'pass')": [],
    "record(f'{tag}: b ({mode})', 'pass')": ["b (*)"],
    "for case, name in {'x': 'a', 'y': 'c'}.items():\n    check(f'apps: {name}', case)": ["c"],
}.items():
    assert without_control(source, {"a"}) == want, (source, without_control(source, {"a"}))

sources = {name: (Path(__file__).parent / f"{name}.py").read_text() for name in SUITES}
controls = {what(ast.literal_eval(key)) for source in sources.values() for node in ast.parse(source).body
            if isinstance(node, ast.Assign) and ast.unparse(node.targets[0]) == "CONTROLS" for key in node.value.keys}
if found := [f"{name}.py: {check}" for name, source in sources.items() for check in without_control(source, controls)]:
    sys.exit("Break what these check in the negative suite and add them to CONTROLS, or say unproven=\"why not\":\n  " + "\n  ".join(found))
