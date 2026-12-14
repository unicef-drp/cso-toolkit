"""The old names of renamed functions (#363) still work and warn once a session.

Each old name in ``_deprecation.RENAMED`` is exported, takes the same
arguments as its new name, warns once a session with the toolkit's envelope
(a FutureWarning) and then does what the new name does. Mirror:
r/tests/testthat/test-deprecated_names.R.
"""
from __future__ import annotations

import ast
import importlib
import inspect
import os
import warnings
from pathlib import Path

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _deprecation
from cso_toolkit._deprecation import RENAMED


@pytest.fixture(autouse=True)
def _fresh_session():
    saved = set(_deprecation._seen)
    _deprecation._seen.clear()
    yield
    _deprecation._seen.clear()
    _deprecation._seen.update(saved)


def test_the_table_lists_fourteen_old_names_each_with_an_exported_new_name():
    assert len(RENAMED) == 14
    for old, new in RENAMED.items():
        assert new in m.__all__ and callable(getattr(m, new)), new
        assert old in m.__all__, old


def test_all_lists_the_old_names_as_written_in_the_table():
    # __all__ is a literal list (the handbook generator parses it); it must
    # name exactly the table's old names.
    src = Path(m.__file__).read_text(encoding="utf-8")
    tree = ast.parse(src)
    names = next(ast.literal_eval(n.value) for n in tree.body if isinstance(n, ast.Assign)
                 and any(isinstance(t, ast.Name) and t.id == "__all__" for t in n.targets))
    old_in_all = [n for n in names if n in RENAMED]
    assert sorted(old_in_all) == sorted(RENAMED)
    assert len(names) == len(set(names))


@pytest.mark.parametrize("old, new", sorted(RENAMED.items()))
def test_an_old_name_takes_the_same_arguments(old, new):
    assert inspect.signature(getattr(m, old)) == inspect.signature(getattr(m, new))
    assert getattr(m, old).__name__ == old


@pytest.mark.parametrize("old, new", sorted(RENAMED.items()))
def test_each_old_names_warning_names_it_and_its_new_name(old, new):
    with warnings.catch_warnings(record=True) as w:
        warnings.simplefilter("always")
        _deprecation._deprecate_once(old, new)
        _deprecation._deprecate_once(old, new)
    assert len(w) == 1 and w[0].category is FutureWarning
    msg = str(w[0].message)
    assert msg.startswith(f"[cso_toolkit.{old}] {old}() is deprecated; use {new}()")
    assert f"Fix: rename the call to {new}()" in msg


def test_an_old_name_does_what_its_new_name_does():
    df = pd.DataFrame({"REF_AREA": ["A", "A", "B"], "TIME_PERIOD": [2016, 2021, 2019],
                       "OBS_VALUE": [1.0, 2.0, 3.0]})
    with warnings.catch_warnings(record=True) as w:
        warnings.simplefilter("always")
        old = m.apply_time_window(df, start_year=2018, end_year=2023)
        again = m.apply_time_window(df, start_year=2018, end_year=2023)
    new = m.dw_apply_time_window(df, start_year=2018, end_year=2023)
    pd.testing.assert_frame_equal(old, new)
    pd.testing.assert_frame_equal(again, new)
    assert [x.category for x in w] == [FutureWarning]  # once, not twice
    # points at the caller's line (paths compared as the OS does: drive-letter case)
    assert os.path.normcase(os.path.realpath(w[0].filename)) == os.path.normcase(os.path.realpath(__file__))


@pytest.mark.parametrize("old, new", sorted(RENAMED.items()))
def test_an_old_name_imports_from_the_module_of_its_new_name(old, new):
    # Up to v0.15.0 each old name was defined in its module, so a consumer
    # could write `from cso_toolkit.<module> import <old name>`.
    module = importlib.import_module(getattr(m, new).__module__)
    assert getattr(module, old) is getattr(m, old)


def test_from_import_of_an_old_name_runs_and_warns_once():
    from cso_toolkit.aggregate_data import apply_time_window, dw_apply_time_window
    df = pd.DataFrame({"REF_AREA": ["A", "A", "B"], "TIME_PERIOD": [2016, 2021, 2019],
                       "OBS_VALUE": [1.0, 2.0, 3.0]})
    with warnings.catch_warnings(record=True) as w:
        warnings.simplefilter("always")
        old = apply_time_window(df, start_year=2018, end_year=2023)
        m.apply_time_window(df, start_year=2018, end_year=2023)
    pd.testing.assert_frame_equal(old, dw_apply_time_window(df, start_year=2018, end_year=2023))
    assert [x.category for x in w] == [FutureWarning]  # the module and the package share one
