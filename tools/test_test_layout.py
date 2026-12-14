"""The test folders that tools/check --full and CI collect in one pytest session.

pytest (default import mode, folders without __init__.py) refuses two test
modules with the same file name in one session: the second fails to collect
and the whole run stops. Each folder passes alone, so the clash shows only
when they run together. This test catches it before a push.

    python -m pytest tools
"""
from __future__ import annotations

import collections
import re
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]


def collected_folders() -> list[str]:
    """The folders tools/check --full passes to pytest."""
    text = (REPO / "tools" / "check").read_text(encoding="utf-8")
    m = re.search(r"-m pytest ([^\n]*?) -q", text)
    assert m, "tools/check no longer runs pytest over a list of folders"
    return m.group(1).split()


def test_no_two_test_modules_share_a_file_name():
    seen = collections.defaultdict(list)
    for folder in collected_folders():
        for p in (REPO / folder).rglob("test_*.py"):
            if "manual" in p.relative_to(REPO).parts:
                continue
            seen[p.name].append(p.relative_to(REPO).as_posix())
    clashes = {name: paths for name, paths in seen.items() if len(paths) > 1}
    assert not clashes, f"test modules with the same name, which pytest cannot collect together: {clashes}"


def test_ci_collects_the_same_folders_as_tools_check():
    wf = (REPO / ".github" / "workflows" / "python-tests.yml").read_text(encoding="utf-8")
    assert "-m pytest " + " ".join(collected_folders()) in wf
