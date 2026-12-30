"""The block ``places`` of cso_project.yml: where each folder's original is kept.

The parity case ``places_setting`` compares the three languages on 27
settings; here is what the message says, Windows line endings, and a project
without the block. Mirrors: r/tests/testthat/test-places_setting.R,
stata/tests/test_places_setting.do.
"""

from __future__ import annotations

from pathlib import Path

import pytest

from cso_toolkit.dw_project import _home_of, _read_project

GOOD = ["places:", "  default: repo", "  repo_raw: 01/raw", "  repo_wrk: 01/wrk", "  raw/big: teams"]


def project(folder: Path, lines: list, eol: str = "\n") -> Path:
    f = folder / "cso_project.yml"
    f.write_bytes((eol.join(["schema: cso_project/1", "collaboration: single-producer", *lines]) + eol).encode())
    return f


def test_windows_line_endings_read_the_same(tmp_path):
    a = _read_project(project(tmp_path, GOOD))["places"]
    assert _read_project(project(tmp_path, GOOD, "\r\n"))["places"] == a
    assert _home_of("raw/big/a.csv", a) == "teams"
    assert _home_of("raw/bigger/a.csv", a) == "repo"


def test_a_mistake_names_the_file_the_mistake_and_the_fix(tmp_path):
    f = project(tmp_path, [*GOOD, "  wrk/ed: sharepoint"])
    with pytest.raises(ValueError) as e:
        _read_project(f)
    for part in ("[cso_toolkit.places]", "cso_project.yml", "`wrk/ed: sharepoint` is not a home", "Fix: use repo, teams or z."):
        assert part in str(e.value)


def test_a_project_without_the_block_has_no_places(tmp_path):
    p = _read_project(project(tmp_path, [])).get("places")
    assert p is None
    assert _home_of("raw/big/a.csv", p) is None
