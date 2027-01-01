"""Tests for tools/check_names.py: the tree passes, and each rule catches a break."""
from __future__ import annotations

import importlib.util
from pathlib import Path

_spec = importlib.util.spec_from_file_location("check_names", Path(__file__).with_name("check_names.py"))
cn = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cn)


def test_this_tree_follows_the_naming_scheme():
    assert cn.problems() == []


def test_the_rename_tables_are_found_in_both_languages():
    r, py = cn.r_renamed(), cn.python_renamed()
    assert r.pop("dw_regions") == "dw_aggregate_groupings"  # R only
    assert r == py
    assert r["dw_read_provenance"] == "dw_provenance_read"
    assert len(r) == 15


def test_the_tables_follow_the_removed_names_list():
    listed = cn.removed_list()
    assert cn.removed_list_problems(cn.r_renamed(), cn.python_renamed(), listed) == []
    out = cn.removed_list_problems({"a": "dw_a", "b": "dw_b"}, {"a": "dw_x"},
                                   {"r": {"a": "dw_a"}, "python": {"a": "dw_a"}})
    assert len(out) == 2
    assert out[0].startswith("r: the old names do not follow") and "not listed: ['b']" in out[0]
    assert "other replacement: ['a']" in out[1]


def test_a_command_removed_from_stata_needs_its_stub(tmp_path):
    assert cn.removed_list()["stata"] == {"dw_api_cached": "dw_api_fetch"}
    listed = {"stata": {"dw_old": "dw_new"}}
    (tmp_path / "stata" / "src").mkdir(parents=True)
    assert len(cn.stata_stub_problems(listed, tmp_path)) == 1
    (tmp_path / "stata" / "src" / "dw_old.ado").write_text("* dw_old was removed; use dw_new.\n")
    assert cn.stata_stub_problems(listed, tmp_path) == []


def test_a_name_outside_the_scheme_is_reported():
    out = cn.scheme_problems({"r": {"dw_ok", "cso_toolkit_ok", "bare_name", "old_one"}},
                             old_names={"old_one"})
    assert len(out) == 1 and "`bare_name`" in out[0]


def test_tables_that_disagree_are_reported():
    exports = {"r": {"a", "dw_a", "b", "dw_b"}, "python": {"a", "dw_a", "dw_b"}}
    out = cn.renamed_problems({"a": "dw_a", "b": "dw_b"}, {"a": "dw_x"}, exports)
    assert any("`b` is an old name in R only" in p for p in out)
    assert any("renamed dw_a in R but dw_x in Python" in p for p in out)
    assert any("python: `a` is renamed `dw_x`, which is not exported" in p for p in out)


def test_an_old_name_that_is_not_exported_in_r_or_still_exported_in_python_is_reported():
    out = cn.renamed_problems({"a": "dw_a"}, {"a": "dw_a"}, {"r": {"dw_a"}, "python": {"dw_a"}})
    assert out == ["r: the old name `a` is not exported (R keeps it as a stub)"]
    out = cn.renamed_problems({"a": "dw_a"}, {"a": "dw_a"}, {"r": {"a", "dw_a"}, "python": {"a", "dw_a"}})
    assert out == ["python: the old name `a` is still in __all__ (it was removed)"]


def test_a_name_defined_in_two_files_is_reported(tmp_path):
    (tmp_path / "r" / "R").mkdir(parents=True)
    (tmp_path / "python" / "src").mkdir(parents=True)
    (tmp_path / "stata" / "src").mkdir(parents=True)
    (tmp_path / "r" / "R" / "a.R").write_text("dw_x <- function() 1\n.helper <- function() 2\n")
    (tmp_path / "r" / "R" / "b.R").write_text(".helper <- function() 3\n  dw_x <- 4  # indented: not top level\n")
    (tmp_path / "python" / "src" / "a.py").write_text("def dw_y():\n    pass\n\ndef _private():\n    pass\n")
    (tmp_path / "python" / "src" / "b.py").write_text("def dw_y():\n    pass\n\ndef _private():\n    pass\n")
    (tmp_path / "stata" / "src" / "dw_z.ado").write_text("program define dw_z\nend\n")
    (tmp_path / "stata" / "src" / "other.ado").write_text("cap program drop dw_z\nprogram define dw_z\nend\n")
    out = cn.duplicate_problems(tmp_path)
    assert any(p.startswith("R: `.helper` is defined in 2 files") for p in out)
    assert any(p.startswith("Python: `dw_y` is defined in 2 files") for p in out)
    assert any(p.startswith("Stata: `dw_z` is defined in 2 files") for p in out)
    assert not any("_private" in p or "`dw_x`" in p for p in out)


def test_the_stata_package_must_list_every_file_and_every_command_needs_help(tmp_path):
    src = tmp_path / "stata" / "src"
    src.mkdir(parents=True)
    for n in ("dw_a.ado", "dw_a.sthlp", "dw_b.ado", "_dw_helper.ado"):
        (src / n).write_text("")
    st = tmp_path / "stata"
    (st / "stata.toc").write_text("v 3\np cso_toolkit x\np cso_toolkit_help x\n")
    (st / "cso_toolkit.pkg").write_text("v 3\nd x\nf src/dw_a.ado\nf src/dw_a.ado\nf src/dw_a.sthlp\nf src/gone.ado\n")
    (st / "cso_toolkit_help.pkg").write_text("v 3\nd x\nf src/dw_a.sthlp\n")
    out = cn.stata_package_problems(tmp_path)
    assert "stata: `dw_b` has no help file (dw_b.sthlp)" in out
    assert "stata: cso_toolkit.pkg does not list src/dw_b.ado" in out
    assert "stata: cso_toolkit.pkg lists src/gone.ado, which is not in stata/src" in out
    assert "stata: cso_toolkit.pkg lists src/dw_a.sthlp, which belongs in another package" in out
    assert "stata: cso_toolkit.pkg lists src/dw_a.ado more than once" in out
    assert "stata: stata/cso_toolkit_helpers.pkg is missing" in out
    assert "stata: stata.toc does not list the package cso_toolkit_helpers" in out
    (st / "cso_toolkit_helpers.pkg").write_text("v 3\nd x\n")
    out2 = cn.stata_package_problems(tmp_path)
    assert "stata: cso_toolkit_helpers.pkg does not list src/_dw_helper.ado" in out2
    assert len(out) == len(out2) == 7


def test_a_stata_package_of_more_than_100_files_is_reported(tmp_path):
    src = tmp_path / "stata" / "src"
    src.mkdir(parents=True)
    names = [f"_dw_{i}.ado" for i in range(101)]
    for n in names:
        (src / n).write_text("")
    st = tmp_path / "stata"
    (st / "stata.toc").write_text("".join(f"p {p} x\n" for p in cn.STATA_PACKAGES))
    for p in cn.STATA_PACKAGES:
        (st / f"{p}.pkg").write_text("v 3\n")
    pkg = st / "cso_toolkit_helpers.pkg"
    pkg.write_text("v 3\n" + "".join(f"f src/{n}\n" for n in names))
    assert cn.stata_package_problems(tmp_path) == [
        "stata: cso_toolkit_helpers.pkg lists 101 files, and net install takes at most 100: split it"]
    (src / names[-1]).unlink()
    full = "v 3\n" + "".join(f"f src/{n}\n" for n in names[:-1])
    pkg.write_text(full)
    assert cn.stata_package_problems(tmp_path) == []
    # A file from another folder, or for one platform, takes a place too.
    for line, path in (("F extras/a.dta", "extras/a.dta"), ("g WIN64 a.plugin", "a.plugin")):
        pkg.write_text(full + line + "\n")
        assert cn.stata_package_problems(tmp_path) == [
            f"stata: cso_toolkit_helpers.pkg lists {path}, which is not in stata/src",
            "stata: cso_toolkit_helpers.pkg lists 101 files, and net install takes at most 100: split it"]


def test_a_function_missing_from_the_readme_is_reported(tmp_path):
    (tmp_path / "README.md").write_text("Uses `dw_a`, `dw_b()` and dw_c without backticks; `dw_dx`.\n",
                                        encoding="utf-8")
    out = cn.readme_problems({"dw_a", "dw_b", "dw_c", "dw_d"}, tmp_path)
    assert [p.split("`")[1] for p in out] == ["dw_c", "dw_d"]
