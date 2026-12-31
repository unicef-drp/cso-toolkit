"""dw_test_scripts: the output frame, every built-in rule, what is not flagged,
cso-allow, the ignore lists, recursion, error_on_violation and custom rules.
Mirrors r/tests/testthat/test-test_scripts.R (QA revisit,
apis-aggregation-vendoring gaps 11-13, 64, 66).  The look-alike calls and
the rule-instance form are in test_test_scripts_boundary.py and
test_test_scripts_custom_rules.py.
"""

from __future__ import annotations

from pathlib import Path

import pytest

import cso_toolkit as m
from cso_toolkit.test_scripts import _BUILTIN_RULES

COLUMNS = ["file", "line", "rule", "family", "message", "suggest", "snippet"]

# One line per built-in rule; each must raise that rule and no other.
RULE_LINES = {
    "io-read-csv": "df = pd.read_csv(p)",
    "io-to-csv": "df.to_csv(p)",
    "io-read-excel": "df = pd.read_excel(p)",
    "io-to-excel": "df.to_excel(p)",
    "io-read-stata": "df = pd.read_stata(p)",
    "io-to-stata": "df.to_stata(p)",
    "io-read-parquet": "df = pd.read_parquet(p)",
    "io-to-parquet": "df.to_parquet(p)",
    "io-read-other": "df = pd.read_json(p)",
    "io-to-other": "df.to_pickle(p)",
    "io-pickle": "pickle.dump(x, fh)",
    "io-json": "json.dump(x, fh)",
    "io-yaml": "x = yaml.safe_load(fh)",
    "io-open": 'fh = open(p, "w")',
    "api-requests": "r = requests.get(u)",
    "api-httpx": "r = httpx.get(u)",
    "api-urllib": "r = urllib.request.urlopen(u)",
    "api-sdmx": 'c = sdmx.Client("ECB")',
    "api-wbgapi": "d = wbgapi.data.DataFrame(i)",
    "api-wbdata": "d = wbdata.get_dataframe(i)",
    "api-urlretrieve": "urllib.request.urlretrieve(u, p)",
    "api-mode": 'state.dw_mode = "producer"',
}


def _dir(root: Path, files: dict) -> Path:
    for rel, lines in files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text("\n".join([lines] if isinstance(lines, str) else lines) + "\n",
                     encoding="utf-8")
    return root


def _audit(path, **kw):
    return m.dw_test_scripts(str(path), verbose=False, **kw)


def test_a_clean_folder_gives_an_empty_frame_with_the_seven_columns(tmp_path):
    out = _audit(_dir(tmp_path, {"clean.py": "x = dw_use(name='x.csv')"}))
    assert list(out.columns) == COLUMNS and len(out) == 0


def test_every_built_in_rule_fires_on_its_own_call_and_no_other_rule_does(tmp_path):
    assert set(RULE_LINES) == {r.id for r in _BUILTIN_RULES}
    d = _dir(tmp_path, {"all.py": list(RULE_LINES.values())})
    out = _audit(d)
    assert list(out.columns) == COLUMNS
    assert out["rule"].tolist() == list(RULE_LINES)
    assert out["line"].tolist() == list(range(1, len(RULE_LINES) + 1))
    assert out["family"].tolist() == [k.split("-")[0] for k in RULE_LINES]
    assert out["snippet"].tolist() == list(RULE_LINES.values())
    assert set(out["file"]) == {str(d / "all.py")}


def test_lookalikes_string_literals_and_comments_are_not_flagged(tmp_path):
    out = _audit(_dir(tmp_path, {"s.py": [
        "x = my_read_csv(p)",
        "x = pl.read_csv(p)",
        "msg = 'do not call pd.read_csv( here'",
        "# x = pd.read_csv(p)",
        "x = 1  # pd.read_csv(p)",
    ]}))
    assert len(out) == 0


def test_cso_allow_takes_several_ids_silences_only_those_and_ignores_a_reason(tmp_path):
    out = _audit(_dir(tmp_path, {"s.py": [
        "x = yaml.safe_load(fh); y = pd.read_csv(q)  # cso-allow: io-yaml, io-read-csv",
        "x = yaml.safe_load(fh); y = pd.read_csv(q)  # cso-allow: io-yaml",
        "x = yaml.safe_load(fh)  # cso-allow: io-yaml -- the profile config",
    ]}))
    assert out["line"].tolist() == [2]
    assert out["rule"].tolist() == ["io-read-csv"]


def test_ignored_files_and_folders_are_skipped_a_project_under_one_is_still_read(tmp_path):
    out = _audit(_dir(tmp_path / "a", {"node_modules/skip.py": "pd.read_csv(p)",
                                       "dw_io.py": "pd.read_csv(p)"}))
    assert len(out) == 0
    # The ignore list applies below the scanned folder, not to the folders above it.
    d = _dir(tmp_path / "b", {"env/project/bad.py": "pd.read_csv(p)"})
    assert _audit(d / "env" / "project")["rule"].tolist() == ["io-read-csv"]


def test_recursive_false_reads_only_the_top_folder_a_file_path_reads_that_file(tmp_path):
    d = _dir(tmp_path, {"top.py": "pd.read_csv(p)", "sub/deep.py": "pd.read_csv(p)",
                        "x.txt": "pd.read_csv(p)"})
    assert [Path(f).name for f in _audit(d, recursive=False)["file"]] == ["top.py"]
    assert sorted(Path(f).name for f in _audit(d)["file"]) == ["deep.py", "top.py"]
    assert _audit(d / "sub" / "deep.py")["file"].tolist() == [str(d / "sub" / "deep.py")]


def test_error_on_violation_names_the_files_with_the_envelope(tmp_path):
    d = _dir(tmp_path, {"bad.py": "pd.read_csv(p)"})
    with pytest.raises(RuntimeError, match=r"^\[cso_toolkit\.dw_test_scripts\] Contract audit failed: "
                                           r"1 io/api violation\(s\) across 1 file\(s\)") as err:
        _audit(d, error_on_violation=True)
    assert "bad.py" in str(err.value)


def test_a_missing_path_is_refused_with_the_envelope(tmp_path):
    with pytest.raises(FileNotFoundError, match=r"^\[cso_toolkit\.dw_test_scripts\] Path not found"):
        _audit(tmp_path / "nope")


def test_a_custom_rule_lacking_keys_names_them(tmp_path):
    rule = {"id": "no-breakpoint", "family": "io", "message": "breakpoint() left in."}
    d = _dir(tmp_path, {"s.py": "breakpoint()"})
    with pytest.raises(ValueError, match=r"^\[cso_toolkit\.dw_test_scripts\] A custom rule lacks pattern, suggest"):
        _audit(d, custom_rules=[rule])


# ---- More raw calls, and the three languages alike (#570) ----

def _rules(root: Path, lines: list) -> list:
    out = _audit(_dir(root, {"s.py": lines}))
    return [" ".join(out["rule"][out["line"] == i]) for i in range(1, len(lines) + 1)]


def test_the_other_pandas_readers_and_writers_are_flagged(tmp_path):
    reads = ["read_table", "read_fwf", "read_json", "read_pickle", "read_feather", "read_orc", "read_hdf",
             "read_xml", "read_html", "read_sas", "read_spss"]
    assert _rules(tmp_path / "r", [f"x = pd.{r}(p)" for r in reads] + ["x = read_json(p)"]) \
        == ["io-read-other"] * (len(reads) + 1)
    writes = ["x.to_json(p)", "x.to_json(path_or_buf=p)", "x.to_pickle(p)", "x.to_feather(p)", "x.to_hdf(p, k)",
              "x.to_orc(p)", 'x.to_html("a.html")', "x.to_xml(p)", "x.to_json("]
    assert _rules(tmp_path / "w", writes) == ["io-to-other"] * len(writes)
    # With no path they return text; the others are other functions.
    fine = ["s = x.to_json()", 's = x.to_json(orient="records")', "s = x.to_html(index=False)", "s = x.to_xml( )",
            "x = pl.read_json(p)", "x = my_read_json(p)", "x.to_dict()"]
    assert _rules(tmp_path / "f", fine) == [""] * len(fine)


def test_io_open_starts_at_a_name_boundary(tmp_path):
    assert _rules(tmp_path, ['f = gzip.open(p, "rb")', 'f = path.open("w", "x")', 'f = io.open(p, "w")',
                             'f = builtins.open(p, "w")']) == ["", "", "io-open", "io-open"]


def test_a_script_that_sets_the_mode_or_switches_live_calls_on_is_flagged(tmp_path):
    bad = ['dw_mode = "producer"', 'state.dw_mode = "producer"', 'cso_toolkit.state.dw_mode = m',
           'configure(dw_mode="producer")', 'm.state.configure(teamsWrkData=w, dw_mode="producer")',
           "dw_apis_allowed = True", "state.configure(dw_apis_allowed=flag)", "    dw_apis_allowed=True,"]
    assert _rules(tmp_path / "bad", bad) == ["api-mode"] * len(bad)
    fine = ['dw_mode = "reviewer"', "state.configure(x='a', dw_mode='reviewer')", 's = "configure(dw_mode=1)"',
            "dw_apis_allowed = False", "state.configure(dw_apis_allowed=False)", 'if dw_mode == "producer":',
            "x = dw_mode", 'msg = "dw_mode = producer"', "my_dw_mode = 1", 'f(dw_mode="x")',
            'dw_mode = "producer"  # cso-allow: api-mode']
    assert _rules(tmp_path / "fine", fine) == [""] * len(fine)
    d = _dir(tmp_path / "p", {"profile_repo.py": 'dw_mode = "producer"'})     # a profile sets them
    assert len(_audit(d)) == 0


def test_cso_allow_counts_in_a_comment_not_in_a_string(tmp_path):
    assert _rules(tmp_path, ['s = "# cso-allow: io-read-csv"; pd.read_csv(p)',
                             'pd.read_csv("a#b")  # cso-allow: io-read-csv',
                             's = "# cso-allow: io-read-csv"; pd.read_csv(p)  # cso-allow: io-read-csv']) \
        == ["io-read-csv", "", ""]


def test_hidden_files_and_folders_are_not_read(tmp_path):
    hit = "pd.read_csv(p)"
    d = _dir(tmp_path / ".above", {".b.py": hit, ".h/a.py": hit, "sub/.h/a.py": hit, "a.py": "x = 1"})
    assert len(_audit(d)) == 0
    assert _audit(d / ".b.py")["rule"].tolist() == ["io-read-csv"]     # named: read


def test_the_failure_counts_io_and_api_violations_only(tmp_path):
    style = [{"id": "style-print", "family": "style", "pattern": r"\bprint\s*\(",
              "message": "print() left in.", "suggest": "Remove it."}]
    d = _dir(tmp_path, {"bad.py": ["pd.read_csv(p)", "print(x)"], "loud.py": "print(x)"})
    with pytest.raises(RuntimeError, match=r"failed: 1 io/api violation\(s\) across 1 file\(s\)") as err:
        _audit(d, custom_rules=style, error_on_violation=True)
    assert "loud.py" not in str(err.value)
