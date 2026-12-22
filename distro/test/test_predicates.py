# Run: python3 test/test_predicates.py. Checks the distro suite's rules on canned outputs,
# including the failures the first rules let through (loader errors, one agent failing).
from predicates import (agents_ok, case_table_ok, launcher_opened, lock_answer, mise_prebuilt, npm_global_ok, parse_cases,
                        portal_ok, qt_themed, theme_ok, uv_import_failed, uv_ok, verdict, volume_step)

GOOD = """claude: exit=0 /home/tester/.local/share/mise/shims/claude 2.1.353 (Claude Code)
codex: exit=0 /home/tester/.local/share/mise/shims/codex codex-cli 0.179.0
opencode: exit=0 /home/tester/.local/share/mise/shims/opencode opencode v2.6.5
agy: exit=0 /home/tester/.local/share/mise/shims/agy 1.6.1
PATH=/home/tester/.local/share/mise/shims:/run/current-system/sw/bin
"""

agent_cases = {
    "all four exit 0": (GOOD, True),
    "codex returns 1": (GOOD.replace("codex: exit=0", "codex: exit=1"), False),
    "loader error": (GOOD.replace("claude: exit=0 /home/tester/.local/share/mise/shims/claude 2.1.353 (Claude Code)",
                                  "claude: exit=127 /home/tester/.local/share/mise/shims/claude claude: error while "
                                  "loading shared libraries: libstdc++.so.6"), False),
    "permission denied": (GOOD.replace("opencode: exit=0", "opencode: exit=126"), False),
    "agent not found": (GOOD.replace("agy: exit=0 /home/tester/.local/share/mise/shims/agy 1.6.1", "agy: not found"), False),
    "PATH line only": ("PATH=/run/current-system/sw/bin\n", False),
}

UV_GOOD = "UV_PYTHON_PREFERENCE=only-managed\nuv-numpy: /tmp/tmp.x/pythons/cpython-3.15/bin/python3 2.5.5\nuv-numpy: exit=0\n"
uv_cases = {
    "numpy imported": (UV_GOOD, True),
    "import failed": ("uv-numpy: exit=1\nImportError: libstdc++.so.6: cannot open shared object file\n", False),
    "exit 0 but no import line": ("uv-numpy: exit=0\n", False),
    "probe never ran": ("", False),
}
mise_cases = {
    "prebuilt": ("mise-all-compile: false\n", True),
    "NixOS default": ("mise-all-compile: true\n", False),
    "mise missing": ("probe.sh: line 21: mise: command not found\nmise-all-compile: \n", False),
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

UV_FAILED = ("UV_PYTHON_PREFERENCE=unset\n\nOriginal error was: libstdc++.so.6: cannot open shared object file: "
             "No such file or directory\n\nuv-numpy: exit=1\n")  # distro6
control_cases = {
    "import failed": (UV_FAILED, True),
    "download failed": ("error: Failed to download `numpy==2.5.5`\nuv-numpy: exit=2\n", False),
    "uv missing": ("probe.sh: line 18: uv: command not found\nuv-numpy: exit=127\n", False),
    "other import error": ("ModuleNotFoundError: No module named 'numpy'\nuv-numpy: exit=1\n", False),
    "import worked": (UV_GOOD, False),
    "probe never ran": ("probe control never finished: timeout", False),
    "empty": ("", False),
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

NEG = {"keys: Mod+T opens a terminal window"}
verdict_cases = {
    "clean run": ((set(), set()), True),
    "a recorded failure": (({"boot1: greeter login"}, set()), False),
    "negative failed as expected": ((NEG, NEG), True),
    "negative missed its failure": ((set(), NEG), False),
    "negative plus an extra failure": ((NEG | {"x"}, NEG), False),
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
    "two rows": (TSV, {"agent-claude": (0, "2.1.353 (Claude Code)"), "venv-pip-numpy": (1, "ImportError: libstdc++.so.6")}),
    "empty": ("", {}),
}

bad = [f"agents {name}" for name, (out, want) in agent_cases.items() if agents_ok(out) != want]
bad += [f"uv {name}" for name, (out, want) in uv_cases.items() if uv_ok(out) != want]
bad += [f"mise {name}" for name, (out, want) in mise_cases.items() if mise_prebuilt(out) != want]
bad += [f"npm {name}" for name, (out, want) in npm_cases.items() if npm_global_ok(out) != want]
bad += [f"lock {name}" for name, (args, want) in lock_cases.items() if lock_answer(*args) is not want]
bad += [f"volume {name}" for name, (args, want) in volume_cases.items() if volume_step(*args) != want]
bad += [f"control {name}" for name, (out, want) in control_cases.items() if uv_import_failed(out) != want]
bad += [f"launcher {name}" for name, (args, want) in launcher_cases.items() if launcher_opened(*args) != want]
bad += [f"qt {name}" for name, (out, want) in qt_cases.items() if qt_themed(out) != want]
bad += [f"portal {name}" for name, (args, want) in portal_cases.items() if portal_ok(*args) != want]
bad += [f"verdict {name}" for name, (args, want) in verdict_cases.items() if (verdict(*args) is None) != want]
bad += [f"theme {name}" for name, (args, want) in theme_cases.items() if theme_ok(*args) != want]
bad += [f"cases {name}" for name, (tsv, want) in cases_cases.items() if parse_cases(tsv) != want]
bad += [f"table {name}" for name, (args, want) in table_cases.items() if case_table_ok(*args) != want]
for kind, cases in (("agents", agent_cases), ("uv", uv_cases), ("mise", mise_cases), ("npm", npm_cases), ("lock", lock_cases),
                    ("volume", volume_cases), ("control", control_cases),
                    ("launcher", launcher_cases), ("qt", qt_cases), ("portal", portal_cases),
                    ("verdict", verdict_cases), ("theme", theme_cases), ("cases", cases_cases),
                    ("table", table_cases)):
    for name in cases:
        print(f"{kind} {name}: {'ok' if f'{kind} {name}' not in bad else 'WRONG'}")
raise SystemExit(1 if bad else 0)
