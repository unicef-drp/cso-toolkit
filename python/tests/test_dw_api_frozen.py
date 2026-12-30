"""Frozen fetches: open formats, the check against the record, the network
gate (#307, #607, #616).  Mirrors r/tests/testthat/test-dw_api-frozen.R.  The
HTTP layer is a stand-in: nothing goes to the network.
"""

from __future__ import annotations

import datetime as dt
import decimal
import hashlib
import json
import pickle
import shutil
import types
import warnings
from pathlib import Path

import numpy as np
import pandas as pd
import pytest

from cso_test_helpers import require_test_dep
from cso_toolkit import DwError, DwWarning, _state, dw_api, dw_api_fetch, dw_io, dw_save, dw_warnings

BODY = {"txt": "caf\u00e9 one\r\ntwo\n", "json": '{"a": [1.5, 2], "b": null, "c": {"x": "004"}}\n',
        "csv": "id,v\n004,1.0\nNA,2.5\n", "md": "# T\r\n\nline\n"}


def _set(monkeypatch, **values):
    for k, v in values.items():
        monkeypatch.setattr(_state, k, v, raising=False)


@pytest.fixture
def roots(tmp_path, monkeypatch):
    r = types.SimpleNamespace(sandbox=tmp_path / "sandbox", canon=tmp_path / "canon", calls=0)
    r.sandbox.mkdir()
    r.canon.mkdir()
    _set(monkeypatch, teamsRawData=str(r.sandbox), teamsRawDataCanonical=str(r.canon), teamsWrkDataCanonical=None,
         teamsFolderCanonical=None, dw_mode="producer", dw_apis_allowed=True, dw_z_available=None, dwZDrive=None)

    def call(method, url, **kw):
        r.calls += 1
        ext = url.split("?")[0].rsplit(".", 1)[1]
        return types.SimpleNamespace(content=BODY[ext].encode("utf-8"), headers={}, url=url)

    monkeypatch.setattr(dw_api, "_http_call", call)
    dw_warnings(clear=True)
    return r


def quiet(*args, **kw):
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        return dw_api_fetch(*args, **kw)


def meta(f):
    return json.loads(Path(f"{f}.provenance.json").read_text(encoding="utf-8"))["metadata"]


def codes():
    return dw_warnings()["code"].tolist()


def test_the_first_call_returns_the_copy_read_back_the_same_as_every_later_call(roots):
    def one(*args, file, **kw):
        first = quiet(*args, **kw)
        n = roots.calls
        assert dw_api._same_content(dw_api_fetch(*args, **kw), first)
        assert roots.calls == n
        assert (roots.sandbox / "_apis" / file).exists()
        return first
    assert one("http", "h", url="https://x.org/a.txt", file="http/h.txt") == BODY["txt"]
    assert one("json_get", "j", url="https://x.org/a.json", file="json_get/j.json")["c"]["x"] == "004"
    tab = one("csv", "c", url="https://x.org/a.csv", file="csv/c.csv")
    assert tab["v"].tolist() == [1, 2.5]

    def gh(key, path, file):
        return one("github_raw", key, owner_repo="o/r", path=path, file=f"github_raw/{file}")
    assert gh("g1", "a.csv", "g1.csv").equals(tab)
    assert gh("g2", "a.json", "g2.json")["a"] == [1.5, 2]
    assert gh("g3", "a.md", "g3.txt") == ["# T", "", "line"]


def test_a_text_copy_holds_the_bytes_that_were_sent(roots):
    quiet("http", "h", url="https://x.org/a.txt")
    assert (roots.sandbox / "_apis" / "http" / "h.txt").read_bytes() == BODY["txt"].encode("utf-8")


def test_json_gets_options_are_for_the_reader_on_every_read_and_not_part_of_the_request(roots):
    quiet("json_get", "j", url="https://x.org/a.json")
    out = dw_api_fetch("json_get", "j", url="https://x.org/a.json", parse_float=str)
    assert out["a"] == ["1.5", 2]


def test_a_call_that_asks_for_something_else_stops_and_names_the_argument_in_any_mode(roots, monkeypatch):
    quiet("github_raw", "g", owner_repo="o/r", ref="v1", path="a.csv")

    def ask(**kw):
        return dw_api_fetch("github_raw", "g", owner_repo="o/r", **kw)
    with pytest.raises(DwError, match="ref: frozen v1, asked v2") as err:
        ask(ref="v2", path="a.csv")
    assert err.value.code == "FETCH_REQUEST_DIFFERS" and err.value.dw["level"] == "stop"
    # A default that was not written out is part of the request.
    with pytest.raises(DwError, match="ref: frozen v1, asked main"):
        ask(path="a.csv")
    ask(ref="v2", path="a.csv", ignore_args="ref")
    ask(ref="v2", path="a.csv", ignore_args=["ref"])
    with pytest.raises(ValueError, match="ignore_args names reff"):
        ask(ref="v2", path="a.csv", ignore_args="reff")
    dw_api_fetch("github_raw", "g")   # nothing asked, nothing compared
    _set(monkeypatch, dw_mode="reviewer", teamsRawDataCanonical=str(roots.sandbox))
    with pytest.raises(DwError, match="FETCH_REQUEST_DIFFERS"):
        ask(ref="v2", path="a.csv")


def test_one_request_has_one_form_whatever_the_types_and_the_order():
    req = dw_api._fetch_request
    a = req("wb", {"indicator": ["X", "Y"], "start_date": 2000})
    assert a == req("wb", {"start_date": "2000", "indicator": np.array(["X", "Y"])})
    assert list(a.items()) == [("country", ["countries_only"]), ("end_date", ["<default>"]), ("indicator", ["X", "Y"]), ("start_date", ["2000"])]

    def u(p):
        return req("uis", {"params": p})
    assert u({"year": 2020, "indicator": "a"}) == u({"indicator": ["a"], "year": "2020"})
    assert u({}) == {"endpoint": ["indicators"]}
    assert list(u({"api_token": "s", "b": True})) == ["endpoint", "params.b"]
    text = dw_api._request_text
    assert [text(v) for v in (0.1, 1e6, None, float("nan"), 2, np.int64(3), np.bool_(False), float("inf"))] == [
        "0.1", "1000000", "NA", "NA", "2", "3", "false", "Inf"]
    assert text(dt.date(2026, 1, 2)) == "2026-01-02"
    assert text(dt.datetime(2026, 1, 2, 3, tzinfo=dt.timezone.utc)) == "2026-01-02T03:00:00Z"
    # A setting of the connection, and an object without a form in text.
    assert req("csv", {"url": "u", "timeout": 9, "dtype": object(), "skiprows": 2}) == {
        "python:dtype": ["<object>"], "python:skiprows": ["2"], "url": ["u"]}


def test_the_hash_of_a_request():
    assert dw_api._request_sha256({}) == hashlib.sha256(b"").hexdigest()
    assert dw_api._request_sha256({"a": ["x", "y\t\\"], "b": ["\u00e9\n"]}) == hashlib.sha256(
        "a\tx\na\ty\\t\\\\\nb\t\u00e9\\n\n".encode("utf-8")).hexdigest()


def test_no_credential_reaches_the_record_and_a_new_one_is_not_a_new_request(roots):
    user, word = "someone", "hidden"

    def url(tok, w):
        return "".join(["https://", user, ":", w, "@x.org/a.txt?q=1&access_token=", tok, "&key=", tok, "&author=b"])
    quiet("http", "h", url=url("t1", word), headers={"Authorization": "t1"})
    f = roots.sandbox / "_apis" / "http" / "h.txt"
    txt = Path(f"{f}.provenance.json").read_text(encoding="utf-8")
    assert not any(s in txt for s in ("t1", word, user))
    assert meta(f)["request"]["url"] == "https://<redacted>@x.org/a.txt?q=1&access_token=<redacted>&key=<redacted>&author=b"
    dw_api_fetch("http", "h", url=url("t2", "other"))


def test_a_copy_that_is_not_the_file_of_its_record_stops_and_one_without_a_record_warns(roots):
    quiet("csv", "c", url="https://x.org/a.csv")
    f = roots.sandbox / "_apis" / "csv" / "c.csv"
    # A checkout may change the line endings: still the same file.
    f.write_bytes(f.read_bytes().replace(b"\n", b"\r\n"))
    dw_api_fetch("csv", "c")
    f.write_bytes(f.read_bytes() + b"9,9\n")
    with pytest.raises(DwError) as err:
        dw_api_fetch("csv", "c")
    assert err.value.code == "FETCH_COPY_CHANGED"
    Path(f"{f}.provenance.json").unlink()
    with pytest.warns(DwWarning, match="FETCH_NO_RECORD"):
        dw_api_fetch("csv", "c", url="https://x.org/other.csv")


@pytest.mark.parametrize("mode, allowed, exc, says", [
    ("reviewer", True, PermissionError, "Reviewer mode forbids live API calls"),
    ("producer", False, PermissionError, "dw_apis_allowed is not True forbids live API calls"),
    ("producer", None, PermissionError, "dw_apis_allowed is not True forbids live API calls"),
    (None, True, PermissionError, "without dw_mode forbids live API calls"),
    ("produser", True, ValueError, 'Unknown dw_mode "produser"')])
def test_a_live_call_needs_the_producers_mode_and_the_flag(roots, monkeypatch, mode, allowed, exc, says):
    _set(monkeypatch, dw_mode=mode, dw_apis_allowed=allowed)
    with pytest.raises(exc, match=says):
        dw_api_fetch("csv", "new", url="https://x.org/a.csv")
    assert roots.calls == 0


def old_copy(root, api, key, x, args, ext="pkl"):
    d = root / "_apis" / api
    d.mkdir(parents=True, exist_ok=True)
    f = d / f"{key}.{ext}"
    f.write_bytes(pickle.dumps(x))
    Path(f"{f}.provenance.json").write_text(json.dumps({
        "sha256": hashlib.sha256(f.read_bytes()).hexdigest(), "user": "Ana", "written_at": "2026-01-02T00:00:00Z",
        "metadata": {"api": api, "cache_key": key, "fetched_at": "2026-01-01T00:00:00Z", "fetch_args": args}}),
        encoding="utf-8")
    return f


def test_a_producers_read_converts_a_pkl_keeps_it_and_keeps_its_fetch_time_and_request(roots):
    url = {"url": "https://x.org/a.json"}
    for api, key, x, args, name in [
            ("json_get", "j", {"a": [1.5, 2], "c": {"x": "004"}}, url, "j.json"),
            ("http", "h", "one\ntwo", url, "h.txt"),
            ("github_raw", "t", pd.DataFrame({"id": ["AFG", "ALB"], "v": [1, None]}),
             {"owner_repo": "o/r", "path": "a.csv"}, "t.csv"),
            ("github_raw", "m", ["# T", "", "line"], {"owner_repo": "o/r", "path": "a.md"}, "m.txt")]:
        old = old_copy(roots.canon, api, key, x, args)
        out = dw_api_fetch(api, key, **args)
        assert dw_api._same_content(out, x)
        new = roots.sandbox / "_apis" / api / name
        assert new.exists() and old.exists()
        assert not (roots.canon / "_apis" / api / name).exists()   # the deposit is not touched
        m = meta(new)
        assert m["fetched_at"] == "2026-01-01T00:00:00Z" and m["fetch_key"] == key and "cache_key" not in m
        assert (m["converted_from"]["file"], m["converted_from"]["user"]) == (old.name, "Ana")
        assert m["request"]
        assert dw_api._same_content(dw_api_fetch(api, key, **args), out)
    assert roots.calls == 0
    assert codes() == ["FETCH_OLD_FORMAT", "FETCH_NOT_DEPOSITED"] * 4
    assert set(dw_warnings()["fetched_by"]) == {"Ana"}


def test_a_pkl_that_would_not_read_back_the_same_stays_as_it_is(roots, capsys):
    old_copy(roots.sandbox, "github_raw", "z", pd.DataFrame({"code": ["004", "008"]}),
             {"owner_repo": "o/r", "path": "a.csv"})
    old_copy(roots.sandbox, "json_get", "n", {"a": float("nan")}, {"url": "https://x.org/a.json"})
    assert dw_api_fetch("github_raw", "z")["code"].tolist() == ["004", "008"]
    assert "could not be converted" in capsys.readouterr().err
    assert sorted(p.name for p in (roots.sandbox / "_apis" / "github_raw").iterdir()) == ["z.pkl", "z.pkl.provenance.json"]
    dw_api_fetch("json_get", "n")
    assert "could not be converted (ValueError" in capsys.readouterr().err


def test_a_reviewer_reads_a_pkl_writes_nothing_and_is_still_told_of_another_request(roots, monkeypatch):
    _set(monkeypatch, dw_mode="reviewer", dw_apis_allowed=False)
    old_copy(roots.canon, "json_get", "j", {"a": 1}, {"url": "https://x.org/a.json"})
    with pytest.warns(DwWarning, match="FETCH_OLD_FORMAT"):
        assert dw_api_fetch("json_get", "j", url="https://x.org/a.json") == {"a": 1}
    assert not (roots.sandbox / "_apis").exists()
    with pytest.raises(DwError, match="FETCH_REQUEST_DIFFERS"):
        dw_api_fetch("json_get", "j", url="https://x.org/b.json")


def test_a_copy_only_r_can_read_stops_and_nothing_is_fetched(roots):
    old_copy(roots.sandbox, "http", "h", "x", {"url": "https://x.org/a.txt"}, ext="rds")
    with pytest.raises(ValueError, match="the format R used before v0.21.0"):
        dw_api_fetch("http", "h", url="https://x.org/a.txt")
    assert roots.calls == 0


def test_records_from_before_v0_21_0_are_compared_when_they_can_be(roots, capsys):
    def spec(args, api="csv", lang=None):
        rec = {"metadata": {"fetch_args": args}}
        if lang:
            rec["written_with"] = {"language": lang}
        return dw_api._record_request(rec, api)
    assert spec("url=https://x.org/a.csv") == {"url": ["https://x.org/a.csv"]}
    assert spec("owner_repo=o/r, ref=main, path=a.csv", "github_raw") == {
        "owner_repo": ["o/r"], "path": ["a.csv"], "ref": ["main"]}
    assert spec("something else") is None
    assert list(spec({"url": "u", "skip": 1}, lang="R")) == ["r:skip", "url"]
    assert list(spec({"url": "u", "skip": 1})) == ["?:skip", "url"]

    d = roots.sandbox / "_apis" / "csv"
    d.mkdir(parents=True)

    def put(args):
        (d / "k.csv").write_text("a\n1\n", encoding="utf-8")
        (d / "k.csv.provenance.json").write_text(
            json.dumps({"user": "Ana", "metadata": {"fetch_args": args}}), encoding="utf-8")
    put({"url": "u", "sep": ";"})
    dw_api_fetch("csv", "k", url="u")
    assert "FETCH_REQUEST_NOT_COMPARED (note)" in capsys.readouterr().err
    with pytest.raises(DwError, match="FETCH_REQUEST_DIFFERS"):
        dw_api_fetch("csv", "k", url="v")
    put("free text")
    dw_api_fetch("csv", "k", url="v")
    assert "FETCH_REQUEST_NOT_COMPARED (note)" in capsys.readouterr().err


def test_an_argument_given_several_times_is_the_same_request_as_in_an_old_record(roots):
    d = roots.sandbox / "_apis" / "uis"
    d.mkdir(parents=True)

    def put(meta):
        (d / "k.csv").write_text("a\n1\n", encoding="utf-8")
        (d / "k.csv.provenance.json").write_text(
            json.dumps({"user": "Ana", "written_with": {"language": "R"}, "metadata": meta}), encoding="utf-8")

    def ask(**params):
        dw_api_fetch("uis", "k", params=params)
    put({"fetch_args": {"params": {"indicator": "A", "indicator.1": "B", "indicator.2": "C", "start": 2000}}})
    ask(indicator=["A", "B", "C"], start=2000)
    with pytest.raises(DwError, match="frozen A, B, C, asked A, C, B"):
        ask(indicator=["A", "C", "B"], start=2000)
    with pytest.raises(DwError, match="frozen A, B, C, asked A, B"):
        ask(indicator=["A", "B"], start=2000)
    # A name of the call's own, and a record that has the request, are taken as written.
    put({"fetch_args": {"params": {"x": "A", "x.1": "B"}}})
    ask(**{"x": "A", "x.1": "B"})
    put({"request": {"params.x": "A", "params.x.1": "B"}})
    with pytest.raises(DwError, match="FETCH_REQUEST_DIFFERS"):
        ask(x=["A", "B"])


def test_ext_refuses_a_format_one_language_alone_reads_and_another_format_for_text(roots):
    for e in ("rds", ".RDS", "pkl"):
        with pytest.raises(ValueError, match="is not used for a frozen fetch"):
            dw_api_fetch("csv", "k", ext=e)
    with pytest.raises(ValueError, match="is kept as .txt"):
        dw_api_fetch("http", "k", ext="csv")
    with pytest.raises(ValueError, match="is kept as .csv"):
        dw_api_fetch("github_raw", "k", path="a.csv", ext="txt")


def test_two_copies_under_one_github_raw_key_the_call_has_to_say_which(roots):
    quiet("github_raw", "g", owner_repo="o/r", path="a.csv")
    (roots.sandbox / "_apis" / "github_raw" / "g.json").write_text("{}", encoding="utf-8")
    with pytest.raises(ValueError, match="more than one frozen copy: g.csv, g.json"):
        dw_api_fetch("github_raw", "g")
    assert isinstance(dw_api_fetch("github_raw", "g", ext="csv"), pd.DataFrame)


def test_a_github_raw_key_is_taken_whatever_the_type_of_the_file(roots):
    quiet("github_raw", "g", owner_repo="o/r", path="a.csv")
    with pytest.raises(DwError, match="path: frozen a.csv, asked b.json"):
        dw_api_fetch("github_raw", "g", owner_repo="o/r", path="b.json")
    with pytest.raises(ValueError, match="g is frozen as .csv, and this call asks for a .json"):
        dw_api_fetch("github_raw", "g", owner_repo="o/r", path="b.json", overwrite=True)
    assert roots.calls == 1


def test_a_collection_of_any_class_is_its_values(roots):
    codes_ = pd.Series(["A", "B", "A"], dtype="string")
    req = dw_api._fetch_request
    want = req("uis", {"params": {"indicator": ["A", "B"]}})
    for x in (codes_.unique(), codes_.drop_duplicates(), np.array(["A", "B"]), pd.Index(["A", "B"]),
              pd.Categorical(["A", "B"]), ("A", "B")):
        assert req("uis", {"params": {"indicator": x}}) == want, type(x)
    for day in (dt.date(2020, 1, 1), np.datetime64("2020-01-01")):
        assert req("sdmx", {"start": day})["start"] == ["2020-01-01"]
    assert req("sdmx", {"start": pd.Timestamp("2020-01-01", tz="UTC")})["start"] == ["2020-01-01T00:00:00Z"]
    assert req("sdmx", {"start": pd.Timestamp("2020-01-01")})["start"] == req("sdmx", {"start": dt.datetime(2020, 1, 1)})["start"]
    assert req("uis", {"params": {"x": decimal.Decimal("1.50")}})["params.x"] == ["1.5"]
    # And the record can hold them.
    quiet("csv", "c", url="https://x.org/a.csv", usecols=np.array(["id", "v"]))
    assert meta(roots.sandbox / "_apis" / "csv" / "c.csv")["fetch_args"]["usecols"] == ["id", "v"]


def test_an_object_with_no_text_is_not_taken_for_the_same_request(roots, capsys):
    quiet("csv", "c", url="https://x.org/a.csv", converters={"id": str.strip})
    dw_warnings(clear=True)
    dw_api_fetch("csv", "c", url="https://x.org/a.csv", converters={"id": str.upper})
    assert codes() == ["FETCH_REQUEST_NOT_COMPARED"]
    assert "was not compared with this call: converters.id" in capsys.readouterr().err
    dw_api_fetch("csv", "c", url="https://x.org/a.csv", converters={"id": str.upper}, ignore_args="converters")
    assert len(codes()) == 1


def test_none_in_place_of_a_default_is_another_request(roots, monkeypatch):
    seen = []
    monkeypatch.setattr(dw_api, "_fetch_sdmx", lambda **kw: seen.append(kw["flowRef"]) or pd.DataFrame({"a": [1]}))
    quiet("ilo", "i", flowRef="F", key="all", version=None)
    assert seen == ["F"]
    assert meta(roots.sandbox / "_apis" / "ilo" / "i.csv")["request"]["version"] == "<none>"
    with pytest.raises(DwError, match=r"version: frozen \(none\), asked 1.0"):
        dw_api_fetch("ilo", "i", flowRef="F", key="all")


def test_an_argument_is_refused_with_a_frozen_copy_too(roots):
    quiet("http", "h", url="https://x.org/a.txt")
    with pytest.raises(TypeError, match="http takes url, headers, timeout; got params"):
        dw_api_fetch("http", "h", url="https://x.org/a.txt", params={"id": 2})
    with pytest.raises(TypeError, match="got query"):
        dw_api_fetch("json_get", "j", url="https://x.org/a.json", query={"id": 2})
    assert roots.calls == 1


# Every name here is taken for a credential, in a URL and as an argument.
CREDENTIALS = ("token", "accessKey", "subscription-key", "providerKey", "X-Amz-Signature", "X-Amz-Credential", "api_key")
NOT_CREDENTIALS = ("indicator", "author", "keyword", "design")


def test_which_names_are_credentials():
    # The same lists in r/tests/testthat/test-dw_api-frozen.R and stata/tests/test_dw_api_frozen.do.
    assert all(dw_api._redact_hit(n) for n in CREDENTIALS)
    assert not any(dw_api._redact_hit(n) for n in (*NOT_CREDENTIALS, "key", "key.mode"))
    for n in (*CREDENTIALS, "key", "sig", "access%5Fkey"):
        assert dw_api._redact_url(f"https://x.org/a?q=1&{n}=ABC#f") == f"https://x.org/a?q=1&{n}=<redacted>#f"
    for n in NOT_CREDENTIALS:
        assert dw_api._redact_url(f"https://x.org/a?{n}=ABC") == f"https://x.org/a?{n}=ABC"
    who = "user" + ":" + "p@ss"
    assert dw_api._redact_url("https://" + who + "@x.org/a@b") == "https://<redacted>@x.org/a@b"


def test_no_credential_in_the_message_of_a_failed_call(monkeypatch):
    requests = require_test_dep("requests")

    def fail(url, **kw):
        raise requests.ConnectionError(f"Max retries exceeded with url: {url} {kw.get('params')}")
    monkeypatch.setattr(requests, "get", fail)
    for url, params in (("https://x.org/a?q=1&token=ABC", None), ("https://x.org/a", {"api_key": "ABC"})):
        with pytest.raises(ConnectionError) as err:
            dw_api._http_call("get", url, params=params)
        assert "ABC" not in str(err.value) and "https://x.org/a" in str(err.value)
        assert err.value.__cause__ is None
    with pytest.raises(ConnectionError, match="Max retries"):
        dw_api._http_call("get", "https://x.org/a?q=1")


def test_the_conversion_hides_a_credential_the_old_record_shows(roots):
    old_copy(roots.sandbox, "json_get", "k", {"a": 1}, {"url": "https://x.org/a.json?token=ABC"})
    quiet("json_get", "k")
    f = roots.sandbox / "_apis" / "json_get" / "k.json"
    assert "ABC" not in Path(f"{f}.provenance.json").read_text(encoding="utf-8")
    assert meta(f)["fetch_args"]["url"] == "https://x.org/a.json?token=<redacted>"


def test_an_index_made_of_a_column_is_not_lost(roots):
    out = quiet("github_raw", "g", owner_repo="o/r", path="a.csv", index_col=0)
    assert list(out.columns) == ["id", "v"]
    # An old copy with such an index stays a .pkl.
    x = pd.DataFrame({"v": [1, 2]}, index=pd.Index(["AAA", "BBB"], name="iso"))
    old_copy(roots.sandbox, "csv", "k", x, {"url": "u"})
    assert quiet("csv", "k").equals(x)
    assert not (roots.sandbox / "_apis" / "csv" / "k.csv").exists()


def test_overwrite_replaces_a_copy_that_is_in_the_deposit_only(roots):
    quiet("csv", "k", url="https://x.org/a.csv")
    shutil.move(str(roots.sandbox / "_apis"), str(roots.canon / "_apis"))
    assert len(quiet("csv", "k", url="https://x.org/a.csv", overwrite=True)) == 2
    assert roots.calls == 2 and (roots.sandbox / "_apis" / "csv" / "k.csv").exists()


def test_an_old_record_differs_only_when_it_shows_a_difference(roots):
    f = roots.sandbox / "_apis" / "uis" / "u.csv"
    f.parent.mkdir(parents=True)
    f.write_text("a\n1\n", encoding="utf-8")

    def put(params):
        Path(f"{f}.provenance.json").write_text(json.dumps({"metadata": {"fetch_args": {"params": params}}}), encoding="utf-8")
    put({"lat": 12.3457})                       # R wrote four decimals
    quiet("uis", "u", params={"lat": 12.345678})
    with pytest.raises(DwError, match="params.lat: frozen 12.3457, asked 12.346"):
        dw_api_fetch("uis", "u", params={"lat": 12.346})
    put({"author": "<redacted>"})               # hidden by the old rule
    dw_warnings(clear=True)
    quiet("uis", "u", params={"author": "WHO"})
    assert codes() == ["FETCH_REQUEST_NOT_COMPARED", "FETCH_NOT_DEPOSITED"]


def test_a_session_that_reads_a_copy_the_deposit_does_not_have_says_so_on_each_read(roots, monkeypatch):
    def call():
        return dw_api_fetch("csv", "k", url="https://x.org/a.csv")

    call()                                       # dw_save puts it in the deposit too
    call()
    assert codes() == ["FETCH_NEW"]
    mine, theirs = (p / "_apis" / "csv" / "k.csv" for p in (roots.sandbox, roots.canon))
    theirs.write_bytes(mine.read_bytes().replace(b"\n", b"\r\n"))
    dw_warnings(clear=True)
    call()                                       # other line endings are not other data
    assert codes() == []

    theirs.write_text("id,v\n004,9\n", encoding="utf-8")
    call()
    seen = dw_warnings(clear=True).iloc[0]
    assert seen["code"] == "FETCH_NOT_DEPOSITED" and seen["level"] == "warning"
    assert "is not in the deposit: the deposit's is another one, fetched at " in seen["message"]
    assert "with the folder _superseded; or, if the deposit's copy is the right one" in seen["fix"]
    theirs.unlink()
    Path(f"{theirs}.provenance.json").unlink()
    call()
    call()
    assert codes() == ["FETCH_NOT_DEPOSITED"] * 2
    assert "the deposit does not have it" in dw_warnings()["message"][0]

    _state.configure(dw_mode="reviewer", dw_apis_allowed=False)   # with no copy in the deposit, a reviewer reads the local one
    dw_warnings(clear=True)
    call()
    assert codes() == ["FETCH_NOT_DEPOSITED", "USE_LOCAL_COPY"]
    _state.configure(teamsRawDataCanonical=str(roots.sandbox))    # one folder: nothing to compare
    dw_warnings(clear=True)
    call()
    assert codes() == []


def test_the_deposits_file_is_not_read_when_its_record_and_its_size_settle_it(roots, monkeypatch):
    from cso_toolkit import dw_api
    dw_api_fetch("csv", "k", url="https://x.org/a.csv")
    theirs = roots.canon / "_apis" / "csv" / "k.csv"
    read, hash_file = [], dw_api._sha256_file

    def spy(path, *a, **k):
        read.append(Path(path).resolve())
        return hash_file(path, *a, **k)

    monkeypatch.setattr(dw_api, "_sha256_file", spy)
    dw_api_fetch("csv", "k")
    assert read and theirs.resolve() not in read
    theirs.write_text("id,v\n004,9\n", encoding="utf-8")       # another size: the record is not enough
    dw_warnings(clear=True)
    dw_api_fetch("csv", "k")
    assert theirs.resolve() in read
    assert codes() == ["FETCH_NOT_DEPOSITED"]


def test_a_deposit_that_cannot_be_written_leaves_a_new_fetch_with_not_deposited(roots, monkeypatch):
    from cso_toolkit import dw_io
    monkeypatch.setattr(dw_io, "_dw_mirror_to_teams", lambda *a, **k: False)
    dw_api_fetch("csv", "k", url="https://x.org/a.csv")
    assert codes() == ["FETCH_NEW", "FETCH_NOT_DEPOSITED"]


def test_ignore_args_takes_a_name_with_a_dot():
    assert dw_api._arg_name("r:key.mode", ("key", "key.mode")) == "key.mode"
    assert dw_api._arg_name("params.indicator", ("params",)) == "params"


def test_an_argument_the_source_does_not_take_stops(roots):
    with pytest.raises(TypeError, match=r"uis takes endpoint, params, timeout; got indicator(?s:.*)Fix: put a query"):
        dw_api_fetch("uis", "u", indicator="299905")
    with pytest.raises(TypeError, match=r"http takes url, headers, timeout; got verify"):
        dw_api_fetch("http", "h", url="https://x.org/a.txt", verify=False)
    assert roots.calls == 0


def test_wb_indicators_stops_says_what_to_use_and_where_an_old_copy_is(roots):
    with pytest.raises(ValueError, match="wbgapi.series.info"):
        dw_api_fetch("wb_indicators", "w")
    f = old_copy(roots.canon, "wb_indicators", "w", pd.DataFrame({"a": [1]}), {})
    with pytest.raises(ValueError, match=f.name):
        dw_api_fetch("wb_indicators", "w")


def test_a_save_that_cannot_take_its_final_name_puts_the_old_record_back(tmp_path, monkeypatch):
    _set(monkeypatch, dw_mode=None)
    f = tmp_path / "a.csv"
    rec = Path(f"{f}.provenance.json")
    dw_save(pd.DataFrame({"a": [1]}), path=str(f))
    before = rec.read_bytes()

    def broken(self, target):
        raise OSError("held")
    monkeypatch.setattr(dw_io.Path, "replace", broken)
    with pytest.raises(OSError, match="Atomic rename"):
        dw_save(pd.DataFrame({"a": [2]}), path=str(f), overwrite=True)
    assert rec.read_bytes() == before
    with pytest.raises(OSError, match="Atomic rename"):
        dw_save(pd.DataFrame({"a": [2]}), path=str(tmp_path / "b.csv"))
    assert sorted(p.name for p in tmp_path.iterdir()) == ["a.csv", "a.csv.provenance.json"]


def test_a_record_that_cannot_be_written_leaves_no_file_behind(tmp_path):
    f = tmp_path / "a.csv"
    rec = Path(f"{f}.provenance.json")
    rec.write_text("old", encoding="utf-8")
    tmp = Path(f"{f}.tmp")
    tmp.write_text("a\n1\n", encoding="utf-8")

    def stop():
        raise ValueError("no record")
    with pytest.raises(ValueError, match="no record"):
        dw_io._commit(str(tmp), str(f), record=stop)
    assert not tmp.exists() and not f.exists() and rec.read_text(encoding="utf-8") == "old"


def test_a_data_frame_saves_as_xlsx(tmp_path, monkeypatch):
    # The temporary name of the save does not end in .xlsx, which pandas refused.
    _set(monkeypatch, dw_mode=None)
    one, two = pd.DataFrame({"a": ["01", "x"], "b": [1.5, 2.0]}), pd.DataFrame({"c": [1]})
    dw_save(one, path=str(tmp_path / "one.xlsx"))
    dw_save({"first": one, "second": two}, path=str(tmp_path / "two.xlsx"))
    assert pd.read_excel(tmp_path / "one.xlsx", dtype={"a": str}).equals(one)
    got = pd.read_excel(tmp_path / "two.xlsx", sheet_name=None, dtype={"a": str})
    assert list(got) == ["first", "second"] and got["first"].equals(one) and got["second"].equals(two)
    assert not list(tmp_path.glob("*.tmp"))
