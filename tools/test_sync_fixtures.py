"""Tests for tools/sync_fixtures.py: this tree is in sync, and every kind of drift is caught.

    python -m pytest tools
"""
from __future__ import annotations

import importlib.util
import json
import shutil
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
spec = importlib.util.spec_from_file_location("sync_fixtures", HERE / "sync_fixtures.py")
sf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sf)


def copy_repo(tmp: Path) -> Path:
    """The shared fixtures and the R copy, in a scratch repository."""
    for rel in ("conformance/fixtures", "r/tests/testthat/fixtures"):
        shutil.copytree(REPO / rel, tmp / rel)
    return tmp


def manifest(root: Path) -> dict:
    return json.loads((root / "conformance/fixtures/manifest.json").read_text(encoding="utf-8"))


def test_this_tree_is_in_sync():
    assert sf.manifest_problems(REPO) == []
    assert sf.copy_problems(REPO) == []
    assert sf.main(["--check"], REPO) == 0


def test_every_fixture_a_parity_case_names_is_in_the_manifest():
    files = manifest(REPO)["files"]
    for case in sorted((REPO / "conformance/cases").glob("*.json")):
        for f in json.loads(case.read_text(encoding="utf-8")).get("fixtures", []):
            listed = f in files or any(k.startswith(f.rstrip("/") + "/") for k in files)
            assert listed, f"{case.name}: fixture {f} is not in the manifest"


def test_the_byte_fixtures_keep_their_line_endings():
    # .gitattributes keeps sha256/ out of line-ending conversion in both places.
    for base in ("conformance/fixtures", "r/tests/testthat/fixtures"):
        assert b"\r\n" in (REPO / base / "sha256/crlf.csv").read_bytes()
        assert b"\r" not in (REPO / base / "sha256/lf.csv").read_bytes()


def test_a_changed_fixture_is_caught_until_the_manifest_is_rewritten(tmp_path):
    root = copy_repo(tmp_path)
    (root / "conformance/fixtures/merge_left.csv").write_bytes(b"REF_AREA,v\nAAA,1\n")
    assert sf.main(["--check"], root) == 1
    assert "changed since the manifest was written: merge_left.csv" in sf.manifest_problems(root)
    assert "differs: r/tests/testthat/fixtures/merge_left.csv" in sf.copy_problems(root)
    assert sf.main([], root) == 0
    assert sf.main(["--check"], root) == 0
    assert (root / "r/tests/testthat/fixtures/merge_left.csv").read_bytes() == b"REF_AREA,v\nAAA,1\n"


def test_a_new_fixture_needs_a_description(tmp_path, capsys):
    root = copy_repo(tmp_path)
    (root / "conformance/fixtures/new.csv").write_text("a\n1\n", encoding="utf-8")
    assert "not in the manifest: new.csv" in sf.manifest_problems(root)
    assert sf.main([], root) == 1                     # copied and hashed, not described
    assert "no description in the manifest: new.csv" in capsys.readouterr().out
    assert manifest(root)["files"]["new.csv"]["about"] == ""
    assert sf.main(["--check"], root) == 1
    m = manifest(root)
    m["files"]["new.csv"]["about"] = "A one-column file."
    (root / "conformance/fixtures/manifest.json").write_text(sf.render(m), encoding="utf-8")
    assert sf.manifest_problems(root) == []
    assert sf.main(["--check"], root) == 1             # the R copy of the manifest is behind
    assert sf.main([], root) == 0
    assert sf.main(["--check"], root) == 0


def test_a_removed_fixture_leaves_a_stale_entry_and_a_stale_copy(tmp_path):
    root = copy_repo(tmp_path)
    (root / "conformance/fixtures/merge_right.csv").unlink()
    assert "in the manifest but not on disk: merge_right.csv" in sf.manifest_problems(root)
    assert "stale:   r/tests/testthat/fixtures/merge_right.csv" in sf.copy_problems(root)
    assert sf.main([], root) == 0
    assert not (root / "r/tests/testthat/fixtures/merge_right.csv").exists()
    assert "merge_right.csv" not in manifest(root)["files"]


def test_an_edit_to_the_r_copy_is_caught_and_undone(tmp_path):
    root = copy_repo(tmp_path)
    (root / "r/tests/testthat/fixtures/indicators.csv").write_bytes(b"edited\n")
    (root / "r/tests/testthat/fixtures/extra.csv").write_bytes(b"x\n")
    probs = sf.copy_problems(root)
    assert "differs: r/tests/testthat/fixtures/indicators.csv" in probs
    assert "stale:   r/tests/testthat/fixtures/extra.csv" in probs
    assert sf.manifest_problems(root) == []            # the source did not change
    assert sf.main([], root) == 0
    assert sf.copy_problems(root) == []


def test_a_hidden_file_is_refused(tmp_path):
    root = copy_repo(tmp_path)
    (root / "conformance/fixtures/.hidden").write_text("x", encoding="utf-8")
    assert sf.main(["--check"], root) == 2
