"""The Stata QA as a condition of a release. Needs no Stata: standard library and git.

    python tools/stata_qa.py --lint             the names of the checks are valid
    python tools/stata_qa.py --verify [--rev C] commit C has a green Stata QA run
    python tools/stata_qa.py --verify --base B  ... and a higher version than commit B

GitHub's runners have no Stata licence, so `do stata/qa/run_tests.do` runs on a
computer with Stata and appends a stanza to stata/qa/test_history.txt.

--lint applies the runner's own naming rules. The runner refuses to start while
one name is wrong, and only somebody with Stata would see it: that is how
v0.21.0 and v0.22.0 were released without a Stata QA run.

--verify asks, of the commit and not of the files on disk: is there a full run
of exactly this Stata code (the same stata/src and stata/tests), from a clean
checkout, with the version being released and with every suite, and is the last
such run green?

--base names what is already released, which is `main` in a release pull
request. When the toolkit's code differs from it, the version must be higher:
a run of changed code under the old number would otherwise pass.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
RUNNER = "stata/qa/run_tests.do"
GUIDE = "stata/qa/TESTING_GUIDE.md"
HISTORY = "stata/qa/test_history.txt"
PKG = "stata/cso_toolkit.pkg"
# What net install reads, which the suite test_net_install.do runs.
INSTALL = ("stata/stata.toc", "stata/cso_toolkit.pkg", "stata/cso_toolkit_helpers.pkg",
           "stata/cso_toolkit_help.pkg", "stata/install_cso_toolkit.do")
CODE = ("stata/src", "stata/tests", *INSTALL)
SHIPPED = ("r/R", "python/src", "stata/src", *INSTALL)

_NAME = re.compile(r"^\* ([A-Z][A-Z0-9]*)-([0-9]{2,})([a-z]?)\. ")


def families(runner: str) -> list:
    m = re.search(r'^local FAMS "([^"]+)"', runner, flags=re.M)
    if not m:
        raise ValueError(f"{RUNNER}: no line `local FAMS \"...\"`")
    return m[1].split()


def retired_names(guide: str) -> dict:
    """{suite: names} from the table "Retired names" of the testing guide."""
    out: dict = {}
    if "### Retired names" not in guide:
        return out
    for ln in guide.split("### Retired names", 1)[1].splitlines():
        if ln.startswith("#"):
            break
        cells = [c.strip(" `") for c in ln.strip().strip("|").split("|")]
        if len(cells) >= 2 and re.fullmatch(r"[A-Z][A-Z0-9]*-[0-9]{2,}[a-z]?", cells[1]):
            out.setdefault(cells[0], set()).add(cells[1])
    return out


def check_names(text: str, fams: list, retired: set) -> list:
    """What is wrong with the names of one suite's checks, as run_tests.do judges it."""
    errs, seen, last, in_block, n = [], set(), {}, False, 0
    for ln in text.splitlines():
        s = ln.replace("\t", " ").strip()
        if in_block:
            in_block = s != "end"
            continue
        if re.match(r"^(mata|python) *:? *$", s):
            in_block = True
            continue
        m = _NAME.match(s)
        if not m:
            continue
        n += 1
        fam, num, let = m[1], int(m[2]), m[3]
        name = f"{fam}-{m[2]}{let}"
        if name in retired:
            errs.append(f"{name} is a retired name")
        if name in seen:
            errs.append(f"{name} is used twice")
        seen.add(name)
        if fam not in fams:
            errs.append(f"{name}: {fam} is not a family")
            continue
        pnum, plet = last.get(fam, (0, ""))
        skipped = [k for k in range(pnum + 1, num)
                   if not any(re.fullmatch(rf"{fam}-0*{k}[a-z]?", r) for r in retired)]
        if (num, let) <= (pnum, plet) or skipped:
            prev = f"{fam}-{pnum:02d}{plet}" if pnum else "the start"
            errs.append(f"{name} is out of order (after {prev})")
        last[fam] = max((num, let), (pnum, plet))
    if not n:
        errs.append("no check has a name (a comment line: * FAMILY-NN. what it asks)")
    return errs


def lint(repo: Path = REPO) -> list:
    fams = families((repo / RUNNER).read_text(encoding="utf-8"))
    retired = retired_names((repo / GUIDE).read_text(encoding="utf-8"))
    errs = []
    for p in sorted((repo / "stata" / "tests").glob("test_*.do")):
        text = p.read_text(encoding="utf-8", errors="replace")
        errs += [f"stata/tests/{p.name}: {e}"
                 for e in check_names(text, fams, retired.get(p.stem[len("test_"):], set()))]
    return errs


def stanzas(history: str) -> list:
    """The full runs in the history, oldest first."""
    out: list = []
    for ln in history.splitlines():
        m = re.match(r"^([A-Z][A-Za-z ]*):\s+(.*?)\s*$", ln)
        if m and m[1] == "Test Run":
            out.append({})
        if m and out:
            out[-1][m[1]] = m[2]
        s = re.match(r"^  - (\S+)\s+(\S+)\s+(\d+) checks\s+\d+ asserts\s+(\d+)s", ln)
        if s and out:
            out[-1].setdefault("suites", []).append(
                {"name": s[1], "status": s[2], "checks": int(s[3]), "seconds": int(s[4])})
    return out


def _git(repo: Path, *args: str):
    r = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True,
                       encoding="utf-8", errors="replace")
    return r.stdout if r.returncode == 0 else None


def version_at(repo: Path, rev: str) -> str:
    m = re.search(r"(?m)^d Version:\s*(\S+)", _git(repo, "show", f"{rev}:{PKG}") or "")
    return m[1] if m else "(unknown)"


def runs_of(repo: Path, rev: str) -> list:
    """The recorded full runs of exactly the Stata code of commit `rev`, oldest first."""
    want = [_git(repo, "rev-parse", "--verify", f"{rev}:{p}") for p in CODE]
    return [r for r in stanzas(_git(repo, "show", f"{rev}:{HISTORY}") or "")
            if re.fullmatch(r"[0-9a-f]{40}", r.get("Commit", ""))
            and [_git(repo, "rev-parse", "--verify", f"{r['Commit']}:{p}") for p in CODE] == want]


def newer(repo: Path, rev: str, base: str) -> list:
    """Why the version of `rev` does not go with its changes since `base`; [] when it does."""
    if _git(repo, "rev-parse", "--verify", "--quiet", f"{base}^{{commit}}") is None:
        return [f"{base} is not a commit"]
    if all(_git(repo, "rev-parse", f"{base}:{p}") == _git(repo, "rev-parse", f"{rev}:{p}") for p in SHIPPED):
        return []
    new, old = version_at(repo, rev), version_at(repo, base)
    key = [tuple(int(n) for n in re.findall(r"\d+", v.split("-")[0])) for v in (new, old)]
    return [] if key[0] > key[1] else [
        f"the toolkit's code has changed since version {old}, and the version is {new}: it must be higher"]


def verify(repo: Path = REPO, rev: str = "HEAD") -> list:
    """Why commit `rev` has no green Stata QA run of its own code; [] when it has one."""
    want = [_git(repo, "rev-parse", "--verify", f"{rev}:{p}") for p in CODE]
    if None in want:
        return [f"{rev} is not a commit with {' and '.join(CODE)}"]
    n_suites = len(re.findall(r"(?m)/test_\w+\.do$",
                              _git(repo, "ls-tree", "--name-only", rev, "stata/tests/") or ""))
    version = version_at(repo, rev)
    same = runs_of(repo, rev)
    if not same:
        runs = stanzas(_git(repo, "show", f"{rev}:{HISTORY}") or "")
        last = (f"the last recorded run is of version {runs[-1].get('Version')}, "
                f"{runs[-1].get('Test Run')}, {runs[-1].get('Result')}" if runs else "no run is recorded")
        return [f"no full run of this Stata code is recorded; {last}"]
    r, errs = same[-1], []
    if r.get("Result") != "GATE GREEN":
        errs.append(f"the last run of this code is {r.get('Result')}")
    if r.get("Dirty") != "no":
        errs.append("the run was made with uncommitted changes")
    if r.get("Version") != version:
        errs.append(f"the run is of version {r.get('Version')}, the commit is {version}")
    if r.get("Suites") != f"{n_suites} run, {n_suites} green, 0 red":
        errs.append(f"the run has '{r.get('Suites')}', the commit has {n_suites} suites")
    return errs


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--lint", action="store_true", help="check the names of the checks")
    mode.add_argument("--verify", action="store_true", help="check that a commit has a green run")
    ap.add_argument("--rev", default="HEAD", help="with --verify: the commit (default HEAD)")
    ap.add_argument("--base", help="with --verify: the released commit whose version must be lower")
    a = ap.parse_args()
    old = newer(REPO, a.rev, a.base) if a.verify and a.base else []
    errs = lint() if a.lint else verify(rev=a.rev)
    for e in old + errs:
        print(f"[stata_qa] FAIL {e}")
    if old:
        print("  Fix: give the release its version in every place tools/check_versions.py names, then run "
              "the Stata QA and the certificate again.")
    if errs:
        print("  Fix: " + ("name the checks as stata/qa/TESTING_GUIDE.md says; until then "
                           "do stata/qa/run_tests.do does not start." if a.lint else
                           "on a clean checkout, run `do stata/qa/run_tests.do` in Stata and commit "
                           "stata/qa/test_history.txt."))
    if old or errs:
        return 1
    print("[stata_qa] PASS " + ("every check of the Stata suites has a valid name." if a.lint
                                else f"a green Stata QA run of this code is recorded ({a.rev[:12]})."))
    return 0


if __name__ == "__main__":
    sys.exit(main())
