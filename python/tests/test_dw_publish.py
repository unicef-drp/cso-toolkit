"""Tests for dw_publish() (dry run only, #15; the publisher's check, #604).
Mirror of r/tests/testthat/test-dw_publish.R and the parity cases
publish_dry_run, publish_check and publish_report."""
from __future__ import annotations

import hashlib
import importlib
import importlib.util
import json
import re
import warnings
from pathlib import Path
from types import SimpleNamespace

import pandas as pd
import pytest

from cso_test_helpers import assert_envelope
from cso_toolkit import (_state, dw_api_fetch, dw_download_raw, dw_publish, dw_require_no_api, dw_save, dw_stage,
                         dw_toolkit_version, dw_use)


@pytest.fixture
def artifact(tmp_path):
    p = tmp_path / "artifact.csv"
    p.write_bytes(b"a,b\n1,2\n")
    _state.configure(dw_mode="producer")
    return p


def test_reviewer_mode_is_refused_before_any_file_is_read():
    _state.configure(dw_mode="reviewer")
    with pytest.raises(PermissionError) as e:
        dw_publish("/nonexistent/should_not_be_read.csv", "U5MR", "2025", "hva")
    assert "Reviewer mode" in assert_envelope(e.value, "dw_publish")


@pytest.mark.filterwarnings("ignore:.*PUBLISH_NOT_CHECKED")
def test_a_dry_run_returns_the_payload_and_submits_nothing(artifact, capsys):
    out = dw_publish(artifact, indicator="IND_X", vintage="2026-01", sector="ws")
    assert list(out) == ["submission_id", "status", "response_body", "idempotent", "decision", "codes", "report"]
    assert out["codes"] == ["PUBLISH_NOT_CHECKED"] and out["report"] is None    # no place in a deposit
    assert out["status"] == "dry_run" and out["submission_id"] is None and out["idempotent"] is None
    b = out["response_body"]
    assert list(b) == ["path", "indicator", "vintage", "sector", "endpoint", "sha256", "bytes",
                       "built_at", "built_by", "toolkit"]
    assert b["path"] == str(artifact)
    assert (b["indicator"], b["vintage"], b["sector"], b["endpoint"]) == ("IND_X", "2026-01", "ws", "helix")
    assert b["sha256"] == hashlib.sha256(b"a,b\n1,2\n").hexdigest()
    assert b["bytes"] == 8
    assert re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z", b["built_at"])
    assert b["toolkit"] == dw_toolkit_version()
    assert "DRY RUN" in capsys.readouterr().out


@pytest.mark.parametrize("kwargs, word", [
    ({"indicator": "", "vintage": "2025", "sector": "hva"}, "Empty"),
    ({"vintage": "2025", "sector": "hva"}, "Missing"),
    ({}, "Missing"),
    ({"indicator": "U5MR", "vintage": "2025", "sector": ["ws", "nt"]}, "single strings"),
])
def test_missing_empty_or_list_arguments_are_refused(artifact, kwargs, word):
    with pytest.raises(ValueError) as e:
        dw_publish(artifact, **kwargs)
    assert word in assert_envelope(e.value, "dw_publish")


def test_a_missing_file_or_a_folder_is_refused(artifact):
    for p in (artifact.parent / "absent.csv", artifact.parent):
        with pytest.raises(FileNotFoundError) as e:
            dw_publish(p, "IND_X", "2026-01", "ws")
        assert "not found" in assert_envelope(e.value, "dw_publish")


def test_another_endpoint_and_a_live_submission_are_refused(artifact):
    with pytest.raises(ValueError) as e:
        dw_publish(artifact, "IND_X", "2026-01", "ws", endpoint="sdmx")
    assert "Unsupported endpoint" in assert_envelope(e.value, "dw_publish")
    with pytest.raises(PermissionError) as e:
        dw_publish(artifact, "IND_X", "2026-01", "ws", dry_run=False)
    assert "Only a publisher" in assert_envelope(e.value, "dw_publish")


@pytest.mark.filterwarnings("ignore:.*PUBLISH_NOT_CHECKED")
def test_follows_the_verbosity_switch(artifact, capsys):
    dw_publish(artifact, "IND_X", "2026-01", "ws", verbose=False)
    assert capsys.readouterr().out == ""
    _state.dw_verbose = False
    dw_publish(artifact, "IND_X", "2026-01", "ws")
    assert capsys.readouterr().out == ""
    dw_publish(artifact, "IND_X", "2026-01", "ws", debug=True)
    assert "[cso_toolkit.dw_publish:debug]" in capsys.readouterr().out


# The check of the two places (#604)

@pytest.fixture
def project(tmp_path):
    """Makes a project with a file and its record in the deposit and on Z:."""
    n = 0

    def make():
        nonlocal n
        n += 1
        d = tmp_path / str(n)
        wrk, raw = d / "teams/01/wrk", d / "teams/01/raw"
        for f in (wrk / "s1/sub", raw, d / "z/01/wrk", d / "sand/wrk/s1/sub"):
            f.mkdir(parents=True)
        _state.configure(dw_mode="producer", teamsFolder=str(d / "teams"), teamsFolderCanonical=str(d / "teams"),
                         teamsWrkData=str(wrk), teamsWrkDataCanonical=str(wrk), teamsRawData=str(raw),
                         teamsRawDataCanonical=str(raw), dwZDrive=str(d / "z"), dw_z_available=True,
                         dw_records_dir=str(d / "records"))
        x = wrk / "s1/sub/x.csv"
        dw_save(pd.DataFrame({"v": [1]}), str(x))
        return SimpleNamespace(dir=d, teams=x, z=d / "z/01/wrk/s1/sub/x.csv",
                               record=d / "records/s1/publish/sub/x.csv.json", report=d / "records/s1/report_publisher.md")
    return make


def side(p):
    return Path(f"{p}.provenance.json")


def publish(path, mode="publisher", **kwargs):
    _state.configure(dw_mode=mode)
    return dw_publish(str(path), "U5MR", "2025", "hva", verbose=False, **kwargs)


def lines(p):
    return Path(p).read_text(encoding="utf-8").splitlines()


def stopped(x, code, text):
    with pytest.raises(RuntimeError) as e:
        publish(x.teams)
    assert e.value.code == code and text in str(e.value)
    kept = json.loads(x.record.read_text(encoding="utf-8"))
    assert kept["decision"] == "stopped" and code in kept["codes"]
    assert f"**Decision:** stopped: {', '.join(kept['codes'])}" in lines(x.report)
    # A producer sees the same as warnings, and the dry run goes on
    if x.teams.exists():
        with pytest.warns(UserWarning, match=code):
            out = publish(x.teams, "producer")
        assert out["status"] == "dry_run" and out["codes"] == kept["codes"] and out["report"] is None


def test_only_a_publisher_may_submit_and_the_submission_is_not_there_yet(project):
    x = project()
    with pytest.raises(PermissionError, match="Only a publisher session submits"):
        publish(x.teams, "producer", dry_run=False)
    with pytest.raises(NotImplementedError, match="issues/15"):
        publish(x.teams, dry_run=False)
    assert x.record.exists()


def test_a_file_in_both_places_is_ready_and_the_record_and_report_are_kept(project):
    x = project()
    out = publish(x.teams)
    assert out["decision"] == "ready" and out["codes"] == [] and Path(out["report"]) == x.report
    kept = json.loads(x.record.read_text(encoding="utf-8"))
    assert (kept["file"], kept["same"], kept["record_describes_file"], kept["review"]) == (
        "sub/x.csv", "yes", "yes", "no review found")
    assert kept["sha256"] == hashlib.sha256(x.teams.read_bytes()).hexdigest()
    report = lines(x.report)
    assert "**Decision:** ready" in report and report[-1] == "Nothing."
    assert "**Script rerun:** no (the check reads the two places)" in report
    # The same answer by the path on Z: and by the path in the project
    assert publish(x.z)["decision"] == "ready"
    _state.configure(teamsWrkData=str(x.dir / "sand/wrk"))
    assert publish(x.dir / "sand/wrk/s1/sub/x.csv")["response_body"]["sha256"] == kept["sha256"]
    # No data and no record is written in the two places
    assert [sum(f.is_file() for f in (x.dir / p).rglob("*")) for p in ("teams", "z")] == [2, 2]


def test_the_mark_of_a_copy_a_review_added_is_not_a_difference(project):
    x = project()
    rec = json.loads(side(x.z).read_text(encoding="utf-8"))
    rec["z_copy"] = {"what": "copied", "dw_mode": "reviewer"}
    side(x.z).write_text(json.dumps(rec), encoding="utf-8")
    assert publish(x.teams)["decision"] == "ready"
    rec["user"] = "someone else"
    side(x.z).write_text(json.dumps(rec), encoding="utf-8")
    stopped(x, "PUBLISH_COPIES_DIFFER", "different records of s1/sub/x.csv")


def test_what_is_missing_or_different_stops_a_publisher_and_warns_a_producer(project):
    x = project()
    x.z.unlink()
    stopped(x, "PUBLISH_FILE_MISSING", "s1/sub/x.csv is not on Z:")
    x = project()
    x.teams.unlink()
    stopped(x, "PUBLISH_FILE_MISSING", "s1/sub/x.csv is not in the deposit")
    x = project()
    side(x.z).unlink()
    stopped(x, "PUBLISH_RECORD_MISSING", "the record of s1/sub/x.csv is not on Z:")
    x = project()
    x.z.write_text("changed")
    stopped(x, "PUBLISH_COPIES_DIFFER", "different versions of s1/sub/x.csv")
    x = project()
    _state.configure(dw_z_available=False)
    stopped(x, "PUBLISH_NOT_CHECKED", "Z: cannot be reached")
    x = project()
    x.z.unlink()
    side(x.z).unlink()
    with pytest.raises(RuntimeError, match="is not on Z:; the record of") as e:    # the first one stops, and names both
        publish(x.teams)
    assert e.value.code == "PUBLISH_FILE_MISSING"


def test_a_session_that_names_no_z_is_checked_in_the_deposit_only(project):
    x = project()
    _state.configure(dwZDrive=None, dw_z_available=None)
    out = publish(x.teams)
    assert out["decision"] == "ready"
    assert any("| found | found | no Z: | no Z: | no Z: |" in line for line in lines(out["report"]))
    # A profile that names one which is not connected is another matter
    _state.configure(dw_z_available=False)
    with pytest.raises(RuntimeError, match="PUBLISH_NOT_CHECKED"):
        publish(x.teams)


def test_the_report_names_the_review_of_this_version_of_the_file(project):
    from cso_toolkit.dw_review import _STATUSES
    x = project()
    sha = hashlib.sha256(x.teams.read_bytes()).hexdigest()
    status = list(_STATUSES)[0]
    review = x.report.parent / "review.yml"
    review.parent.mkdir(parents=True, exist_ok=True)

    def write(s):
        review.write_text(f'files:\n  "sub/x.csv":\n    status: "{status}"\n    producer: "p"\n    reviewer: "r"\n'
                          f'    deposited:\n      sha256: "{s}"\n      rows: 1\n', encoding="utf-8")
    write(sha)
    assert f"- sub/x.csv: {status}, by r" in lines(publish(x.teams)["report"])
    write("0" * 64)
    assert "- sub/x.csv: of another version, by r" in lines(publish(x.teams)["report"])


def test_a_file_that_is_not_the_one_its_record_describes_stops(project):
    x = project()
    for f in (x.teams, x.z):
        f.write_text("v\n9\n")
    stopped(x, "PUBLISH_RECORD_DIFFERS", "s1/sub/x.csv is not the file its record describes")
    assert "## Records that do not describe their file" in lines(x.report)


@pytest.mark.parametrize("name, office", [("a.xlsx", True), ("a.XLSM", True), ("a.docx", True), ("a.pptx", True),
                                          ("a.xls", True), ("a.csv", False), ("a.xlsx.csv", False), ("xlsx", False)])
def test_an_office_file_is_told_by_its_name(name, office):
    office_files = importlib.import_module("cso_toolkit.dw_publish")._OFFICE
    assert bool(office_files.search(name)) is office


def test_a_publisher_writes_no_data_and_an_unknown_mode_stops(project):
    x = project()
    new, one = x.dir / "n.csv", pd.DataFrame({"v": [2]})
    _state.configure(dw_mode="publisher", dw_apis_allowed=True)
    assert dw_use(str(x.teams))["v"].tolist() == [1]
    for call in (lambda: dw_save(one, str(new)), lambda: dw_download_raw("https://example.org/a.zip", "a.zip"),
                 lambda: dw_api_fetch("wb", fetch_key="none", indicator="X", overwrite=True)):
        with pytest.raises(PermissionError) as e:
            call()
        assert e.value.code == "WRITE_NOT_ALLOWED"
    with pytest.raises(PermissionError, match="Publisher mode"):
        dw_api_fetch("wb", fetch_key="none", indicator="X")
    with pytest.raises(PermissionError, match="Publisher mode"):
        dw_require_no_api()
    _state.configure(dw_mode="reviewr")
    for call in (lambda: dw_use(str(x.teams)), lambda: dw_save(one, str(new)), lambda: dw_stage(str(x.teams)),
                 lambda: publish(x.teams, "reviewr"), lambda: dw_api_fetch("wb", fetch_key="none", indicator="X")):
        with pytest.raises(ValueError, match='Unknown dw_mode "reviewr"'):
            call()
    assert not new.exists()


def test_a_session_that_says_nothing_of_z_names_no_z():
    # The defaults of the module, not of the session the other tests set up.
    spec = importlib.util.spec_from_file_location("fresh_state", _state.__file__)
    fresh = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fresh)
    assert fresh.dwZDrive is None and fresh.dw_z_available is None
