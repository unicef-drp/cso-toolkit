"""The gate for tools/arg_coverage.py: a function with an options table has no
forgotten argument.

Every argument of such a function, in R and in Python, is set by a table row
or named in the table's `not_in_table` block with a reason. A new argument
then needs a new row, as a new signature needs a new API-surface lock.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import arg_coverage  # noqa: E402


def test_tabled_functions_have_no_forgotten_argument():
    rows = arg_coverage.report()
    assert rows, "no options table found"
    loose = [f"{r['lang']} {r['fn']}({r['arg']}): {r['where']}"
             for r in rows if r["where"] not in ("table", "exempt")]
    assert loose == [], "arguments no options row sets:\n  " + "\n  ".join(loose)


def test_every_tabled_function_is_public_in_r_and_python():
    surface = json.loads(arg_coverage.SURFACE.read_text(encoding="utf-8"))
    for fn in arg_coverage.load_tables():
        assert fn in surface["r"] and fn in surface["python"], fn


def test_arg_names_reads_both_lock_formats():
    assert arg_coverage.arg_names(["data", 'by = "x"', "*", "global_=True"]) == ["data", "by", "global_"]


def test_aliases_fold_dw_names_with_the_same_arguments():
    fns = {"agg": ["a", "b = 1"], "dw_agg": ["a", "b = 1"], "dw_other": ["a"], "dw_odd": ["x"], "odd": ["y"]}
    assert arg_coverage.aliases(fns) == {"dw_agg": "agg"}


def test_unit_hits_finds_an_argument_set_in_a_call(tmp_path):
    f = tmp_path / "test-x.R"
    f.write_text("out <- agg(d,\n  value = 'v',\n  by = 'g')\nmethod == 'x'\n", encoding="utf-8")
    files = {"r": [f], "python": []}
    assert arg_coverage.unit_hits("r", ["agg"], "by", files) == ["test-x.R"]
    assert arg_coverage.unit_hits("r", ["agg"], "method", files) == []  # == is a comparison
    assert arg_coverage.unit_hits("r", ["my_agg"], "by", files) == []
