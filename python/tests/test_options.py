"""Run the options tables in conformance/fixtures/options/.

Each table row calls one function with one setting of its arguments and
states the result or the refusal; the format is in the table's own
``format`` block. R runs the same rows (r/tests/testthat/test-options.R), so
a row that passes here and fails there is a divergence between the languages.
tools/arg_coverage.py reports the arguments no row sets.
"""
from __future__ import annotations

import json
import math
import warnings

import pandas as pd
import pytest

import cso_toolkit
from cso_test_helpers import FIXTURES, fixture_path

TABLES = sorted((FIXTURES / "options").glob("*.json"))


def _rows() -> list:
    return [pytest.param(row, id=f"{table.stem}:{row['id']}")
            for table in TABLES
            for row in json.loads(table.read_text(encoding="utf-8"))["rows"]]


def _arg(value, data):
    if isinstance(value, dict) and set(value) == {"mask"}:
        return data[value["mask"]] == 1
    return value


def _same(have, want) -> bool:
    if want is None:
        return have is None or (isinstance(have, float) and math.isnan(have)) or pd.isna(have)
    if isinstance(want, (int, float)) and not isinstance(want, bool):
        try:
            h = float(have)
        except (TypeError, ValueError):
            return False
        return not math.isnan(h) and abs(h - want) <= 1e-9
    return str(have) == str(want)


def _check_table(out: pd.DataFrame, expect: dict) -> None:
    assert list(out.columns) == expect["columns"]
    keys = expect["keys"]
    compare = expect.get("compare", expect["columns"])
    assert len(out) == len(expect["rows"]), out
    have = {tuple(str(r[k]) for k in keys): r for _, r in out.iterrows()}
    assert len(have) == len(out), f"keys {keys} do not identify the rows"
    for want in expect["rows"]:
        want = dict(zip(compare, want))
        key = tuple(str(want[k]) for k in keys)
        assert key in have, f"no output row {key}; have {sorted(have)}"
        for col, w in want.items():
            assert _same(have[key][col], w), f"row {key}, {col}: have {have[key][col]!r}, want {w!r}"


@pytest.mark.parametrize("row", _rows())
def test_options_row(row):
    fn = getattr(cso_toolkit, row["fn"])
    pos = []
    data = None
    if row.get("data"):
        data = pd.read_csv(fixture_path(row["data"]))
        data = data.rename(columns=row.get("rename", {}))
        pos = [data]
    args = {k: _arg(v, data) for k, v in row["args"].items()}

    if "error" in row:
        with pytest.raises(Exception) as err:
            fn(*pos, **args)
        msg = err.value.args[0] if err.value.args else str(err.value)
        assert row["error"] in str(msg)
        return

    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        out = fn(*pos, **args)
    ours = [str(w.message) for w in caught if "[cso_toolkit." in str(w.message)]
    if "warning" in row:
        assert len(ours) == 1 and row["warning"] in ours[0], ours
    else:
        assert ours == []

    expect = row["expect"]
    if "value" in expect:
        assert out == expect["value"]
    else:
        _check_table(out, expect)


def test_every_table_names_known_functions_and_arguments():
    """A typo in a table (a function or argument name) must fail here, not
    turn into a row that tests nothing."""
    import inspect
    assert TABLES, "no options tables found"
    for table in TABLES:
        spec = json.loads(table.read_text(encoding="utf-8"))
        ids = [r["id"] for r in spec["rows"]]
        assert len(ids) == len(set(ids)), f"{table.name}: duplicate row ids"
        for row in spec["rows"]:
            params = inspect.signature(getattr(cso_toolkit, row["fn"])).parameters
            unknown = set(row["args"]) - set(params)
            assert not unknown, f"{table.name}:{row['id']}: unknown arguments {unknown}"
            assert ("error" in row) != ("expect" in row), f"{table.name}:{row['id']}: needs expect or error"
