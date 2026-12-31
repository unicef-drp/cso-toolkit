"""The old names of functions were removed in v0.20.0 (#363) and v0.21.0 (#307).

The package keeps none of them. Asking the package, or the module where an
old name lived up to v0.15.0, for one raises ``RemovedNameError`` (an
``ImportError``) with a message naming the function to call, the message
R's stubs stop with. Four old names are also names of the package's
modules: calling such a module raises the same error. The list consumers'
updates read is conformance/removed_names.json. Mirror:
r/tests/testthat/test-defunct_names.R.
"""
from __future__ import annotations

import importlib
import json
import types
from pathlib import Path

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit._deprecation import (RENAMED, RemovedNameError, RemovedNameModule,
                                      removed_message)

# The old names that are also the names of modules of the package.
MODULE_NAMES = {"aggregate_data", "create_sector_script", "generate_markdown_report",
                "test_scripts"}


def _message(old: str) -> str:
    new = RENAMED[old]
    if old == "dw_api_cached":   # another function, not the same one renamed
        return ("[cso_toolkit.dw_api_cached] dw_api_cached() was removed in v0.21.0; use dw_api_fetch().\n"
                "  Fix: call dw_api_fetch() with the same api and key: it reads the frozen copy, "
                "and in a reviewer session it never calls the API.")
    return (f"[cso_toolkit.{old}] {old}() was removed in v0.20.0; use {new}(), "
            f"the same function under its new name.\n"
            f"  Fix: rename the call to {new}().")


def test_the_table_lists_fifteen_old_names_each_with_an_exported_new_name():
    assert len(RENAMED) == 15
    for old, new in RENAMED.items():
        assert new in m.__all__ and callable(getattr(m, new)), new
        assert old not in m.__all__, old


def test_the_error_is_an_import_error_and_not_an_attribute_error():
    # An AttributeError would be replaced by Python's own "cannot import
    # name" in `from cso_toolkit import <old name>`.
    assert issubclass(RemovedNameError, ImportError)
    assert not issubclass(RemovedNameError, AttributeError)


@pytest.mark.parametrize("old", sorted(RENAMED))
def test_the_message_names_the_old_and_the_new_name(old):
    assert removed_message(old) == _message(old)


@pytest.mark.parametrize("old", sorted(set(RENAMED) - MODULE_NAMES))
def test_the_package_raises_for_an_old_name(old):
    assert old not in vars(m)
    with pytest.raises(RemovedNameError) as e:
        getattr(m, old)
    assert str(e.value) == _message(old)


@pytest.mark.parametrize("old", sorted(set(RENAMED) - MODULE_NAMES))
def test_from_import_of_an_old_name_raises_with_the_message(old):
    with pytest.raises(RemovedNameError) as e:
        exec(f"from cso_toolkit import {old}", {})
    assert str(e.value) == _message(old)


@pytest.mark.parametrize("old", sorted(RENAMED))
def test_the_module_of_the_new_name_raises_for_the_old_name(old):
    # Up to v0.15.0 each old name was defined in its module, so a consumer
    # could write `from cso_toolkit.<module> import <old name>`.
    module = importlib.import_module(getattr(m, RENAMED[old]).__module__)
    assert old not in vars(module)
    with pytest.raises(RemovedNameError) as e:
        exec(f"from {module.__name__} import {old}", {})
    assert str(e.value) == _message(old)


@pytest.mark.parametrize("old", sorted(MODULE_NAMES))
def test_a_module_named_like_an_old_name_raises_when_called(old):
    module = getattr(m, old)
    assert isinstance(module, types.ModuleType) and type(module) is RemovedNameModule
    assert module is importlib.import_module(f"cso_toolkit.{old}")
    with pytest.raises(RemovedNameError) as e:
        module(pd.DataFrame({"x": [1]}), value="x")
    assert str(e.value) == _message(old)
    # `from cso_toolkit import <name>` gives the module; calling it raises too.
    ns: dict = {}
    exec(f"from cso_toolkit import {old}", ns)
    with pytest.raises(RemovedNameError):
        ns[old]()


def test_the_modules_still_work_as_modules():
    import cso_toolkit.aggregate_data as agg
    assert agg.dw_aggregate_data is m.dw_aggregate_data
    from cso_toolkit.generate_markdown_report import dw_generate_markdown_report
    assert dw_generate_markdown_report is m.dw_generate_markdown_report


def test_other_missing_names_still_raise_attribute_error():
    assert not hasattr(m, "no_such_function")
    assert getattr(m, "no_such_function", None) is None
    with pytest.raises(ImportError, match="cannot import name"):
        exec("from cso_toolkit import no_such_function", {})


def test_the_table_follows_conformance_removed_names_json():
    path = Path(__file__).resolve().parents[2] / "conformance" / "removed_names.json"
    if not path.exists():
        pytest.skip("conformance/removed_names.json is not here")
    rows = json.loads(path.read_text(encoding="utf-8"))["removed"]
    py_rows = [r for r in rows if "python" in r["languages"]]
    assert {r["name"]: r["replacement"] for r in py_rows} == RENAMED
    assert {r["name"]: r["removed_in"] for r in py_rows if r["removed_in"] != "0.20.0"} == {"dw_api_cached": "0.21.0"}
    # R has one more, a name Python never had.
    assert sorted(r["name"] for r in rows if "python" not in r["languages"]) == ["dw_regions"]
