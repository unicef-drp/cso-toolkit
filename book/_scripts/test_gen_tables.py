"""Tests for book/_scripts/gen_tables.py: the docs drift check fails when it should.

    python -m pytest book/_scripts
"""
from __future__ import annotations

import copy
import importlib.util
import json
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("gen_tables", HERE / "gen_tables.py")
gt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gt)

NOTES = json.loads(gt.NOTES.read_text(encoding="utf-8"))


def _errors(notes: dict) -> list:
    return gt.coverage(notes)[2]


def test_the_committed_notes_agree_with_the_code():
    assert _errors(NOTES) == []


def test_an_export_without_a_row_is_an_error():
    n = copy.deepcopy(NOTES)
    for sec in n["sections"]:
        if "dw_stage" in sec["rows"]:
            sec["rows"].remove("dw_stage")
    errs = _errors(n)
    assert any("`dw_stage` is exported" in e and "has no row" in e for e in errs)


def test_a_row_for_a_function_that_does_not_exist_is_an_error():
    n = copy.deepcopy(NOTES)
    n["sections"][0]["rows"].append("dw_no_such_function")
    assert any("dw_no_such_function" in e for e in _errors(n))


def test_a_note_denying_an_existing_function_is_an_error():
    n = copy.deepcopy(NOTES)
    n["functions"]["dw_stage"]["python"] = "No (R only)"
    assert any("exists in Python" in e for e in _errors(n))


def test_a_missing_language_needs_a_note():
    n = copy.deepcopy(NOTES)
    del n["functions"]["dw_run"]["python"]
    assert any("`dw_run` is not in Python" in e for e in _errors(n))


def test_a_note_claiming_a_missing_function_exists_is_an_error():
    n = copy.deepcopy(NOTES)
    n["functions"]["dw_run"]["python"] = "Yes"
    assert any("starts with \"Yes\"" in e for e in _errors(n))


def test_check_mode_fails_on_a_stale_file(tmp_path, monkeypatch, capsys):
    monkeypatch.setattr(gt, "OUT", tmp_path)
    monkeypatch.setattr("sys.argv", ["gen_tables.py"])
    assert gt.main() == 0                       # write a fresh copy
    (tmp_path / "api-keys.md").write_text("edited by hand\n", encoding="utf-8")
    (tmp_path / "leftover.md").write_text("x\n", encoding="utf-8")
    monkeypatch.setattr("sys.argv", ["gen_tables.py", "--check"])
    assert gt.main() == 1
    out = capsys.readouterr().out
    assert "api-keys.md (out of date or missing)" in out
    assert "leftover.md (no longer generated)" in out


def test_every_api_key_is_in_both_languages_and_described():
    keys = gt.api_keys()
    assert len(keys) == len(NOTES["api_keys"])
    assert all(v["r"] and v["python"] for v in keys.values())


def test_rule_counts_match_the_registries():
    rules = gt.audit_rules()
    assert sum(1 for v in rules.values() if v["r"] is not None) >= 16
    assert sum(1 for v in rules.values() if v["python"] is not None) >= 19
    stata = {k: v["stata"] for k, v in rules.items() if v["stata"] is not None}
    assert len(stata) >= 11
    assert stata["io-use"] == "Direct .dta read."
    assert stata["api-download"] == "A shell download bypasses the cache."


def test_index_flags_a_function_without_a_description(monkeypatch):
    n = copy.deepcopy(NOTES)
    sections, cells, errs = gt.coverage(n)
    monkeypatch.setattr(gt, "r_titles", lambda: {})
    monkeypatch.setattr(gt, "stata_titles", lambda: {})
    errors = []
    gt.render_index(sections, cells, n, errors)
    assert any("has no one-line description" in e for e in errors)


def test_index_flags_a_chapter_that_does_not_exist():
    n = copy.deepcopy(NOTES)
    n["functions"]["dw_stage"]["chapter"] = "no-such-chapter"
    sections, cells, _ = gt.coverage(n)
    errors = []
    gt.render_index(sections, cells, n, errors)
    assert any("no-such-chapter.qmd, which does not exist" in e for e in errors)


def _case(**kw) -> dict:
    c = {"id": "x", "title": "t", "kind": "json", "fixtures": [], "expect": {"a": 1},
         "languages": ["r", "python"], "gaps": {"stata": {"issue": "i", "reason": "r"}},
         "surface": ["dw_save"]}
    c.update(kw)
    return c


def test_the_committed_cases_name_only_exported_functions():
    assert gt.surface_errors(gt.cases()) == []


def test_a_surface_with_prose_or_an_unknown_name_is_an_error():
    errs = gt.surface_errors([_case(surface=["dw_save (multi-producer guards)"])])
    assert any("`dw_save (multi-producer guards)`, which R does not export" in e for e in errs)
    assert any("which Python does not export" in e for e in errs)


def test_a_list_surface_is_checked_only_in_the_languages_the_case_runs():
    # dw_aggregate_data_v2 is not in Stata, but Stata is a gap here: no error.
    assert gt.surface_errors([_case(surface=["dw_aggregate_data_v2"])]) == []


def test_a_surface_keyed_by_language_checks_each_language():
    ok = _case(languages=["r", "python", "stata"], gaps={},
               surface={"r": ["dw_api_fetch"], "python": ["dw_api_fetch"],
                        "stata": ["dw_require_no_api"]})
    assert gt.surface_errors([ok]) == []
    bad = copy.deepcopy(ok)
    # dw_indicator_register is in R only, not a Stata command.
    bad["surface"]["stata"] = ["dw_indicator_register"]
    assert any("`dw_indicator_register`, which Stata does not export" in e for e in gt.surface_errors([bad]))
    missing = copy.deepcopy(ok)
    del missing["surface"]["python"]
    assert any("names no function for Python" in e for e in gt.surface_errors([missing]))
    stray = copy.deepcopy(ok)
    stray["surface"]["julia"] = ["x"]
    assert any("key 'julia'" in e for e in gt.surface_errors([stray]))


def test_an_empty_surface_needs_a_detail():
    assert any("needs a `surface_detail`" in e for e in gt.surface_errors([_case(surface=[])]))
    assert gt.surface_errors([_case(surface=[], surface_detail="an internal helper")]) == []


def test_an_old_name_is_refused_and_its_new_name_given():
    # aggregate_data_v2, the old name of dw_aggregate_data_v2, was removed in
    # v0.20.0 (#363): R keeps a stub that stops, Python does not export it.
    assert gt.renamed()["aggregate_data_v2"] == "dw_aggregate_data_v2"
    assert gt.renamed()["dw_regions"] == "dw_aggregate_groupings"
    c = _case(id="c1", surface=["aggregate_data_v2"])
    assert gt.surface_errors([c]) == [
        "case `c1`: `surface` names `aggregate_data_v2`, which was removed (conformance/removed_names.json); "
        "name `dw_aggregate_data_v2`."]


def test_a_table_row_counts_an_old_name_under_its_new_name():
    # canonical() still folds an old name into its new name's row.
    assert gt.canonical("aggregate_data_v2", {"aggregate_data_v2", "dw_aggregate_data_v2"}) == \
        "dw_aggregate_data_v2"
    c = _case(id="c1", surface=["dw_aggregate_data_v2"])
    n = copy.deepcopy(NOTES)
    sections, cells, _ = gt.coverage(n)
    text = gt.render_parity_functions(sections, cells, [c], set(n.get("extra_rows", {})))
    assert "| `dw_aggregate_data_v2` | `c1` | `c1` |" in text


def test_a_malformed_keyed_surface_is_reported_not_raised():
    errs = gt.surface_errors([_case(surface={"r": None, "python": ["dw_save"]})])
    assert any("must hold function names" in e for e in errs)


def test_a_surface_detail_must_be_text():
    errs = gt.surface_errors([_case(surface=[], surface_detail=1)])
    assert any("`surface_detail` must be text" in e for e in errs)


def test_a_cell_shows_gaps_next_to_the_cases_that_check_it():
    n = copy.deepcopy(NOTES)
    sections, cells, _ = gt.coverage(n)
    cs = [_case(id="c1", surface=["dw_save"]),                      # Stata is a gap
          _case(id="c4", languages=["r", "python", "stata"], gaps={}, surface=["dw_save"])]
    text = gt.render_parity_functions(sections, cells, cs, set(n.get("extra_rows", {})))
    assert "| `dw_save` | `c1`, `c4` | `c1`, `c4` | `c4`; gap: `c1` |" in text


def test_the_function_table_counts_cases_gaps_and_none():
    n = copy.deepcopy(NOTES)
    sections, cells, _ = gt.coverage(n)
    # A function Stata lacks, whatever the code holds today: the cell says so.
    cells["dw_stage"]["stata"] = "No: a note for this test"
    cs = [_case(id="c1", surface=["dw_save"]),
          _case(id="c2", surface={"r": ["dw_stage"], "python": ["dw_stage"]}),
          _case(id="c3", languages=["r"], gaps={"python": {"issue": "i", "reason": "r"},
                                                "stata": {"issue": "i", "reason": "r"}},
                surface=["dw_merge"])]
    text = gt.render_parity_functions(sections, cells, cs, set(n.get("extra_rows", {})))
    assert "| `dw_save` | `c1` | `c1` | gap: `c1` |" in text     # Stata has dw_save; c1 gaps it
    assert "| `dw_isid` | **none** | **none** | **none** |" in text  # all three have it; no case names it
    assert "| `dw_stage` | `c2` | `c2` | — |" in text           # the cell above: Stata lacks it
    assert "| `dw_merge` | `c3` | gap: `c3` | gap: `c3` |" in text  # Stata has dw_merge; c3 gaps it
    assert "Functions with at least one case: R 3 of" in text


def test_the_committed_cases_leave_no_function_without_a_case_or_a_gap():
    sections, cells, _ = gt.coverage(NOTES)
    assert gt.parity_none_cells(sections, cells, gt.cases(), set(NOTES.get("extra_rows", {}))) == []


def test_a_function_with_neither_a_case_nor_a_gap_is_found_and_a_gap_is_enough():
    n = copy.deepcopy(NOTES)
    sections, cells, _ = gt.coverage(n)
    cs = [_case(id="c1", surface=["dw_save"]),                      # R and Python run it; Stata is a gap
          _case(id="c2", languages=["r"], gaps={}, surface=["dw_isid"])]
    none = gt.parity_none_cells(sections, cells, cs, set(n.get("extra_rows", {})))
    assert ("dw_save", "r") not in none and ("dw_save", "python") not in none
    assert ("dw_save", "stata") not in none                         # the registered gap is enough
    assert ("dw_isid", "r") not in none
    assert ("dw_isid", "python") in none and ("dw_isid", "stata") in none


def test_a_none_cell_fails_the_build(monkeypatch):
    real = gt.cases()
    kept = [c for c in real if c["id"] not in ("reviewer_guard_refuses", "stop_codes", "defaults_files")]
    assert len(kept) == len(real) - 3
    monkeypatch.setattr(gt, "cases", lambda: kept)
    errors = gt.build()[1]
    assert any("`dw_require_no_api` has no parity case and no registered gap in" in e for e in errors)


def test_index_links_use_chapter_titles():
    sections, cells, _ = gt.coverage(NOTES)
    errors = []
    text = gt.render_index(sections, cells, NOTES, errors)
    assert errors == []
    assert "[The IO contract](../chapters/31-io.qmd)" in text
