"""The arguments renamed in v0.21.0 (#307, #615).

A call that uses an old name stops and gives the new one, before anything is
read or written. A reviewer session does not replace data. Mirror:
r/tests/testthat/test-renamed_args.R.
"""
from __future__ import annotations

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_toolkit._deprecation import RenamedArgumentError

OLD = [
    ("dw_api_fetch", "cache_key", "fetch_key", lambda: m.dw_api_fetch("csv", cache_key="k")),
    ("dw_api_fetch", "refresh", "overwrite", lambda: m.dw_api_fetch("csv", "k", refresh=True)),
    ("dw_pop", "cache_key", "fetch_key", lambda: m.dw_pop(cache_key="k")),
    ("dw_pop", "refresh", "overwrite", lambda: m.dw_pop(refresh=False)),
    ("dw_groupings", "refresh", "overwrite", lambda: m.dw_groupings(refresh=True)),
    ("dw_aggregate_groupings", "refresh_metadata", "overwrite",
     lambda: m.dw_aggregate_groupings(pd.DataFrame(), "v", refresh_metadata=True)),
    ("dw_download_raw", "replace", "overwrite", lambda: m.dw_download_raw("u", "p", replace=True)),
    ("dw_download_files", "replace", "overwrite", lambda: m.dw_download_files([], "s", replace=["k"])),
    ("dw_collaboration", "refresh", "reload", lambda: m.dw_collaboration(refresh=True)),
]


@pytest.mark.parametrize("fn, old, new, call", OLD, ids=[f"{x[0]}-{x[1]}" for x in OLD])
def test_an_old_argument_name_stops_with_the_new_one(fn, old, new, call):
    with pytest.raises(RenamedArgumentError) as e:
        call()
    assert str(e.value) == (f"[cso_toolkit.{fn}] ARGUMENT_RENAMED: `{old}` was renamed `{new}` in v0.21.0.\n"
                            f"  Fix: write `{new}=` in place of `{old}=`.")


def test_two_old_names_in_one_call_are_both_named():
    with pytest.raises(RenamedArgumentError, match="`cache_key` was renamed `fetch_key` and "
                                                   "`refresh` was renamed `overwrite` in v0.21.0"):
        m.dw_api_fetch("csv", cache_key="k", refresh=True)


@pytest.fixture
def reviewer(tmp_path, monkeypatch):
    for k, v in {"dw_mode": "reviewer", "dw_apis_allowed": False, "teamsRawData": str(tmp_path),
                 "teamsRawDataCanonical": str(tmp_path), "dw_url_allowlist": ["^file://"]}.items():
        monkeypatch.setattr(_state, k, v)
    (tmp_path / "_apis" / "csv").mkdir(parents=True)
    (tmp_path / "_apis" / "csv" / "k.csv").write_text("a\n1\n")


FILES = [{"key": "k", "url": "file:///x.csv.gz", "rel_path": "x.csv.gz"}]
REPLACE = {
    "dw_api_fetch": lambda: m.dw_api_fetch("csv", "k", overwrite=True),
    "dw_pop": lambda: m.dw_pop(overwrite=True),
    "dw_groupings": lambda: m.dw_groupings(overwrite=True),
    "dw_aggregate_groupings": lambda: m.dw_aggregate_groupings(pd.DataFrame(), "v", overwrite=True),
    "dw_download_raw": lambda: m.dw_download_raw("file:///x.csv.gz", "x.csv.gz", overwrite=True),
    "dw_download_files": lambda: m.dw_download_files(FILES, "s", overwrite=["k"]),
}


@pytest.mark.parametrize("fn", sorted(REPLACE))
def test_a_reviewer_session_does_not_replace_data(reviewer, fn):
    with pytest.raises(PermissionError, match="A reviewer session does not replace") as e:
        REPLACE[fn]()
    assert str(e.value).startswith(f"[cso_toolkit.{fn}] ") and "\n  Fix: " in str(e.value)


def test_without_overwrite_a_reviewer_reads_the_frozen_copy(reviewer):
    assert len(m.dw_api_fetch("csv", "k")) == 1
