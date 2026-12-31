"""An overwrite keeps the frozen copy it replaces, and ``fetched_at`` reads it
again (#601).  Mirrors r/tests/testthat/test-dw_api-kept.R.  The HTTP layer is
a stand-in: nothing goes to the network.
"""

from __future__ import annotations

import datetime as dt
import json
import shutil
import types
from pathlib import Path

import pandas as pd
import pytest

from cso_toolkit import DwError, _state, dw_api, dw_api_fetch, dw_api_inventory, dw_io, dw_warnings

T = [f"2026-12-0{i}T05:31:00Z" for i in range(1, 7)]


@pytest.fixture
def roots(tmp_path, monkeypatch):
    r = types.SimpleNamespace(sandbox=tmp_path / "sandbox", canon=tmp_path / "canon", z=tmp_path / "z",
                              calls=0, body="id,v\na,1\n", now=T[0])
    for d in (r.sandbox, r.canon, r.z):
        d.mkdir()
    for k, v in {"teamsRawData": str(r.sandbox), "teamsRawDataCanonical": str(r.canon), "teamsWrkData": None,
                 "teamsWrkDataCanonical": None, "teamsFolderCanonical": None, "dw_mode": "producer",
                 "dw_apis_allowed": True, "dw_z_available": None, "dwZDrive": None}.items():
        monkeypatch.setattr(_state, k, v, raising=False)

    def call(method, url, **kw):
        r.calls += 1
        return types.SimpleNamespace(content=r.body.encode("utf-8"), headers={}, url=url)

    monkeypatch.setattr(dw_api, "_http_call", call)
    monkeypatch.setattr(dw_api, "_now_iso", lambda: r.now)
    monkeypatch.setenv("CSO_USER_ID", "ana")
    dw_warnings(clear=True)
    return r


def fetch(r, i, v, **kw):
    """Fetch number i, which brings the value v."""
    r.now, r.body = T[i], f"id,v\na,{v}\n"
    return dw_api_fetch("csv", "k", url="https://x.org/a.csv", overwrite=i > 0, **kw)


def files(root, sub="_superseded"):
    d = Path(root) / "_apis" / "csv" / sub
    return sorted(p.name for p in d.iterdir() if p.is_file()) if d.is_dir() else []


def meta(root):
    return json.loads((Path(root) / "_apis" / "csv" / "k.csv.provenance.json").read_text(encoding="utf-8"))["metadata"]


def codes():
    return dw_warnings()["code"].tolist()


def value(**kw):
    return dw_api_fetch("csv", "k", **kw)["v"].tolist()


def test_an_overwrite_keeps_the_copy_and_its_record_in_every_place(roots):
    fetch(roots, 0, 1)
    old = (roots.canon / "_apis" / "csv" / "k.csv").read_bytes()
    sha = dw_io._sha256_file(str(roots.canon / "_apis" / "csv" / "k.csv"))
    assert files(roots.sandbox) == []
    assert fetch(roots, 1, 2)["v"].tolist() == [2]
    name = f"k__20261201T053100Z__{sha[:8]}.csv"
    for root in (roots.sandbox, roots.canon):
        assert files(root) == [name, f"{name}.provenance.json"]
        assert (root / "_apis" / "csv" / "_superseded" / name).read_bytes() == old
    assert meta(roots.canon)["previous_fetch"] == {
        "sha256": sha, "user": "ana", "fetched_at": T[0], "kept_as": f"_superseded/{name}"}
    assert codes() == ["FETCH_NEW", "FETCH_REPLACED"]
    note = dw_warnings().iloc[-1]
    assert T[0] in note["message"] and "by ana" in note["message"] and "the data differ" in note["message"]
    assert name in note["fix"] and note["fetched_at"] == T[1]


def test_the_copy_in_the_z_mirror_is_kept_too(roots, monkeypatch):
    z = roots.z / "k.csv"
    for module in (dw_api, dw_io):
        monkeypatch.setattr(module, "_dw_remote_mirrors", lambda p: {"teams": None, "z": str(z)})
    fetch(roots, 0, 1)
    fetch(roots, 1, 2)
    assert "a,2" in z.read_text(encoding="utf-8")
    kept = sorted((roots.z / "_superseded").iterdir())
    assert len(kept) == 2 and "a,1" in kept[0].read_text(encoding="utf-8")


def test_a_mirror_that_was_not_written_still_has_its_copy(roots, monkeypatch):
    z = roots.z / "k.csv"
    z.write_text("id,v\na,1\n", encoding="utf-8")
    monkeypatch.setattr(dw_api, "_dw_remote_mirrors", lambda p: {"teams": None, "z": str(z)})
    fetch(roots, 0, 1)
    fetch(roots, 1, 2)
    assert "a,1" in z.read_text(encoding="utf-8")


def test_an_earlier_copy_is_read_by_its_time_in_any_mode_and_never_calls_the_api(roots, monkeypatch):
    for i, v in enumerate((1, 2, 3)):
        fetch(roots, i, v)
    n = roots.calls
    assert value(fetched_at=T[0]) == [1]
    assert value(fetched_at="2026-12-02") == [2]
    assert value(fetched_at=dt.date(2026, 12, 2)) == [2]
    assert value(fetched_at=dt.datetime(2026, 12, 2, 7, 31, tzinfo=dt.timezone(dt.timedelta(hours=2)))) == [2]
    assert value(fetched_at="20261203T053100Z") == [3]           # the current one
    monkeypatch.setattr(_state, "dw_mode", "reviewer")
    shutil.rmtree(roots.sandbox / "_apis")
    assert value(fetched_at=T[0]) == [1]
    assert roots.calls == n
    with pytest.raises(FileNotFoundError, match="no frozen copy fetched at 2025") as err:
        value(fetched_at="2025-01-01")
    assert "2026-12-01T05:31:00Z by ana\n" in str(err.value) and "2026-12-03T05:31:00Z by ana (current)" in str(err.value)
    with pytest.raises(FileNotFoundError, match="no copy under this key"):
        dw_api_fetch("csv", "other", fetched_at=T[0])


def test_a_time_that_names_two_copies_or_none_at_all_stops(roots):
    fetch(roots, 0, 1)
    roots.now = "2026-12-01T09:00:00Z"
    roots.body = "id,v\na,2\n"
    dw_api_fetch("csv", "k", url="https://x.org/a.csv", overwrite=True)
    with pytest.raises(ValueError, match="more than one frozen copy fetched at 2026-12-01"):
        value(fetched_at="2026-12-01")
    assert value(fetched_at="2026-12-01T09") == [2]
    for bad in ("yesterday", "2026-12", "2026-12-01T05:31:00+0200", 20261201):
        with pytest.raises(ValueError, match="is not a fetch time"):
            value(fetched_at=bad)
    with pytest.raises(ValueError, match="do not go together"):
        value(fetched_at=T[0], overwrite=True)


def test_the_same_answer_keeps_the_record_only_and_its_time_still_reads(roots):
    fetch(roots, 0, 1)
    fetch(roots, 1, 1)
    fetch(roots, 2, 2)
    kept = files(roots.canon)
    assert [n for n in kept if n.endswith(".csv")] == [n for n in kept if n.startswith("k__20261202") and n.endswith(".csv")]
    assert len(kept) == 3
    assert "the same, byte for byte" in dw_warnings().iloc[1]["message"]
    assert value(fetched_at=T[0]) == [1] and value(fetched_at=T[1]) == [1]
    inv = dw_api_inventory(history=True)
    assert inv["fetched_at"].tolist() == T[:3]
    assert (inv["size_bytes"] == 0).tolist() == [True, False, False]


def test_an_earlier_copy_is_checked_against_its_own_record(roots):
    fetch(roots, 0, 1)
    roots.now, roots.body = T[1], "id,v\na,2\n"
    dw_api_fetch("csv", "k", url="https://x.org/b.csv", overwrite=True)
    assert value(url="https://x.org/a.csv", fetched_at=T[0]) == [1]
    with pytest.raises(DwError, match="FETCH_REQUEST_DIFFERS"):
        value(url="https://x.org/b.csv", fetched_at=T[0])
    for root in (roots.sandbox, roots.canon):
        next((root / "_apis" / "csv" / "_superseded").glob("k__*.csv")).write_text("id,v\na,9\n", encoding="utf-8")
    with pytest.raises(DwError, match="FETCH_COPY_CHANGED"):
        value(fetched_at=T[0])


def test_nothing_is_replaced_when_the_copy_cannot_be_kept(roots, monkeypatch):
    fetch(roots, 0, 1)
    n = roots.calls

    def full(*a, **k):
        raise OSError("disk full")
    with monkeypatch.context() as m:
        m.setattr(dw_api.shutil, "copy2", full)
        with pytest.raises(OSError, match="could not be kept"):
            fetch(roots, 1, 2)
    assert value() == [1]
    # A folder that cannot be made stops the call before the API is called.
    (roots.canon / "_apis" / "csv" / "_superseded").rmdir()
    (roots.canon / "_apis" / "csv" / "_superseded").write_text("a file")
    n = roots.calls
    with pytest.raises(OSError, match="could not be kept"):
        fetch(roots, 1, 2)
    assert roots.calls == n and value() == [1]


def test_a_copy_without_a_record_is_kept_under_the_time_of_its_file(roots):
    d = roots.sandbox / "_apis" / "csv"
    d.mkdir(parents=True)
    (d / "k.csv").write_text("id,v\na,7\n", encoding="utf-8")
    fetch(roots, 1, 2)
    assert len(files(roots.sandbox)) == 1
    prev = meta(roots.sandbox)["previous_fetch"]
    assert prev["fetched_at"] is None and prev["user"] is None and prev["kept_as"].endswith(".csv")
    with pytest.warns(Warning, match="FETCH_NO_RECORD"):
        assert value(fetched_at=prev["kept_as"].split("__")[1]) == [7]


def test_an_old_format_stays_where_it_is_and_the_new_record_names_it(roots):
    d = roots.sandbox / "_apis" / "http"
    d.mkdir(parents=True)
    pd.to_pickle("old text", d / "k.pkl")
    roots.body = "new text"
    assert dw_api_fetch("http", "k", url="https://x.org/a.txt", overwrite=True) == "new text"
    rec = json.loads((d / "k.txt.provenance.json").read_text(encoding="utf-8"))
    assert rec["metadata"]["previous_fetch"]["kept_as"] == "k.pkl"
    assert codes() == ["FETCH_REPLACED"] and (d / "k.pkl").exists()


def test_an_overwrite_with_nothing_to_replace_says_the_copy_is_new(roots):
    roots.now = T[0]
    dw_api_fetch("csv", "typo", url="https://x.org/a.csv", overwrite=True)
    assert codes() == ["FETCH_NEW"]


def test_the_inventory_lists_earlier_copies_only_when_asked(roots, caplog):
    for i, v in enumerate((1, 2, 3)):
        fetch(roots, i, v)
    with caplog.at_level("INFO", logger="cso_toolkit.dw_api"):
        inv = dw_api_inventory()
    assert inv.columns.tolist() == ["api", "fetch_key", "ext", "size_bytes", "mtime", "fetched_at", "age_days", "path"]
    assert inv["fetched_at"].tolist() == [T[2]]
    assert "2 earlier copies" in caplog.text and "history=True" in caplog.text
    inv = dw_api_inventory("csv", history=True)
    assert inv["fetch_key"].tolist() == ["k"] * 3 and inv["fetched_at"].tolist() == T[:3]
    assert inv["fetched_by"].tolist() == ["ana"] * 3 and inv["current"].tolist() == [False, False, True]
    assert all(len(s) == 64 for s in inv["sha256"])


# ---- what the independent review found ------------------------------------

def freeze(folder, body, at, name="k.csv", user="ana", url="https://x.org/a.csv", record=True):
    """Write a copy and its record by hand."""
    folder.mkdir(parents=True, exist_ok=True)
    f = folder / name
    f.write_bytes(body.encode("utf-8"))
    if record:
        Path(f"{f}.provenance.json").write_text(json.dumps(
            {"sha256": dw_io._sha256_file(str(f)), "user": user, "written_with": "Python", "metadata": {
                "api": "csv", "fetch_key": "k", "fetched_at": at, "request": {"url": url}}}), encoding="utf-8")
    return f


def test_a_reviewer_reads_the_deposits_copies_when_it_has_any(roots, monkeypatch):
    freeze(roots.sandbox / "_apis" / "csv", "id,v\na,2\n", T[1])
    freeze(roots.canon / "_apis" / "csv", "id,v\na,1\n", T[0])
    assert value(fetched_at=T[1]) == [2]                    # a producer reads both places
    monkeypatch.setattr(_state, "dw_mode", "reviewer", raising=False)
    monkeypatch.setattr(_state, "dw_apis_allowed", False, raising=False)
    assert value(fetched_at=T[0]) == [1]
    with pytest.raises(FileNotFoundError, match="no frozen copy fetched at"):
        value(fetched_at=T[1])


def test_two_copies_of_the_same_second_are_told_apart(roots):
    fetch(roots, 0, 1)
    for v in (2, 3):
        roots.body = f"id,v\na,{v}\n"
        dw_api_fetch("csv", "k", url="https://x.org/a.csv", overwrite=True)
    with pytest.raises(ValueError, match="more than one frozen copy") as e:
        value(fetched_at=T[0])
    import re
    times = re.findall(r"2026-12-01T05:31:00Z__[0-9a-f]{8}", str(e.value))
    assert len(times) == 3
    assert sorted(value(fetched_at=t)[0] for t in times) == [1, 2, 3]


def test_ext_chooses_between_two_copies_of_one_time(roots):
    d = roots.canon / "_apis" / "csv"
    freeze(d, "id,v\na,1\n", T[0])
    freeze(d, "id\tv\na\t2\n", T[0], name="k.tsv")
    assert value(fetched_at=T[0], ext="csv") == [1]
    assert value(fetched_at=T[0], ext="tsv") == [2]


@pytest.mark.parametrize("ext", ["parquet", "xlsx", "dta"])
def test_an_earlier_copy_in_another_format_reads(roots, ext):
    fetch(roots, 0, 1, ext=ext)
    fetch(roots, 1, 2, ext=ext)
    assert value(fetched_at=T[0]) == [1]
    assert value(fetched_at=T[1], ext=ext) == [2]


def test_a_good_copy_is_read_when_another_one_of_that_time_is_damaged(roots):
    fetch(roots, 0, 1)
    f = roots.sandbox / "_apis" / "csv" / "k.csv"
    f.write_bytes(b"id,v\na,99\n")
    fetch(roots, 1, 2)                                      # keeps the edited file, and the deposit's good one
    assert value(fetched_at=T[0]) == [1]
    for g in (roots.canon / "_apis" / "csv" / "_superseded").glob("*.csv"):
        g.write_bytes(b"id,v\na,98\n")
    with pytest.raises(DwError, match="FETCH_COPY_CHANGED") as e:
        value(fetched_at=T[0])
    assert "a mirror of it can hold one" in str(e.value)


def test_a_fetch_with_only_its_record_is_checked_against_that_record(roots):
    roots.now, roots.body = T[0], "id,v\na,1\n"
    dw_api_fetch("csv", "k", url="https://x.org/a.csv")
    roots.now = T[1]
    dw_api_fetch("csv", "k", url="https://x.org/b.csv", overwrite=True)
    assert value(fetched_at=T[0], url="https://x.org/a.csv") == [1]
    with pytest.raises(DwError, match="FETCH_REQUEST_DIFFERS"):
        value(fetched_at=T[0], url="https://x.org/b.csv")


def test_an_old_text_copy_reads_by_its_time(roots):
    import pickle
    d = roots.canon / "_apis" / "http"
    d.mkdir(parents=True)
    f = d / "k.pkl"
    f.write_bytes(pickle.dumps("hello"))
    Path(f"{f}.provenance.json").write_text(json.dumps(
        {"sha256": dw_io._sha256_file(str(f)), "metadata": {"fetched_at": T[0]}}), encoding="utf-8")
    assert dw_api_fetch("http", "k", fetched_at=T[0]) == "hello"


def test_a_key_with_a_slash_can_be_replaced(roots):
    for i, v in enumerate((1, 2)):
        roots.now, roots.body = T[i], f"id,v\na,{v}\n"
        out = dw_api_fetch("csv", "sub/k", url="https://x.org/a.csv", overwrite=i > 0)
    assert out["v"].tolist() == [2]
    assert dw_api_fetch("csv", "sub/k", fetched_at=T[0])["v"].tolist() == [1]


def test_a_staged_copy_is_not_a_second_fetch(roots):
    d = roots.canon / "_apis" / "csv"
    f = freeze(d, "id,v\na,1\n", T[0])
    (roots.sandbox / "_apis" / "csv").mkdir(parents=True)
    (roots.sandbox / "_apis" / "csv" / "k.csv").write_bytes(f.read_bytes())    # no record, today's file time
    with pytest.raises(FileNotFoundError) as e:
        value(fetched_at=dt.datetime.now(dt.timezone.utc).date())
    assert "2026-12-01T05:31:00Z by ana (current)\n  Fix" in str(e.value)
    assert value(fetched_at=T[0]) == [1]


def test_the_same_answer_without_an_earlier_record_keeps_the_copy(roots):
    freeze(roots.sandbox / "_apis" / "csv", "id,v\na,1\n", T[0], record=False)
    dw_api_fetch("csv", "k", url="https://x.org/a.csv", overwrite=True)
    kept = files(roots.sandbox)
    assert len(kept) == 1
    w = dw_warnings()
    assert kept[0] in w["fix"].iloc[-1]


def test_a_different_copy_in_the_sandbox_is_named(roots):
    fetch(roots, 0, 1)
    (roots.sandbox / "_apis" / "csv" / "k.csv").write_bytes(b"id,v\na,99\n")
    fetch(roots, 1, 1)
    message = dw_warnings()["message"].iloc[-1]
    assert "the data are the same" in message and "was another one; it is kept there too" in message


def test_earlier_copies_are_not_inputs(roots, tmp_path):
    from cso_toolkit import dw_fetch_inputs
    fetch(roots, 0, 1)
    fetch(roots, 1, 2)
    got = dw_fetch_inputs(str(tmp_path / "local"), "_apis/csv", teams_root=str(roots.canon), verbose=False)
    assert sorted(got["file"]) == ["k.csv", "k.csv.provenance.json"]
    assert not (tmp_path / "local" / "_superseded").exists()
