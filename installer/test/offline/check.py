"""Asks Nix what installing each machine from the ISO would do without a network.

Nix gets the install's situation: a target store with only the machine's .drv files, and the
stick's store as the one substituter. Neither store needs files besides those in /nix/store, only a
database of what it holds. Asking whether the stick's own store could build the machine isn't
the same: Nix would then reuse paths that the install rebuilds in the target.
"""
import json
import os
import re
import subprocess
import sys

TMP = os.environ["TMPDIR"]
# The options that calamares/patch-main.sh gives nixos-install.
OPTIONS = ["--option", "substitute", "true", "--option", "always-allow-substitutes", "true"]
NIX = ["nix", "--extra-experimental-features", "nix-command"]


def store(name, registration):
    url = f"local?state={TMP}/{name}&log={TMP}/{name}/log&real=/nix/store"
    subprocess.run(["nix-store", "--store", url, "--load-db"], input=registration, text=True, check=True)
    return url


def read(path):
    with open(path) as f:
        return f.read()


def recipes(drvs):
    """The database entries of these .drv files and all those they refer to. A dry run doesn't
    read the hash, the size or the references, so they are left out."""
    seen, todo = set(), set(drvs)
    while todo:
        seen |= todo
        todo = {i for d in todo for i in re.findall(r'/nix/store/[^"]*\.drv(?=")', read(d))} - seen
    return "".join(f"{d}\n{'0' * 64}\n0\n\n0\n" for d in seen)


def name(path):
    return re.sub(r"\.drv$", "", os.path.basename(path)[33:])


def missing(target, stick, on_stick, drv):
    """The packages that aren't on the stick and that Nix would build from a source it has to
    download: {package: (what needs it, its sources)}. Those that are only needed to build another
    one of them are left out."""
    out = subprocess.run([*NIX, "build", f"{drv}^out", "--dry-run", "--store", target, *OPTIONS,
                          "--option", "substituters", f"{stick}&trusted=true"], text=True, capture_output=True)
    section = re.search(r"will be built:\n((?:  .*\n)+)", out.stderr)
    if out.returncode or not section or drv not in section[1]:
        sys.exit(f"Nix doesn't say that it would build {drv}:\n{out.stderr}")
    shown = json.loads(subprocess.run([*NIX, "derivation", "show", "--store", target, *section[1].split()],
                                      text=True, capture_output=True, check=True).stdout)["derivations"]
    found, seen, todo = {}, set(), [(os.path.basename(drv), "out", "")]
    while todo:
        at, output, parent = todo.pop()
        if (at, output) in seen:
            continue
        seen.add((at, output))
        package = name(shown[at]["outputs"][output]["path"])
        # Nix also lists a package of which the stick has the output needed here, but not another one.
        needs = [(i, o, package) for i, wanted in shown[at]["inputs"]["drvs"].items() if i in shown
                 for o in wanted["outputs"] if os.path.basename(shown[i]["outputs"][o].get("path", "")) not in on_stick]
        if sources := sorted(name(i) for i, o, _ in needs if "hash" in shown[i]["outputs"][o]):
            found[package] = (parent, sources)
        else:
            todo += needs
    return found


def main():
    machines, failed = json.loads(os.environ["machines"]), False
    target = store("target", recipes(m["drv"] for m in machines.values()))
    stick = store("stick", read(f"{os.environ['stick']}/registration"))
    on_stick = set(map(os.path.basename, read(f"{os.environ['stick']}/store-paths").split()))
    for machine, m in machines.items():
        found, reason = missing(target, stick, on_stick, m["drv"]), m["needsNetwork"]
        if reason:
            ok = bool(found)
            print(f"{'ok  ' if ok else 'FAIL'} {machine}: " + (f"needs the network, as expected ({reason})" if ok else "needs no network any more, so remove its needsNetwork"))
        else:
            ok = not found
            print(f"{'ok  ' if ok else 'FAIL'} {machine}: " + ("needs no network" if ok else "these packages are missing from the ISO, so offline.nix should add them"))
        for package, (parent, sources) in sorted(found.items()):
            more = f" and {len(sources) - 2} more" if len(sources) > 2 else ""
            print(f"       {package}, needed by {parent}: Nix would download {', '.join(sources[:2])}{more}")
        failed |= not ok
    sys.exit(failed)


main()
