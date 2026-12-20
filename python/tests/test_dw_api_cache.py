"""dw_api_fetch's cache reads, refusals and provenance; dw_api_cached.

Mirrors r/tests/testthat/test-dw_api-cache.R and test-dw_api-redact.R
(QA revisit, apis-aggregation-vendoring gaps 1, 2, 4-7, 42, 43, 45, 47,
72).  The fetcher is stubbed: nothing goes to the network.
"""

from __future__ import annotations

import json
import re
import warnings

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_toolkit import dw_api
from cso_test_helpers import assert_envelope


def _set_state(monkeypatch, **values) -> None:
    for key, value in values.items():
        monkeypatch.setattr(_state, key, value, raising=False)


def _no_fetch(**kwargs):
    raise AssertionError("the fetcher was called")


def _stub(monkeypatch, fetcher) -> None:
    monkeypatch.setitem(dw_api._DISPATCH, "csv", fetcher)


def _fetch(*args, **kw):
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", DeprecationWarning)
        return m.dw_api_fetch(*args, **kw)


@pytest.fixture
def roots(tmp_path, monkeypatch):
    """A reviewer session: sandbox and canonical roots are different
    folders, and only the canonical one holds the cache."""
    sandbox, canon = tmp_path / "sandbox", tmp_path / "canon"
    sandbox.mkdir()
    (canon / "_apis" / "csv").mkdir(parents=True)
    (canon / "_apis" / "csv" / "k.csv").write_text("a,b\n1,x\n2,y\n", encoding="utf-8")
    _set_state(monkeypatch, teamsRawData=str(sandbox), teamsRawDataCanonical=str(canon),
               dw_mode="reviewer", dw_apis_allowed=False)
    return {"sandbox": sandbox, "canon": canon}


@pytest.fixture
def producer(tmp_path, monkeypatch):
    raw = tmp_path / "raw"
    raw.mkdir()
    _set_state(monkeypatch, teamsRawData=str(raw), teamsRawDataCanonical=str(raw),
               teamsWrkDataCanonical=str(raw), teamsFolderCanonical=None,
               dw_mode="producer", dw_apis_allowed=True,
               dw_z_available=False, dwZDrive=None)
    return raw


def _envelope(exc, tag="dw_api"):
    return assert_envelope(exc, tag)


# dw_api_fetch: reads, refusals ---------------------------------------------

def test_reads_the_canonical_cache_when_the_sandbox_has_none(roots, monkeypatch):
    _stub(monkeypatch, _no_fetch)
    out = _fetch("csv", cache_key="k", url="x.csv")
    assert out["a"].tolist() == [1, 2]
    assert not (roots["sandbox"] / "_apis").exists()   # nothing written


def test_reads_the_sandbox_cache_before_the_canonical_one(roots, monkeypatch):
    # Producer mode: in reviewer mode dw_use reads the canonical copy first.
    _set_state(monkeypatch, dw_mode="producer", dw_apis_allowed=True)
    (roots["sandbox"] / "_apis" / "csv").mkdir(parents=True)
    (roots["sandbox"] / "_apis" / "csv" / "k.csv").write_text("a,b\n9,z\n", encoding="utf-8")
    _stub(monkeypatch, _no_fetch)
    assert _fetch("csv", cache_key="k", url="x.csv")["a"].tolist() == [9]


def test_reviewer_without_a_cache_is_refused_with_the_message(roots, monkeypatch):
    _stub(monkeypatch, _no_fetch)
    with pytest.raises(PermissionError) as err:
        _fetch("csv", cache_key="other", url="x.csv")
    _envelope(err.value)
    assert "Reviewer mode forbids live API calls" in str(err.value)
    assert "cache missing at" in str(err.value)
    assert "dw_api_fetch('csv', cache_key='other')" in str(err.value)


@pytest.mark.parametrize("unset", ["teamsRawData", "teamsRawDataCanonical"])
def test_an_unset_root_is_refused(roots, monkeypatch, unset):
    _set_state(monkeypatch, **{unset: None})
    with pytest.raises(ValueError, match=f"{unset} is not set") as err:
        _fetch("csv", cache_key="k", url="x.csv")
    _envelope(err.value)


def test_an_unsupported_api_is_refused(producer):
    with pytest.raises(ValueError, match="Unsupported api 'bogus'") as err:
        _fetch("bogus", cache_key="x")
    _envelope(err.value, "dw_api_fetch")
    assert not (producer / "_apis").exists()


@pytest.mark.parametrize("exc", [TypeError("bad kwarg"), KeyError("records")])
def test_a_fetcher_typeerror_or_keyerror_is_a_runtimeerror(producer, monkeypatch, exc):
    def broken(**kwargs):
        raise exc
    _stub(monkeypatch, broken)
    with pytest.raises(RuntimeError, match=type(exc).__name__) as err:
        _fetch("csv", cache_key="k", url="x.csv")
    _envelope(err.value, "dw_api_fetch")
    assert isinstance(err.value.__cause__, type(exc))
    assert not (producer / "_apis" / "csv" / "k.csv").exists()


def test_reg_472_a_fetcher_error_message_redacts_credentials(producer, monkeypatch):
    def broken(**kwargs):
        raise KeyError("records")
    _stub(monkeypatch, broken)
    with pytest.raises(RuntimeError) as err:
        _fetch("csv", cache_key="k", url="https://example.org/x.csv",
               token="s3cret-token",
               headers={"Authorization": "Bearer s3cret-bearer"},
               params={"api_key": "s3cret-key", "q": "kept"})
    msg = str(err.value)
    assert "s3cret" not in msg
    assert "'token': '<redacted>'" in msg
    assert "'q': 'kept'" in msg
    assert "https://example.org/x.csv" in msg


# dw_api_fetch: provenance --------------------------------------------------

def _meta(path):
    with open(f"{path}.provenance.json", encoding="utf-8") as f:
        return json.load(f)["metadata"]


def test_credentials_are_redacted_in_the_provenance(producer, monkeypatch):
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1, 2]}))
    _fetch("csv", cache_key="k", url="https://example.org/x.csv",
           token="s3cret-token",
           headers={"Authorization": "Bearer s3cret-bearer"},
           params={"api_key": "s3cret-key", "q": "kept"})
    sidecar = producer / "_apis" / "csv" / "k.csv.provenance.json"
    assert "s3cret" not in sidecar.read_text(encoding="utf-8")
    args = _meta(producer / "_apis" / "csv" / "k.csv")["fetch_args"]
    assert args["token"] == "<redacted>"
    assert args["headers"] == "<redacted>"
    assert args["params"] == {"api_key": "<redacted>", "q": "kept"}
    assert args["url"] == "https://example.org/x.csv"


def test_provenance_holds_metadata_refresh_flag_and_the_ext_given(producer, monkeypatch):
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1, 2]}))
    _fetch("csv", cache_key="k", url="x.csv", ext="tsv", metadata={"note": "from the test"})
    f = producer / "_apis" / "csv" / "k.tsv"
    assert f.exists() and not (producer / "_apis" / "csv" / "k.csv").exists()
    meta = _meta(f)
    assert meta["note"] == "from the test"
    assert meta["api"] == "csv" and meta["cache_key"] == "k"
    assert meta["refresh_flag"] is False


# Step 4, decision 4 (docs/qa-audit-2026-12-05/decisions.md): a metadata=
# key the toolkit sets itself keeps the toolkit's value, with a warning in
# the envelope, as in R (test-dw_api-metadata.R). The caller's value won.
def test_a_metadata_key_the_toolkit_sets_keeps_the_toolkit_value(producer, monkeypatch):
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1, 2]}))
    with pytest.warns(UserWarning) as rec:
        _fetch("csv", cache_key="k", url="x.csv",
               metadata={"api": "mine", "note": "kept", "cache_key": "mine",
                         "refresh_flag": "mine"})
    hits = [str(w.message) for w in rec if "metadata" in str(w.message)]
    assert len(hits) == 1, [str(w.message) for w in rec]
    assert hits[0].startswith("[cso_toolkit.dw_api_fetch] ") and "Fix:" in hits[0]
    assert "api, cache_key, refresh_flag" in hits[0]
    meta = _meta(producer / "_apis" / "csv" / "k.csv")
    assert meta["api"] == "csv" and meta["cache_key"] == "k"
    assert meta["refresh_flag"] is False and meta["note"] == "kept"


def test_previous_fetch_is_reserved_and_no_clash_means_no_warning(producer, monkeypatch):
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1, 2]}))
    with pytest.warns(UserWarning, match="previous_fetch"):
        _fetch("csv", cache_key="k", url="x.csv", metadata={"previous_fetch": "mine"})
    assert "previous_fetch" not in _meta(producer / "_apis" / "csv" / "k.csv")

    with warnings.catch_warnings():
        warnings.simplefilter("error", UserWarning)
        _fetch("csv", cache_key="k2", url="x.csv", metadata={"note": "kept", "source": "test"})
    meta = _meta(producer / "_apis" / "csv" / "k2.csv")
    assert meta["note"] == "kept" and meta["source"] == "test"
    assert re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\+0000", meta["fetched_at"])


# #320: an entry without a name (a list, or an empty key) has no key to
# record under; it is left out with a warning, as in R, where an all-unnamed
# list vanished without one. Python stopped with an AttributeError on a list.
def test_metadata_entries_without_a_name_are_left_out_with_a_warning(producer, monkeypatch):
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1, 2]}))
    with pytest.warns(UserWarning) as rec:
        _fetch("csv", cache_key="k", url="x.csv", metadata=["a", "b"])
    hits = [str(w.message) for w in rec if "without a name" in str(w.message)]
    assert len(hits) == 1
    assert hits[0].startswith("[cso_toolkit.dw_api_fetch] ") and "2 entries" in hits[0]
    assert _meta(producer / "_apis" / "csv" / "k.csv")["api"] == "csv"

    with pytest.warns(UserWarning) as rec:
        _fetch("csv", cache_key="k2", url="x.csv", metadata={"note": "kept", "": "loose"})
    hits = [str(w.message) for w in rec if "without a name" in str(w.message)]
    assert len(hits) == 1 and "1 entry" in hits[0]
    meta = _meta(producer / "_apis" / "csv" / "k2.csv")
    assert meta["note"] == "kept" and "" not in meta


def test_both_metadata_warnings_indent_fix_by_two_spaces(producer, monkeypatch):
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1]}))
    with pytest.warns(UserWarning) as rec:
        _fetch("csv", cache_key="k", url="x.csv", metadata={"api": "mine", "": "loose"})
    hits = [str(w.message) for w in rec if "metadata" in str(w.message)]
    assert len(hits) == 2
    assert all("\n  Fix: " in h for h in hits)


def test_refresh_flag_is_true_after_a_refresh(producer, monkeypatch):
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1]}))
    _fetch("csv", cache_key="k", url="x.csv")
    _fetch("csv", cache_key="k", url="x.csv", refresh=True)
    assert _meta(producer / "_apis" / "csv" / "k.csv")["refresh_flag"] is True


def test_takeover_is_forwarded_to_dw_save(producer, monkeypatch):
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1]}))
    seen = []
    monkeypatch.setattr(dw_api, "dw_save",
                        lambda x, path, **kw: seen.append(kw.get("takeover")))
    _fetch("csv", cache_key="k1", url="x.csv", takeover=True)
    _fetch("csv", cache_key="k2", url="x.csv")
    assert seen == [True, False]


# dw_api_cached -------------------------------------------------------------

def test_cached_reads_the_canonical_cache_in_reviewer_mode(roots):
    assert m.dw_api_cached("csv", "k")["b"].tolist() == ["x", "y"]


def test_cached_missing_cache_is_refused(roots):
    with pytest.raises(FileNotFoundError, match="No cache at") as err:
        m.dw_api_cached("csv", "nope")
    _envelope(err.value, "dw_api_cached")


def test_cached_wrong_ext_is_refused_and_names_the_path(roots):
    with pytest.raises(FileNotFoundError) as err:
        m.dw_api_cached("csv", "k", ext="rds")
    _envelope(err.value, "dw_api_cached")
    assert "k.rds" in str(err.value) and "`ext` mismatch" in str(err.value)


def test_cached_unset_root_is_refused(roots, monkeypatch):
    _set_state(monkeypatch, teamsRawDataCanonical=None)
    with pytest.raises(ValueError, match="teamsRawDataCanonical is not set") as err:
        m.dw_api_cached("csv", "k")
    _envelope(err.value)


# dw_api_inventory ----------------------------------------------------------

def test_inventory_columns_and_the_written_at_fallback(tmp_path, monkeypatch):
    wb = tmp_path / "_apis" / "wb"
    wb.mkdir(parents=True)
    (wb / "gdp.csv").write_text("a\n4\n", encoding="utf-8")
    (wb / "gdp.csv.provenance.json").write_text(
        '{"written_at": "2026-02-03T04:05:06+0000"}', encoding="utf-8")
    _set_state(monkeypatch, teamsRawDataCanonical=str(tmp_path))
    inv = m.dw_api_inventory()
    assert list(inv.columns) == ["api", "cache_key", "ext", "size_bytes", "mtime", "fetched_at"]
    assert inv["fetched_at"].tolist() == ["2026-02-03T04:05:06+0000"]


def test_inventory_unknown_api_or_unset_root_is_empty(tmp_path, monkeypatch):
    (tmp_path / "_apis" / "wb").mkdir(parents=True)
    (tmp_path / "_apis" / "wb" / "pop.csv").write_text("a\n1\n", encoding="utf-8")
    _set_state(monkeypatch, teamsRawDataCanonical=str(tmp_path))
    assert len(m.dw_api_inventory()) == 1
    assert m.dw_api_inventory("nope").empty
    _set_state(monkeypatch, teamsRawDataCanonical=None)
    assert m.dw_api_inventory().empty


@pytest.mark.parametrize("key", ["api", "cache_key", "fetched_at", "elapsed_secs",
                                 "refresh_flag", "fetch_args", "previous_fetch"])
def test_every_reserved_key_keeps_the_toolkit_value(producer, monkeypatch, key):
    # Review of #312: the tests above name four of the seven. The list is
    # spelled out here, not read from _RESERVED_METADATA_KEYS, so dropping a
    # key from the module fails.
    _stub(monkeypatch, lambda **kw: pd.DataFrame({"a": [1, 2]}))
    with pytest.warns(UserWarning) as rec:
        _fetch("csv", cache_key="k", url="x.csv", metadata={key: "mine"})
    hits = [str(w.message) for w in rec if "metadata" in str(w.message)]
    assert len(hits) == 1 and key in hits[0], hits
    assert _meta(producer / "_apis" / "csv" / "k.csv").get(key) != "mine"
