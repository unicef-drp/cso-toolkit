"""dw_generate_markdown_report / dw_process_all_csv_files: the preamble, the
variable table, the sections, absent columns, the output folder, the
refusals, and one report per CSV.  Mirrors
r/tests/testthat/test-generate_markdown_report.R (QA revisit,
apis-aggregation-vendoring gaps 54-56).  The statistics' format, NA in
unique counts, the summary N and the SD of one value follow Python in
both languages since step 4, decision 11 (R's twins of those checks are
in test-generate_markdown_report-stats.R).
"""

from __future__ import annotations

import warnings
from pathlib import Path

import pytest

from cso_toolkit import dw_generate_markdown_report, dw_process_all_csv_files

CSV = "REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE\nAAA,2019,ED_1,10\nAAA,2020,ED_1,20\nBBB,2020,ED_2,30\n"
COLS = ("REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE")


def _report(d: Path, *cols, csv: str = CSV, name: str = "in.csv", output_path="same") -> list:
    f = d / name
    f.write_text(csv, encoding="utf-8")
    out = d if output_path == "same" else output_path
    dw_generate_markdown_report(f, *cols, output_path=out)
    where = Path(out) if out is not None else Path(".")
    return (where / name.replace(".csv", ".md")).read_text(encoding="utf-8").splitlines()


def test_preamble_counts_variable_names_and_types_and_the_three_sections(tmp_path):
    md = _report(tmp_path, *COLS)
    for line in ("- **Filename**: in.csv",
                 "- **Number of Observations**: 3",
                 "- **Number of Unique Country Names**: 2",
                 "- **Number of Unique Years**: 2",
                 "- **Number of Unique Indicators**: 2",
                 "- **Number of Variables in the Database**: 4"):
        assert line in md
    for p in ("| REF_AREA | String | 2 |", "| TIME_PERIOD | Numeric | 2 |",
              "| INDICATOR | String | 2 |", "| OBS_VALUE | Numeric | 3 |"):
        assert any(ln.startswith(p) for ln in md), p
    assert [ln for ln in md if ln.startswith("## ")] == [
        "## General Preamble", "## Variable Details Preamble", "## Summary by Country",
        "## Summary by Year", "## Summary by Indicator"]


def test_an_absent_country_year_or_indicator_column_gives_na_and_no_section(tmp_path):
    md = _report(tmp_path, "ISO3", "TIME_PERIOD", "IND", "OBS_VALUE")
    assert "- **Number of Unique Country Names**: N/A" in md
    assert "- **Number of Unique Indicators**: N/A" in md
    assert [ln for ln in md if ln.startswith("## Summary")] == ["## Summary by Year"]


def test_an_absent_value_column_warns_with_the_envelope_and_skips_the_summaries(tmp_path):
    with warnings.catch_warnings(record=True) as rec:
        warnings.simplefilter("always")
        md = _report(tmp_path, "REF_AREA", "TIME_PERIOD", "INDICATOR", "nope")
    msgs = [str(w.message) for w in rec]
    assert len(msgs) == 3
    assert all(m.startswith("[cso_toolkit.dw_generate_markdown_report] ") and "Fix:" in m for m in msgs)
    assert "Column 'nope' not found in data. Skipping summary statistics for 'REF_AREA'." in msgs[0]
    assert "the data have these columns: REF_AREA, TIME_PERIOD, INDICATOR, OBS_VALUE" in msgs[0]
    assert "- **Number of Observations**: 3" in md
    assert not any(ln.startswith("## Summary") for ln in md)


def test_default_working_folder_and_a_missing_output_folder_is_created(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    _report(tmp_path, *COLS, output_path=None)
    assert (tmp_path / "in.md").is_file()
    md = _report(tmp_path, *COLS, output_path=tmp_path / "new" / "sub")
    assert "- **Number of Observations**: 3" in md


def test_a_missing_unparseable_or_non_utf8_csv_is_refused_with_the_envelope(tmp_path):
    with pytest.raises(FileNotFoundError, match=r"^\[cso_toolkit\.dw_generate_markdown_report\] FILE_NOT_FOUND: Input CSV not found"):
        dw_generate_markdown_report(tmp_path / "absent.csv", *COLS, output_path=tmp_path)
    assert not (tmp_path / "absent.md").exists()
    bad = tmp_path / "bad.csv"
    bad.write_text('a,b\n1,2\n3,4,5,6\n', encoding="utf-8")
    with pytest.raises(RuntimeError, match=r"^\[cso_toolkit\.dw_generate_markdown_report\] Could not parse"):
        dw_generate_markdown_report(bad, *COLS, output_path=tmp_path)
    latin = tmp_path / "latin.csv"
    latin.write_bytes("REF_AREA,OBS_VALUE\nC\xf4te,1\n".encode("cp1252"))
    with pytest.raises(RuntimeError, match=r"^\[cso_toolkit\.dw_generate_markdown_report\] .*is not UTF-8"):
        dw_generate_markdown_report(latin, *COLS, output_path=tmp_path)


def test_process_all_csv_files_one_report_per_csv_in_the_folder_not_below(tmp_path):
    src, out = tmp_path / "src", tmp_path / "out"
    (src / "sub").mkdir(parents=True)
    out.mkdir()
    for f in ("a.csv", "b.csv", "a.csv.bak", "notes.txt", "sub/c.csv"):
        (src / f).write_text(CSV, encoding="utf-8")
    dw_process_all_csv_files(src, *COLS, output_path=out)
    assert sorted(p.name for p in out.iterdir()) == ["a.md", "b.md"]
    assert "- **Filename**: b.csv" in (out / "b.md").read_text(encoding="utf-8").splitlines()


def test_floating_point_noise_prints_as_zero(tmp_path):
    # Review of #318: a constant column's SD and a zero mean printed noise
    # (2.18e-15, 1.85e-17) that R printed differently; below 1e-9 of the
    # column's largest value it is 0, in both languages.
    csv = ("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE,K\n"
           "AAA,2019,ED_1,0.1,12.3\nAAA,2020,ED_1,0.2,12.3\nAAA,2021,ED_1,-0.3,12.3\n")
    md = _report(tmp_path, *COLS, csv=csv)
    assert "| K | Numeric | 1 | 12.30 | 0.00 | 12.30 | 12.30 |" in md
    assert "| OBS_VALUE | Numeric | 3 | 0.00 | 0.265 | -0.3 | 0.2 |" in md
    assert "| AAA | 3 | 0.00 | 0.265 | -0.3 | 0.2 |" in md


def test_an_infinite_value_prints_as_inf_and_minus_inf(tmp_path):
    # #320: R printed "Inf"; both now print Python's "inf" / "-inf".
    csv = ("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE\n"
           "AAA,2019,ED_1,1.5\nAAA,2020,ED_1,Inf\nBBB,2020,ED_1,-Inf\n")
    md = _report(tmp_path, *COLS, csv=csv)
    assert "| AAA | 2 | inf |  | 1.50 | inf |" in md
    assert "| BBB | 1 | -inf |  | -inf | -inf |" in md


def test_refresh_false_keeps_a_report_that_is_there(tmp_path, capsys):
    """For one file and for a folder (#615)."""
    for n in ("a", "b"):
        (tmp_path / f"{n}.csv").write_text("REF_AREA,OBS_VALUE\nAAA,1\n", encoding="utf-8")
    cols = ("REF_AREA", "Y", "I", "OBS_VALUE")
    a = tmp_path / "a.md"
    a.write_text("kept", encoding="utf-8")
    dw_generate_markdown_report(tmp_path / "a.csv", *cols, output_path=tmp_path, refresh=False)
    assert "`refresh` is False: kept the report" in capsys.readouterr().out
    dw_process_all_csv_files(tmp_path, *cols, output_path=tmp_path, refresh=False)
    assert a.read_text(encoding="utf-8") == "kept"
    assert (tmp_path / "b.md").is_file()                      # not there: written
    dw_generate_markdown_report(tmp_path / "a.csv", *cols, output_path=tmp_path)
    assert a.read_text(encoding="utf-8").splitlines()[:3] == [
        "# Descriptive Statistics Report", "", "> - **Produced by:** not recorded"]
    with pytest.raises(ValueError, match=r"dw_generate_markdown_report\] `refresh` must be"):
        dw_generate_markdown_report(tmp_path / "a.csv", *cols, output_path=tmp_path, refresh="no")
    with pytest.raises(ValueError, match=r"dw_process_all_csv_files\] `refresh` must be"):
        dw_process_all_csv_files(tmp_path, *cols, refresh=None)


def test_a_key_is_blank_when_missing_and_a_whole_number_has_no_decimals(tmp_path):
    (tmp_path / "k.csv").write_text("K,OBS_VALUE\n1,1\n2.5,2\n,3\n", encoding="utf-8")
    dw_generate_markdown_report(tmp_path / "k.csv", "K", "Y", "I", "OBS_VALUE", output_path=tmp_path)
    raw = (tmp_path / "k.md").read_bytes()
    assert b"\r" not in raw
    txt = raw.decode("utf-8").split("\n")
    for line in ("| 1 | 1 | 1.00 |  | 1.00 | 1.00 |", "| 2.5 | 1 | 2.00 |  | 2.00 | 2.00 |",
                 "|  | 1 | 3.00 |  | 3.00 | 3.00 |"):
        assert line in txt


def test_a_csv_with_no_rows_gives_a_report(tmp_path):
    (tmp_path / "e.csv").write_text("K,OBS_VALUE\n", encoding="utf-8")
    dw_generate_markdown_report(tmp_path / "e.csv", "K", "Y", "I", "OBS_VALUE", output_path=tmp_path)
    assert "- **Number of Observations**: 0" in (tmp_path / "e.md").read_text(encoding="utf-8")
