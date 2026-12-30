"""How old a frozen fetch is (#603).

The parity cases fetch_age and publish_fetch_age check what the languages
share; here are the messages, the forms the settings take, and which copy of a
source is behind a file. Mirrors r/tests/testthat/test-dw_fetch_age.R and
stata/tests/test_dw_fetch_age.do.
"""

from __future__ import annotations

import datetime as dt
import hashlib
import json

import pytest

from cso_toolkit import DwError, _state, dw_api, dw_api_fetch, dw_io, dw_publish, dw_warnings


def ago(days):
    return (dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=days, minutes=5)).strftime("%Y-%m-%dT%H:%M:%SZ")


def put(folder, name, value, days, user="ana"):
    """A frozen copy fetched ``days`` ago, with its record; its SHA-256."""
    folder.mkdir(parents=True, exist_ok=True)
    body = f"id,v\na,{value}\n".encode()
    (folder / name).write_bytes(body)
    rec = {"sha256": hashlib.sha256(body).hexdigest(), "user": user, "metadata": {"fetched_at": ago(days)}}
    (folder / f"{name}.provenance.json").write_text(json.dumps(rec), encoding="utf-8")
    return rec["sha256"]


@pytest.fixture
def apis(tmp_path, monkeypatch):
    for k, v in {"teamsRawData": str(tmp_path / "raw"), "teamsRawDataCanonical": str(tmp_path / "raw"),
                 "teamsWrkData": str(tmp_path / "wrk"), "teamsWrkDataCanonical": str(tmp_path / "wrk"),
                 "teamsFolderCanonical": str(tmp_path), "dw_records_dir": str(tmp_path / "records"),
                 "dw_mode": "producer", "dw_apis_allowed": True, "dw_z_available": None, "dwZDrive": None,
                 "dw_fetch_max_age": None, "dw_fetch_max_spread": None}.items():
        monkeypatch.setattr(_state, k, v, raising=False)
    monkeypatch.delenv("CSO_RUN_DIR", raising=False)
    dw_warnings(clear=True)
    return tmp_path / "raw" / "_apis" / "csv"


def test_the_age_is_whole_days_never_negative_and_unknown_without_a_time():
    assert dw_api._age_days(ago(3)) == 3 and dw_api._age_days(ago(0)) == 0
    assert dw_api._age_days(ago(-5)) == 0
    assert dw_api._age_days(None) is None and dw_api._age_days("last week") is None


@pytest.mark.parametrize("setting, limit", [
    (None, None), (365, 365), ({"csv": 0}, 0), ({"csv": 12.5}, 12.5), ({"uis": 1}, None)])
def test_the_forms_of_the_limit(apis, setting, limit):
    _state.dw_fetch_max_age = setting
    assert dw_api._fetch_max_age("csv", "x") == limit


@pytest.mark.parametrize("name, bad", [("dw_fetch_max_age", -1), ("dw_fetch_max_age", {"csv": "a year"}),
                                       ("dw_fetch_max_age", "365 days"), ("dw_fetch_max_spread", -1), ("dw_fetch_max_spread", [1, 2])])
def test_a_setting_that_is_no_number_of_days_stops_by_name(apis, name, bad):
    put(apis, "k.csv", 1, 3)
    setattr(_state, name, bad)
    with pytest.raises((TypeError, ValueError), match=f"The setting {name} is not a number of days"):
        dw_api_fetch("csv", "k")


def test_the_warning_gives_the_age_the_limit_and_the_way_out(apis):
    put(apis, "k.csv", 1, 400)
    _state.dw_fetch_max_age = {"csv": 365}
    dw_api_fetch("csv", "k")
    w = dw_warnings().iloc[0]
    assert w["code"] == "FETCH_OLD"
    assert "The frozen copy of csv/k is 400 days old, and the project's limit for csv is 365." in w["message"]
    assert "overwrite=True" in w["fix"]


def test_a_copy_as_old_as_the_limit_is_not_too_old(apis):
    put(apis, "k.csv", 1, 365)
    _state.dw_fetch_max_age = 365
    dw_api_fetch("csv", "k")
    assert dw_warnings().empty


def test_a_run_lists_a_copy_once_and_says_once_that_the_dates_are_mixed(apis, tmp_path, monkeypatch):
    for k, d in (("a", 400), ("b", 100), ("c", 1)):
        put(apis, f"{k}.csv", k, d)
    (tmp_path / "run").mkdir()
    monkeypatch.setenv("CSO_RUN_DIR", str(tmp_path / "run"))
    for k in ("a", "a", "b", "c"):
        dw_api_fetch("csv", k)
    lines = [json.loads(x) for x in (tmp_path / "run" / "fetches.jsonl").read_text(encoding="utf-8").splitlines()]
    assert [x["fetch_key"] for x in lines] == ["a", "b", "c"]
    w = dw_warnings()
    assert w["code"].tolist() == ["FETCH_DATES_MIXED"]
    assert "fetched 300 days apart: a on " in w["message"][0]


def behind(folder, *inputs):
    """A file to publish whose record names ``inputs`` as (file, SHA-256)."""
    folder.mkdir(parents=True, exist_ok=True)
    body = b"id,v\nx,1\n"
    (folder / "out.csv").write_bytes(body)
    (folder / "out.csv.provenance.json").write_text(json.dumps(
        {"user": "ana", "sha256": hashlib.sha256(body).hexdigest(),
         "metadata": {"inputs": [{"file": f, "sha256": s} for f, s in inputs]}}), encoding="utf-8")
    return folder / "out.csv"


def publish(path, **kw):
    return dw_publish(path, "IND", "2026", "s1", **kw)


def test_the_copy_behind_a_file_is_the_one_with_its_sha256_also_one_that_was_replaced(apis, tmp_path):
    new = put(apis, "k.csv", 2, 5)
    old = put(apis / "_superseded", "k__20251101T000000Z__aaaaaaaa.csv", 1, 400)
    f = behind(tmp_path / "wrk" / "s1", ("k.csv", new))
    _state.dw_fetch_max_age = 365
    assert publish(f)["codes"] == []
    behind(tmp_path / "wrk" / "s1", ("C:\\somewhere\\k.csv", old.upper()))
    assert publish(f)["codes"] == ["FETCH_OLD"]
    behind(tmp_path / "wrk" / "s1", ("k.csv", "0" * 64))
    assert publish(f)["codes"] == []


def kept(tmp_path):
    """The publication record that a publisher's session left."""
    return json.loads(next((tmp_path / "records").rglob("publish/out.csv.json")).read_text(encoding="utf-8"))


def test_a_copy_is_found_by_its_kept_name_in_a_folder_of_the_key_and_when_only_a_replaced_one_is_left(apis, tmp_path):
    name = "k__20251101T000000Z__aaaaaaaa.csv"
    a = put(apis / "_superseded", name, 1, 400)
    b = put(apis / "sub" / "deep", "k.csv", 2, 500)
    f = behind(tmp_path / "wrk" / "s1", (name, a), ("k.csv", a), ("k.csv", b))
    _state.dw_fetch_max_age, _state.dw_fetch_max_spread = 365, 1000
    _state.dw_mode, _state.dw_apis_allowed = "publisher", False
    assert publish(f, acknowledge="FETCH_OLD")["codes"] == []
    assert [(x["api"], x["fetch_key"], x["age_days"]) for x in kept(tmp_path)["fetches"]] == [
        ("csv", "k", 400), ("csv", "sub/deep/k", 500)]


def test_a_fetch_that_the_deposit_does_not_have_is_listed_without_a_time(apis, tmp_path):
    put(apis, "other.csv", 1, 1)
    f = behind(tmp_path / "wrk" / "s1", ("raw/_apis/csv/sub/k.csv", "0" * 64))
    _state.dw_mode, _state.dw_apis_allowed = "publisher", False
    assert publish(f)["codes"] == []
    assert kept(tmp_path)["fetches"] == [{"api": "csv", "fetch_key": "sub/k"}]


def test_a_raw_data_folder_that_is_not_there_stops_the_publisher(apis, tmp_path):
    f = behind(tmp_path / "wrk" / "s1", ("k.csv", "0" * 64))
    _state.dw_mode, _state.dw_apis_allowed = "publisher", False
    with pytest.raises(DwError, match="the deposit's raw data folder was not found") as e:
        publish(f, acknowledge="FETCH_OLD")
    assert e.value.code == "PUBLISH_NOT_CHECKED"
    assert kept(tmp_path)["fetches"] is None
    report = next((tmp_path / "records").rglob("report_publisher.md")).read_text(encoding="utf-8")
    assert "- out.csv: not known, the deposit's raw data folder was not found." in report


def test_without_a_raw_data_folder_in_the_project_only_a_named_fetch_stops(apis, tmp_path):
    _state.teamsRawDataCanonical = None
    f = behind(tmp_path / "wrk" / "s1", ("survey.csv", "0" * 64))
    assert publish(f)["codes"] == []
    behind(tmp_path / "wrk" / "s1", ("raw/_apis/csv/k.csv", "0" * 64))
    assert publish(f)["codes"] == ["PUBLISH_NOT_CHECKED"]


def test_both_settings_are_checked_with_one_fetch_behind_the_file(apis, tmp_path):
    f = behind(tmp_path / "wrk" / "s1", ("k.csv", put(apis, "k.csv", 1, 3)))
    _state.dw_fetch_max_spread = -1
    with pytest.raises((TypeError, ValueError), match="The setting dw_fetch_max_spread is not a number of days"):
        publish(f)


def test_a_broken_line_in_the_list_of_a_run_is_left_out(apis, tmp_path, monkeypatch):
    put(apis, "k.csv", 1, 3)
    (tmp_path / "run").mkdir()
    (tmp_path / "run" / "fetches.jsonl").write_bytes(b'{"api": "csv", "fetch\n\xff\xfe\n')
    monkeypatch.setenv("CSO_RUN_DIR", str(tmp_path / "run"))
    dw_api_fetch("csv", "k")
    assert [x["fetch_key"] for x in dw_io._run_lines(str(tmp_path / "run"), "fetches.jsonl")] == ["k"]


def test_a_publisher_is_told_how_to_accept_and_the_producer_only_warned(apis, tmp_path):
    f = behind(tmp_path / "wrk" / "s1", ("k.csv", put(apis, "k.csv", 1, 400)))
    _state.dw_fetch_max_age = {"csv": 365}
    assert publish(f)["codes"] == ["FETCH_OLD"]
    _state.dw_mode, _state.dw_apis_allowed = "publisher", False
    with pytest.raises(DwError, match="acknowledge") as e:
        publish(f)
    assert e.value.code == "FETCH_OLD"
    assert publish(f, acknowledge="FETCH_OLD")["codes"] == []


@pytest.mark.parametrize("bad", ["PUBLISH_COPIES_DIFFER", ["FETCH_OLD", "x"], 1])
def test_only_the_two_age_codes_can_be_accepted(apis, tmp_path, bad):
    f = behind(tmp_path / "wrk" / "s1")
    with pytest.raises((TypeError, ValueError), match="acknowledge cannot accept"):
        publish(f, acknowledge=bad)
