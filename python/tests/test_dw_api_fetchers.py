"""Per-API fetchers behind dw_api_fetch, and _http_call, with the HTTP layer
mocked.  Mirrors r/tests/testthat/test-dw_api-fetchers.R (QA revisit,
apis-aggregation-vendoring gaps 48-49).  Left out of the R twin, pending a
decision: a UIS body that is neither ``records`` nor a table, and HTTP
status errors (R shows httr's own message).
"""

from __future__ import annotations

import json
import types

import pandas as pd
import pytest

from cso_toolkit import dw_api

from cso_test_helpers import require_test_dep

requests = require_test_dep("requests")

UIS = "https://api.uis.unesco.org/api/public/data/indicators"


class _Resp:
    def __init__(self, text: str = ""):
        self.text = text
        self.content = text.encode("utf-8")
        self.headers = {}
        self.url = "https://example.org/a"

    def json(self):
        return json.loads(self.text)


def _response(status: int, content: bytes):
    r = requests.models.Response()
    r.status_code = status
    r._content = content
    r.encoding = "utf-8"
    r.url = "https://example.org/a"
    return r


def _uis(monkeypatch, body, params=None):
    """Run _fetch_uis through the real _http_call; return the URL sent."""
    seen = {}

    def fake_get(url, params=None, **kw):
        seen["url"] = requests.Request("GET", url, params=params).prepare().url
        return _response(200, json.dumps(body).encode())

    monkeypatch.setattr(requests, "get", fake_get)
    out = dw_api._fetch_uis(params=params)
    return seen["url"], out


def test_uis_url_encodes_query_keys_and_values(monkeypatch):
    url, _ = _uis(monkeypatch, {"records": [{"x": 1}]}, {"q": "a&b=c/é", "k/1": "v"})
    assert url == UIS + "?q=a%26b%3Dc%2F%C3%A9&k%2F1=v"
    url, _ = _uis(monkeypatch, {"records": [{"x": 1}]}, {})
    assert url == UIS


def test_uis_repeats_the_key_for_each_value_of_a_list_parameter(monkeypatch):
    url, _ = _uis(monkeypatch, {"records": []},
                  {"indicator": ["a", "b"], "geoUnit": "BRA", "year": 2020})
    assert url == UIS + "?indicator=a&indicator=b&geoUnit=BRA&year=2020"


def test_uis_unwraps_records(monkeypatch):
    _, out = _uis(monkeypatch, {"records": [{"x": 1}, {"x": 2}], "total": 2})
    assert out["x"].tolist() == [1, 2]


def test_uis_other_tabular_shapes_and_the_refusals(monkeypatch):
    _, out = _uis(monkeypatch, [{"x": 1}, {"x": 2}])
    assert out["x"].tolist() == [1, 2]
    _, out = _uis(monkeypatch, {"a": 1, "b": "z"})
    assert out.to_dict("records") == [{"a": 1, "b": "z"}]
    with pytest.raises(RuntimeError) as ei:
        _uis(monkeypatch, {"a": {"b": 1}})
    msg = str(ei.value)
    assert msg.startswith("[cso_toolkit.dw_api/_fetch_uis] ") and "non-tabular" in msg
    assert '\n  Fix: fetch it with api="json_get"' in msg

    def html_get(url, **kw):
        return _response(200, b"<html>moved</html>")

    monkeypatch.setattr(requests, "get", html_get)
    with pytest.raises(RuntimeError, match=r"^\[cso_toolkit\.dw_api/_fetch_uis\] UIS API returned non-JSON(?s:.*)Fix:"):
        dw_api._fetch_uis()


def test_sdmx_codelist_builds_the_url_and_reads_each_description_variant(monkeypatch):
    seen = {}
    codes = [
        {"id": "A", "names": {"en": "Alpha"}, "description": {"en": "Dict"}},
        {"id": "B", "names": {"en": "Beta"}, "description": "Plain"},
        {"id": "C", "names": {"en": "Gamma"}},
        {"id": "D", "names": {"en": "Delta"}, "description": {"fr": "Seul"}},
    ]
    body = {"data": {"codelists": [{"codes": codes}]}}
    monkeypatch.setattr(dw_api, "_http_call",
                        lambda method, url, **kw: (seen.update(url=url), _Resp(json.dumps(body)))[1])
    out = dw_api._fetch_sdmx_codelist("UNICEF", "CL_X", "1.2")
    assert seen["url"] == ("https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/codelist/"
                           "UNICEF/CL_X/1.2?format=sdmx-json&detail=full&references=none")
    assert list(out.columns) == ["code", "name", "description"]
    assert out["code"].tolist() == ["A", "B", "C", "D"]
    assert out["name"].tolist() == ["Alpha", "Beta", "Gamma", "Delta"]
    assert out["description"].iloc[:2].tolist() == ["Dict", "Plain"]
    assert out["description"].isna().tolist() == [False, False, True, True]


def test_sdmx_codelist_refuses_a_body_without_codelists(monkeypatch):
    monkeypatch.setattr(dw_api, "_http_call",
                        lambda method, url, **kw: _Resp(json.dumps({"data": {"codelists": []}})))
    with pytest.raises(RuntimeError) as ei:
        dw_api._fetch_sdmx_codelist("UNICEF", "CL_NOPE")
    msg = str(ei.value)
    assert msg.startswith("[cso_toolkit.dw_api/_fetch_sdmx_codelist] ") and "Fix:" in msg
    assert "codelist='CL_NOPE'" in msg


def test_unsd_sdg_posts_a_form_body_and_parses_the_csv_empty_codes_refused(monkeypatch):
    seen = {}

    def fake_call(method, url, **kw):
        seen.update(method=method, url=url, **kw)
        return _Resp("GeoAreaCode,Value\n4,1.5\n")

    monkeypatch.setattr(dw_api, "_http_call", fake_call)
    out = dw_api._fetch_unsd_sdg(["SL_DOM_TSPD", "SG_LGL_GENEQEMP"])
    assert seen["method"] == "post"
    assert seen["url"] == "https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV"
    assert seen["data"] == "seriesCodes=SL_DOM_TSPD&seriesCodes=SG_LGL_GENEQEMP"
    assert seen["headers"]["Content-Type"] == "application/x-www-form-urlencoded"
    assert out["Value"].tolist() == ["1.5"]     # as sent
    seen.clear()
    with pytest.raises(ValueError, match=r"^\[cso_toolkit\.dw_api/_fetch_unsd_sdg\] (?s:.*)Fix:"):
        dw_api._fetch_unsd_sdg([])
    assert seen == {}


def test_github_raw_builds_the_raw_url_and_dispatches_on_the_extension(monkeypatch):
    bodies = {"csv": "a,b\n1,2\n", "TSV": "a\tb\n1\t2\n", "json": '{"k": 1}', "md": "l1\nl2\n"}
    urls = []

    def fake_call(method, url, **kw):
        urls.append(url)
        return _Resp(bodies[url.rsplit(".", 1)[1]])

    monkeypatch.setattr(dw_api, "_http_call", fake_call)
    raw = "https://raw.githubusercontent.com/o/r/"
    out = dw_api._fetch_github_raw("o/r", "v1", "d/x.csv")
    assert urls[-1] == raw + "v1/d/x.csv" and list(out.columns) == ["a", "b"]
    assert list(dw_api._fetch_github_raw("o/r", "v1", "X.TSV").columns) == ["a", "b"]
    # Anything but a table comes back as the text, to be frozen as it was sent.
    assert dw_api._fetch_github_raw("o/r", "v1", "a.json").text == bodies["json"]
    assert dw_api._fetch_github_raw("o/r", "v1", "README.md").text == bodies["md"]
    dw_api._fetch_github_raw("o/r", path="a.csv")
    assert urls[-1] == raw + "main/a.csv"
    with pytest.raises(ValueError, match=r"^\[cso_toolkit\.dw_api/_fetch_github_raw\] `path` is required(?s:.*)Fix:"):
        dw_api._fetch_github_raw("o/r", "v1")
    bodies["json"] = "{bad"
    with pytest.raises(RuntimeError, match=r"^\[cso_toolkit\.dw_api/_fetch_github_raw\] Could not read JSON(?s:.*)Fix:"):
        dw_api._fetch_github_raw("o/r", "v1", "a.json")


def test_json_get_returns_the_text_and_refuses_a_body_that_is_not_json(monkeypatch):
    body = {"text": '{"k": 1}'}
    monkeypatch.setattr(dw_api, "_http_call", lambda method, url, **kw: _Resp(body["text"]))
    assert dw_api._fetch_json_get("https://example.org/a.json").text == '{"k": 1}'
    body["text"] = "{bad"
    with pytest.raises(RuntimeError) as ei:
        dw_api._fetch_json_get("https://example.org/a.json")
    msg = str(ei.value)
    assert msg.startswith("[cso_toolkit.dw_api/_fetch_json_get] ") and "Fix:" in msg
    assert "https://example.org/a.json" in msg


def test_ilo_fixes_the_provider_to_ilo_and_the_version_to_1_0(monkeypatch):
    # sdmx1 takes a version only inside flowRef, so it goes there (#471).
    seen = {}
    monkeypatch.setattr(dw_api, "_fetch_sdmx", lambda **kw: (seen.update(kw), pd.DataFrame({"x": [1]}))[1])
    dw_api._fetch_ilo("DF_X", "A..B", start="2010")
    assert seen == {"providerId": "ILO", "flowRef": "ILO,DF_X,1.0", "key": "A..B",
                    "start": "2010", "end": None}


# ---- _http_call: errors translated to the envelope (gap 49) ----------------

def test_http_call_translates_timeout_connection_and_status(monkeypatch):
    def raising(exc):
        def get(url, **kw):
            raise exc
        return get

    monkeypatch.setattr(requests, "get", raising(requests.Timeout("slow")))
    with pytest.raises(TimeoutError, match=r"^\[cso_toolkit\.dw_api\] SOURCE_NO_ANSWER: HTTP GET timed out: https://example\.org/a\n(?s:.*)Fix: pass a longer timeout"):
        dw_api._http_call("get", "https://example.org/a")
    monkeypatch.setattr(requests, "get", raising(requests.ConnectionError("refused")))
    with pytest.raises(ConnectionError, match=r"^\[cso_toolkit\.dw_api\] SOURCE_NO_ANSWER: HTTP GET could not reach: https://example\.org/a\n(?s:.*)Fix:"):
        dw_api._http_call("get", "https://example.org/a")
    monkeypatch.setattr(requests, "get", lambda url, **kw: _response(404, b"no such series"))
    with pytest.raises(RuntimeError) as ei:
        dw_api._http_call("get", "https://example.org/a")
    msg = str(ei.value)
    assert msg.startswith("[cso_toolkit.dw_api] SOURCE_REFUSED: HTTP GET https://example.org/a returned status 404.")
    assert "no such series" in msg and "Fix:" in msg
    assert isinstance(ei.value.__cause__, requests.HTTPError)


def test_http_call_returns_the_response_and_passes_its_arguments_on(monkeypatch):
    seen = {}
    ok = _response(200, b"fine")
    monkeypatch.setattr(requests, "post", lambda url, **kw: (seen.update(url=url, **kw), ok)[1])
    assert dw_api._http_call("post", "https://example.org/a", data="x", timeout=5) is ok
    assert seen == {"url": "https://example.org/a", "data": "x", "timeout": 5}


# ---- _http_text: how a body is decoded -------------------------------------

def test_a_body_is_decoded_by_its_charset_then_as_utf8_then_as_latin1():
    def read(data, ctype=None):
        return dw_api._http_text(types.SimpleNamespace(
            content=data, headers={"content-type": ctype} if ctype else {}, url="u"))
    word = "caf\u00e9"
    assert read(word.encode("utf-8"), "text/csv") == word      # requests alone would take Latin-1
    assert read(word.encode("cp1252"), 'text/csv; charset="windows-1252"') == word
    assert read(word.encode("utf-8"), "text/csv; charset=no-such") == word
    with pytest.warns(UserWarning, match="is not valid UTF-8; read as Latin-1"):
        assert read(word.encode("latin-1")) == word
