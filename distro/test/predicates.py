# Pass/fail rules for the distro suite, kept apart so test_predicates.py can check them on
# canned outputs. Every agent must report its own exit status; a summary line is not enough.
from json import loads as json_loads  # common.py imports json too; avoid redefining it
import re

AGENTS = ("claude", "codex")
_STATUS = re.compile(r"^(claude|codex): (?:exit=(\d+)|not found)", re.M)


def agent_statuses(out):
    """Map each agent to its exit status; "not found" counts as 127. Missing agents are absent."""
    return {m[1]: int(m[2]) if m[2] is not None else 127 for m in _STATUS.finditer(out)}


def agents_ok(out):
    statuses = agent_statuses(out)
    return all(statuses.get(a) == 0 for a in AGENTS)


def uv_ok(out):
    """probe.sh's fresh `uv run --with numpy`: exit 0, and NumPy imported in uv's own Python."""
    return (re.search(r"^uv-numpy: exit=0$", out, re.M) is not None
            and re.search(r"^uv-numpy: /\S+ \d+\.\d+", out, re.M) is not None)


def npm_global_ok(out):
    """probe.sh: `npm install -g cowsay` worked and `cowsay` then ran by name."""
    return re.search(r"^npm-global: exit=0$", out, re.M) is not None


def lock_answer(status, out):
    """Dux's reply to `lock isLocked`: True, False, or None for a failed or unreadable query."""
    return {"true": True, "false": False}.get(out.strip()) if status == 0 else None


def volume_step(before, after):
    """Step between two `wpctl get-volume` outputs, or None if either is unreadable."""
    nums = [re.search(r"Volume: ([\d.]+)", s) for s in (before, after)]
    return None if None in nums else round(float(nums[1][1]) - float(nums[0][1]), 3)


def fills_output(out, gap):
    """A window's width and its output's, in pixels: all of it but a gap on each side."""
    try:
        window, output = map(float, out.split())
    except ValueError:
        return False
    return window == output - 2 * gap


def launcher_opened(before, after):
    """`niri msg -j layers` before and after Mod+Space: Dux's launcher layer appeared."""
    def spotlight(layers):
        try:
            return any(l.get("namespace") == "dms:spotlight" for l in json_loads(layers))
        except ValueError:
            return False
    return not spotlight(before) and spotlight(after)


def qt_themed(out):
    """qt-env.sh output: user services and Niri-spawned apps both get the gtk3 Qt theme."""
    lines = dict(line.split(": ", 1) for line in out.splitlines() if ": " in line)
    return lines.get("manager") == "gtk3" and lines.get("spawned") == "gtk3"


def portal_ok(status, jobs, active):
    """Portal start jobs this boot ("UID TYPE RESULT" lines from the journal, any user manager)
    all succeeded, the query worked and found some, and the desktop user's portal is active."""
    results = [line.split()[-1] for line in jobs.splitlines() if line.strip()]
    return status == 0 and bool(results) and all(r == "done" for r in results) and active.strip() == "active"


def what(check):
    """CHECK without "boot2: " and the like, which says where it ran. Proven in one place, it's
    proven in all, because they share its code."""
    return check.split(": ", 1)[-1]


def verdict(results, controls, negative):
    """Why a suite fails, or None. CONTROLS and NEGATIVE: see finish() in common.py. A suite without
    CONTROLS only fails with its checks."""
    here = {c: says for c, says in (controls or {}).items() if c.startswith("control: ") != negative}
    failed = {r["check"]: r["detail"] for r in results if r["status"] == "fail"}
    proven = {what(c) for c in controls or {}}
    errors = {
        "unexpected failures": failed.keys() - here,
        "broken, but passed or never ran": here.keys() - failed,
        "failed in another way than its control should make it": {
            c for c in failed.keys() & here if not re.search(here[c], failed[c])},
        "needs either a control or unproven=": {
            r["check"] for r in results if controls and (what(r["check"]) in proven) == bool(r["unproven"])},
    }
    return "; ".join(f"{error}: {sorted(checks)}" for error, checks in errors.items() if checks) or None


def theme_ok(mode, portal, lums):
    """Dux's light/dark toggle reached the portal (org.freedesktop.appearance color-scheme:
    1 dark; 0 or 2 light) and the windows' pixels (mean luminance 0-255 per app)."""
    m = re.search(r"<uint32 (\d)>", portal)
    if m is None or not lums or any(v < 0 for v in lums.values()):
        return False
    if mode == "dark":
        return m[1] == "1" and all(v < 128 for v in lums.values())
    return m[1] in ("0", "2") and all(v >= 128 for v in lums.values())


def case_table_ok(status, rows, expected):
    """The context's case table was read (STATUS 0) and has a row for every EXPECTED case."""
    return status == 0 and set(expected) <= set(rows)


def parse_cases(tsv):
    """cases.sh TSV rows (name, exit status, seconds, last line) as {name: (status, seconds, last)}."""
    rows = {}
    for line in tsv.splitlines():
        parts = line.split("\t")
        if len(parts) == 4 and parts[1].isdigit():
            rows[parts[0]] = (int(parts[1]), parts[2], parts[3])
    return rows
