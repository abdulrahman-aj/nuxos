# Run: python3 test/test_predicates.py. Checks the distro suite's rules on canned outputs,
# including the failures the first rules let through (loader errors, one agent failing).
from predicates import (agents_ok, case_table_ok, fills_output, launcher_opened, lock_answer, npm_global_ok, parse_cases,
                        portal_ok, qt_themed, theme_ok, uv_ok, verdict, volume_step)

GOOD = """claude: exit=0 /home/tester/.local/bin/claude 2.1.353 (Claude Code)
codex: exit=0 /home/tester/.local/bin/codex codex-cli 0.179.0
PATH=/home/tester/.local/bin:/run/current-system/sw/bin
"""

agent_cases = {
    "both exit 0": (GOOD, True),
    "codex returns 1": (GOOD.replace("codex: exit=0", "codex: exit=1"), False),
    "loader error": (GOOD.replace("claude: exit=0 /home/tester/.local/bin/claude 2.1.353 (Claude Code)",
                                  "claude: exit=127 /home/tester/.local/bin/claude claude: error while "
                                  "loading shared libraries: libstdc++.so.6"), False),
    "permission denied": (GOOD.replace("codex: exit=0", "codex: exit=126"), False),
    "agent not found": (GOOD.replace("codex: exit=0 /home/tester/.local/bin/codex codex-cli 0.179.0", "codex: not found"), False),
    "PATH line only": ("PATH=/run/current-system/sw/bin\n", False),
}

UV_GOOD = "UV_PYTHON_PREFERENCE=only-managed\nuv-numpy: /tmp/tmp.x/pythons/cpython-3.15/bin/python3 2.5.5\nuv-numpy: exit=0\n"
uv_cases = {
    "numpy imported": (UV_GOOD, True),
    "import failed": ("uv-numpy: exit=1\nImportError: libstdc++.so.6: cannot open shared object file\n", False),
    "exit 0 but no import line": ("uv-numpy: exit=0\n", False),
    "probe never ran": ("", False),
}
npm_cases = {
    "installed and ran": (" ____\n< ok >\nnpm-global: exit=0\n", True),
    "store path not writable": ("npm error code EACCES\nnpm-global: exit=243\n", False),
    "not on PATH": ("added 41 packages\ncowsay: command not found\nnpm-global: exit=127\n", False),
    "probe never ran": ("", False),
}
lock_cases = {
    "locked": ((0, "true\n"), True),
    "unlocked": ((0, "false\n"), False),
    "shell not running": ((1, "IPC unavailable\n"), None),
    "query failed after answering": ((1, "false\n"), None),
    "no answer": ((0, ""), None),
}
volume_cases = {
    "3% up": (("Volume: 0.40", "Volume: 0.43"), 0.03),
    "unchanged": (("Volume: 0.40", "Volume: 0.40"), 0.0),
    "no sink": (("", "Volume: 0.40"), None),
}

# Layers from distro3 (before, after Mod+Space) and nobinds3 (after); a toast may come and go.
BAR = '{"namespace":"dms:bar","keyboard_interactivity":"None"},{"namespace":"quickshell","keyboard_interactivity":"None"}'
TOAST = '{"namespace":"dms:toast","keyboard_interactivity":"None"}'
SPOT = '{"namespace":"dms:spotlight","keyboard_interactivity":"Exclusive"}'
launcher_cases = {
    "spotlight appears": ((f"[{BAR},{TOAST}]", f"[{SPOT},{BAR}]"), True),
    "only a toast expires": ((f"[{BAR},{TOAST}]", f"[{BAR}]"), False),
    "nothing changes": ((f"[{BAR}]", f"[{BAR}]"), False),
    "already open": ((f"[{SPOT},{BAR}]", f"[{SPOT},{BAR}]"), False),
    "niri unreachable": ((f"[{BAR}]", ""), False),
}

qt_cases = {
    "both themed": ("manager: gtk3\nspawned: gtk3\n", True),
    "services unthemed": ("manager: \nspawned: gtk3\n", False),
    "spawns unthemed": ("manager: gtk3\nspawned: unset\n", False),
    "spawn never ran": ("manager: gtk3\nspawned: \n", False),
    "another theme": ("manager: qt6ct\nspawned: qt6ct\n", False),
}

USER_JOB = "1000 start done\n"
portal_cases = {
    "user portal started": ((0, USER_JOB, "active"), True),
    "greeter start failed": ((0, "999 start dependency\n999 start dependency\n" + USER_JOB, "active"), False),
    "user portal inactive": ((0, USER_JOB, "inactive"), False),
    "journal query failed": ((1, USER_JOB, "active"), False),
    "no jobs found": ((0, "", "active"), False),
}

CONTROLS = {"boot1: a": "not found", "control: b": "exit=1"}
PASSED = {"status": "pass", "detail": "", "unproven": ""}
A, B, UNPROVEN = ({"check": "boot1: a", **PASSED}, {"check": "ssh: b", **PASSED}, {"check": "boot1: c", **PASSED, "unproven": "why"})
A_FAILS = {**A, "status": "fail", "detail": "a: not found"}
B_FAILS = {"check": "control: b", "status": "fail", "detail": "exit=1", "unproven": ""}
verdict_cases = {
    "no controls, all pass": (([A, B], None, False), True),
    "no controls, one fails": (([A_FAILS], None, False), False),
    "normal run": (([A, B, B_FAILS, UNPROVEN], CONTROLS, False), True),
    "normal run, a check fails": (([A_FAILS, B_FAILS], CONTROLS, False), False),
    "normal run, its control passes": (([A, B, {**B_FAILS, "status": "pass"}], CONTROLS, False), False),
    "negative run": (([A_FAILS, UNPROVEN], CONTROLS, True), True),
    "negative run, the broken check passes": (([A], CONTROLS, True), False),
    "negative run, the broken check never runs": (([UNPROVEN], CONTROLS, True), False),
    "negative run, another check fails too": (([A_FAILS, {**UNPROVEN, "status": "fail"}], CONTROLS, True), False),
    "negative run, it fails in another way": (([{**A_FAILS, "detail": "timed out"}], CONTROLS, True), False),
    "neither a control nor a reason": (([A, B_FAILS, {**UNPROVEN, "unproven": ""}], CONTROLS, False), False),
    "both a control and a reason": (([{**A, "unproven": "why"}, B_FAILS], CONTROLS, False), False),
}

LUM_LIGHT = {"org.gnome.TextEditor": 255.0, "dev.duxlabs.files": 237.9}  # run10
LUM_DARK = {"org.gnome.TextEditor": 29.0, "dev.duxlabs.files": 34.4}  # run10
theme_cases = {
    "light, run10": (("light", "(<uint32 0>,)", LUM_LIGHT), True),
    "dark, run10": (("dark", "(<uint32 1>,)", LUM_DARK), True),
    "dark setting, light Files window": (("dark", "(<uint32 1>,)", {**LUM_DARK, "dev.duxlabs.files": 237.9}), False),
    "dark pixels, portal still light": (("dark", "(<uint32 0>,)", LUM_DARK), False),
    "portal unreachable": (("light", "Error: GDBus.Error", LUM_LIGHT), False),
    "screenshot failed": (("light", "(<uint32 0>,)", {**LUM_LIGHT, "dev.duxlabs.files": -1}), False),
}

TSV = "agent-claude\t0\t1\t2.1.353 (Claude Code)\nvenv-pip-numpy\t1\t3\tImportError: libstdc++.so.6\nbad line\n"
EXPECTED = ["agent-claude", "venv-pip-numpy"]
table_cases = {
    "complete": ((0, parse_cases(TSV), EXPECTED), True),
    "row missing": ((0, parse_cases(TSV), EXPECTED + ["flatpak-launch"]), False),
    "empty table": ((0, {}, EXPECTED), False),
    "read failed": ((1, parse_cases(TSV), EXPECTED), False),
}
cases_cases = {
    "two rows": (TSV, {"agent-claude": (0, "1", "2.1.353 (Claude Code)"), "venv-pip-numpy": (1, "3", "ImportError: libstdc++.so.6")}),
    "empty": ("", {}),
}
width_cases = {
    "full, 12-pixel gaps": ("1896.0\n1920\n", True),
    "full, Niri's or Dux's own gaps": ("1912.0\n1920\n", False),
    "Niri's default half": ("942.0\n1920\n", False),
    "no window": ("null\n1920\n", False),
    "Niri doesn't answer": ("", False),
}

bad = [f"agents {name}" for name, (out, want) in agent_cases.items() if agents_ok(out) != want]
bad += [f"uv {name}" for name, (out, want) in uv_cases.items() if uv_ok(out) != want]
bad += [f"npm {name}" for name, (out, want) in npm_cases.items() if npm_global_ok(out) != want]
bad += [f"lock {name}" for name, (args, want) in lock_cases.items() if lock_answer(*args) is not want]
bad += [f"volume {name}" for name, (args, want) in volume_cases.items() if volume_step(*args) != want]
bad += [f"launcher {name}" for name, (args, want) in launcher_cases.items() if launcher_opened(*args) != want]
bad += [f"qt {name}" for name, (out, want) in qt_cases.items() if qt_themed(out) != want]
bad += [f"portal {name}" for name, (args, want) in portal_cases.items() if portal_ok(*args) != want]
bad += [f"verdict {name}" for name, (args, want) in verdict_cases.items() if (verdict(*args) is None) != want]
bad += [f"theme {name}" for name, (args, want) in theme_cases.items() if theme_ok(*args) != want]
bad += [f"cases {name}" for name, (tsv, want) in cases_cases.items() if parse_cases(tsv) != want]
bad += [f"width {name}" for name, (out, want) in width_cases.items() if fills_output(out, gap=12) != want]
bad += [f"table {name}" for name, (args, want) in table_cases.items() if case_table_ok(*args) != want]
for kind, cases in (("agents", agent_cases), ("uv", uv_cases), ("npm", npm_cases), ("lock", lock_cases),
                    ("volume", volume_cases),
                    ("launcher", launcher_cases), ("qt", qt_cases), ("portal", portal_cases),
                    ("verdict", verdict_cases), ("theme", theme_cases), ("cases", cases_cases),
                    ("width", width_cases), ("table", table_cases)):
    for name in cases:
        print(f"{kind} {name}: {'ok' if f'{kind} {name}' not in bad else 'WRONG'}")
raise SystemExit(1 if bad else 0)
