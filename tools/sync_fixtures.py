"""Keep the shared test fixtures, their manifest and the R package's copy in step.

conformance/fixtures/ holds the synthetic input files every language tests
against: the parity cases read them, and so do the R, Python and Stata unit
tests. Python and Stata read them where they are. R cannot: R CMD check runs
the tests from the package alone, without the rest of the repository, so the
R tests read a byte-for-byte copy in r/tests/testthat/fixtures/.

conformance/fixtures/manifest.json lists every fixture with its size, its
SHA-256 and a line saying what it is for. A fixture that changes without the
manifest changing is caught here, so a change to a fixture is always a change
someone made on purpose, and the commit that makes it shows the new hash.

    python tools/sync_fixtures.py           # copy to R, update sizes and hashes
    python tools/sync_fixtures.py --check   # report differences, exit 1 if any

Writing never invents a description: a new fixture gets an empty `about`, and
--check fails until someone fills it in. tools/check runs --check.
"""

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "conformance" / "fixtures"
TARGET = ROOT / "r" / "tests" / "testthat" / "fixtures"
MANIFEST = "manifest.json"

ABOUT = ("Shared synthetic test fixtures. Every file under conformance/fixtures/ is listed "
         "with its size in bytes, its SHA-256 and what it is for. tools/sync_fixtures.py "
         "updates the sizes and hashes and copies the folder to r/tests/testthat/fixtures/; "
         "--check fails on any difference. No row comes from a real release.")


def fixture_files(base: Path) -> list[str]:
    """Every file below `base`, as a POSIX path relative to it, sorted."""
    if not base.exists():
        return []
    return sorted(p.relative_to(base).as_posix() for p in base.rglob("*") if p.is_file())


def digest(path: Path) -> dict:
    data = path.read_bytes()
    return {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def read_manifest(root: Path = ROOT) -> dict:
    p = root / "conformance" / "fixtures" / MANIFEST
    if not p.exists():
        return {"about": ABOUT, "files": {}}
    return json.loads(p.read_text(encoding="utf-8"))


def render(manifest: dict) -> str:
    # Files in path order, LF endings: the manifest's own bytes are stable.
    return json.dumps(manifest, indent=2, sort_keys=False, ensure_ascii=False) + "\n"


def expected_manifest(root: Path = ROOT) -> dict:
    """The manifest as it should be: today's sizes and hashes, the descriptions kept."""
    src = root / "conformance" / "fixtures"
    old = read_manifest(root).get("files", {})
    files = {}
    for rel in fixture_files(src):
        if rel == MANIFEST:
            continue
        entry = digest(src / rel)
        entry["about"] = old.get(rel, {}).get("about", "")
        files[rel] = entry
    return {"about": ABOUT, "files": files}


def manifest_problems(root: Path = ROOT) -> list[str]:
    """What is wrong with the manifest on disk, one line each."""
    src = root / "conformance" / "fixtures"
    have = read_manifest(root).get("files", {})
    want = expected_manifest(root)["files"]
    out = []
    for rel, entry in want.items():
        if rel not in have:
            out.append(f"not in the manifest: {rel}")
            continue
        if (have[rel].get("sha256"), have[rel].get("bytes")) != (entry["sha256"], entry["bytes"]):
            out.append(f"changed since the manifest was written: {rel}")
        if not str(have[rel].get("about", "")).strip():
            out.append(f"no description in the manifest: {rel}")
    for rel in have:
        if rel not in want:
            out.append(f"in the manifest but not on disk: {rel}")
    p = src / MANIFEST
    if p.exists() and not out and p.read_text(encoding="utf-8") != render(expected_manifest(root)):
        out.append(f"{MANIFEST} is not in the form the tool writes; run python tools/sync_fixtures.py")
    return out


def copy_problems(root: Path = ROOT, fix: bool = False) -> list[str]:
    """Differences between the shared fixtures and the R copy; with fix, remove them."""
    src = root / "conformance" / "fixtures"
    dst = root / "r" / "tests" / "testthat" / "fixtures"
    files = fixture_files(src)
    out = []
    for rel in files:
        s, d = src / rel, dst / rel
        if d.is_file() and d.read_bytes() == s.read_bytes():
            continue
        out.append(("differs: " if d.exists() else "missing: ") + d.relative_to(root).as_posix())
        if fix:
            d.parent.mkdir(parents=True, exist_ok=True)
            d.write_bytes(s.read_bytes())
    for rel in fixture_files(dst):
        if rel not in files:
            out.append("stale:   " + (dst / rel).relative_to(root).as_posix())
            if fix:
                (dst / rel).unlink()
    return out


def main(argv: list[str], root: Path = ROOT) -> int:
    check = "--check" in argv
    src = root / "conformance" / "fixtures"
    hidden = [f for f in fixture_files(src) if any(part.startswith(".") for part in f.split("/"))]
    if hidden:
        # R CMD check notes hidden files in a package.
        print("hidden files cannot be fixtures:", ", ".join(hidden))
        return 2
    if check:
        problems = manifest_problems(root) + copy_problems(root)
        for line in problems:
            print(line)
        if problems:
            print("run python tools/sync_fixtures.py, then describe any new fixture in "
                  "conformance/fixtures/manifest.json")
        return 1 if problems else 0
    (src / MANIFEST).write_bytes(render(expected_manifest(root)).encode("utf-8"))
    changes = copy_problems(root, fix=True)
    for line in changes:
        print(line)
    undescribed = [l for l in manifest_problems(root) if l.startswith("no description")]
    for line in undescribed:
        print(line)
    n = len(fixture_files(src))
    print(f"{n} fixture file(s) in sync with the R copy"
          + (f"; {len(changes)} change(s) made" if changes else ""))
    return 1 if undescribed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
