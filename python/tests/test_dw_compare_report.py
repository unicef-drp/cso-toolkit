"""dw_compare(report=True): the detailed report, with the units that differ by
level. Mirror of r/tests/testthat/test-dw_compare-report.R. The expected text
is a shared fixture, so the three languages are held to the same bytes."""
from __future__ import annotations

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_test_helpers import fixture_path

KEYS = ["REF_AREA", "INDICATOR", "TIME_PERIOD"]
FULL = dict(unit_col="REF_AREA", base_units=["AAA", "BBB", "CCC", "DDD"], group_col="INDICATOR",
            level_names=("countries", "aggregates"))


@pytest.fixture(autouse=True)
def plain(monkeypatch):
    for k, v in (("dw_mode", None), ("teamsWrkData", None), ("teamsWrkDataCanonical", None),
                 ("teamsRawDataCanonical", None), ("teamsFolderCanonical", None),
                 ("dw_z_available", False)):
        monkeypatch.setattr(_state, k, v, raising=False)


def read(name: str) -> pd.DataFrame:
    return pd.read_csv(fixture_path(name), dtype=str, keep_default_na=False)


def run(**kw):
    return m.dw_compare(read("compare_report_current.csv"), read("compare_report_reference.csv"),
                        by=KEYS, numeric_value_cols=["OBS_VALUE"], label="compare_report",
                        report=True, **kw)


def test_report_is_the_expected_bytes(tmp_path):
    r = run(write_report_to=tmp_path, **FULL)
    expected = fixture_path("expected", "compare_report.md").read_bytes()
    assert (tmp_path / "compare_report_compare.md").read_bytes() == expected
    assert ("\n".join(r["report"]["text"]) + "\n").encode("utf-8") == expected
    assert (tmp_path / "compare_report_by_unit.csv").exists()


def test_counts_add_up():
    r = run(**FULL)["report"]
    n = dict(zip(r["counts"]["rows"], r["counts"]["n"]))
    assert [n[k] for k in ("reference", "current", "same", "changed", "added", "removed")] == [16, 17, 5, 7, 5, 4]
    assert n["same"] + n["changed"] + n["removed"] == n["reference"]
    assert n["same"] + n["changed"] + n["added"] == n["current"]
    lv = r["levels"]
    assert lv["level"].tolist() == ["countries", "aggregates"]
    assert (lv["changed"].sum(), lv["added"].sum(), lv["removed"].sum()) == (7, 5, 4)
    assert lv["units_reference"].tolist() == [3, 3]
    assert lv["units_current"].tolist() == [4, 3]


def test_each_unit_that_differs():
    r = run(**FULL)["report"]
    c = r["cells"]

    def cell(u, s, g):
        return c[(c["unit"] == u) & (c["status"] == s) & (c["group"] == g)].iloc[0]

    assert cell("REG_TWO", "changed", "POP")["rows"] == 2
    assert cell("REG_TWO", "changed", "POP")["max_rel"] == pytest.approx(19)
    assert cell("REG_TWO", "changed", "POP")["median_rel"] == pytest.approx(9.525)
    assert cell("REG_ONE", "changed", "RATE")["median_rel"] == pytest.approx(0.04)
    assert pd.isna(cell("BBB", "changed", "RATE")["median_rel"])       # the reference is 0
    assert pd.isna(cell("CCC", "added", "POP")["median_rel"])
    assert r["units"]["unit"].tolist() == ["AAA", "BBB", "CCC", "DDD", "REG_NEW", "REG_OLD", "REG_ONE", "REG_TWO"]
    u = r["units"].set_index("unit")["level"]
    assert u["CCC"] == "countries" and u["REG_NEW"] == "aggregates"


def test_halfway_rounds_up_and_bands_keep_their_lower_limit():
    r = run(**FULL)["report"]
    assert "| REG_TWO | changed | 2 | 953% | 1,900% |" in r["text"]
    assert "| REG_ONE | changed | 3 | 4.00% | 10.0% |" in r["text"]
    b = dict(zip(r["bands"]["band"], r["bands"]["n"]))
    assert b["Under 0.01%"] == 1
    assert b["1% to 10%"] == 2
    assert b["10% and over"] == 2                                      # 10% itself is in this band
    assert b["Not measured (the reference is 0 or not a number)"] == 1


def test_without_unit_col():
    r = run()["report"]
    assert r["units"] is None and r["cells"] is None
    assert "## Counts" in r["text"]
    assert not [t for t in r["text"] if t.endswith("that differ") and not t.startswith("## Columns")]


def test_without_base_units_one_level():
    r = run(unit_col="REF_AREA")["report"]
    assert set(r["units"]["level"]) == {"units"}
    assert "## Levels" not in r["text"]
    assert "## Units that differ" in r["text"]


def test_no_difference():
    ref = read("compare_report_reference.csv")
    r = m.dw_compare(ref, ref, by=KEYS, numeric_value_cols=["OBS_VALUE"], report=True,
                     unit_col="REF_AREA")["report"]
    assert "No column differs." in r["text"]
    assert any(t.startswith("No row of the units differs") for t in r["text"])
    assert len(r["bands"]) == 0


def test_max_lines_cuts_a_table():
    r = run(max_lines=2, **FULL)["report"]
    assert "The first 2 of 6 lines." in r["text"]
    assert len(r["cells"]) == 11                                       # the result keeps every line


def test_bar_and_line_break_cannot_break_a_table():
    cur = pd.DataFrame({"K": ["a|b", "c\nd"], "V": ["1", "2"]})
    ref = pd.DataFrame({"K": ["a|b", "c\nd"], "V": ["1", "3"]})
    r = m.dw_compare(cur, ref, by=["K"], numeric_value_cols=["V"], report=True, unit_col="K")["report"]
    assert any("| c d | changed | 1 |" in t for t in r["text"])


def test_without_report_four_elements():
    r = m.dw_compare(read("compare_report_current.csv"), read("compare_report_reference.csv"), by=KEYS)
    assert list(r) == ["summary", "added", "removed", "changed"]


@pytest.mark.parametrize("kw", [
    dict(unit_col="OBS_VALUE"),                                        # not a key column
    dict(base_units=["AAA"]),                                          # no unit column
    dict(unit_col="REF_AREA", group_col="REF_AREA"),
    dict(unit_col="REF_AREA", level_names=("a", "a")),
    dict(unit_col="REF_AREA", max_lines=0),
    dict(unit_col="REF_AREA", base_units=[1, 2, 3]),
])
def test_settings_that_cannot_work_are_refused(kw):
    with pytest.raises(ValueError, match=r"\[cso_toolkit\.dw_compare\]"):
        run(**kw)


def test_unit_col_without_report_is_refused():
    with pytest.raises(ValueError, match="`report` is not `True`"):
        m.dw_compare(read("compare_report_current.csv"), read("compare_report_reference.csv"),
                     by=KEYS, unit_col="REF_AREA")
