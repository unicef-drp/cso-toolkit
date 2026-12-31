"""One current-user order everywhere: USERNAME, LOGNAME, USER, LNAME, then the
operating system's user (step 4, decision 3,
docs/qa-audit-2026-12-05/decisions.md). Mirror of
r/tests/testthat/test-current-user-order.R. The profile's user block is
tested in test_profile_user_block.py.
"""

from __future__ import annotations

import getpass
import importlib
import json
import os
from pathlib import Path

import cso_toolkit as m

# The package exports functions named like some of its modules, so import
# the modules themselves.
cso_toolkit_sync = importlib.import_module("cso_toolkit.cso_toolkit_sync")
dw_io = importlib.import_module("cso_toolkit.dw_io")
dw_project = importlib.import_module("cso_toolkit.dw_project")

NAMES = ("USERNAME", "LOGNAME", "USER", "LNAME")


def _env(monkeypatch, **given):
    for k in NAMES:
        monkeypatch.setenv(k, given.get(k, ""))


def test_pulled_by_takes_logname_before_user(monkeypatch):
    _env(monkeypatch, LOGNAME="lg", USER="us", LNAME="ln")
    assert dw_project._current_user() == "lg"
    assert cso_toolkit_sync._cso_user() == "lg"
    _env(monkeypatch, LNAME="ln")
    assert cso_toolkit_sync._cso_user() == "ln"


def test_pulled_by_falls_back_to_the_os_user(monkeypatch):
    _env(monkeypatch)
    monkeypatch.setattr(getpass, "getuser", lambda: "osuser")
    assert cso_toolkit_sync._cso_user() == "osuser"


def test_with_no_variable_and_no_password_database_the_os_login_is_used(monkeypatch):
    # #320: on Windows getpass.getuser() fails when no variable is set (no
    # pwd module); R falls back to Sys.info()[["user"]], Python to
    # os.getlogin().
    _env(monkeypatch)

    def _no_pwd():
        raise ImportError("No module named 'pwd'")

    monkeypatch.setattr(getpass, "getuser", _no_pwd)
    monkeypatch.setattr(os, "getlogin", lambda: "oslogin")
    assert dw_project._current_user() == "oslogin"
    assert cso_toolkit_sync._cso_user() == "oslogin"

    def _no_login():
        raise OSError("no controlling terminal")

    monkeypatch.setattr(os, "getlogin", _no_login)
    assert dw_project._current_user() == ""
    assert cso_toolkit_sync._cso_user() == "unknown"


def test_frozen_url_sidecar_records_the_same_user(monkeypatch, tmp_path):
    _env(monkeypatch, LOGNAME="lg", USER="us")
    f = tmp_path / "frozen.csv"
    f.write_text("a,b\n", encoding="utf-8")
    dw_io._write_remote_provenance("https://example.com/frozen.csv", str(f))
    prov = json.loads(Path(f"{f}.provenance.json").read_text(encoding="utf-8"))
    assert prov["fetched_by"] == "lg"


def test_frozen_url_sidecar_survives_no_user_at_all(monkeypatch, tmp_path):
    # getpass.getuser() raises when no variable is set and there is no
    # password database (Windows); with no OS login either, the sidecar then
    # records "".
    _env(monkeypatch)

    def _no_user():
        raise OSError("no user")

    monkeypatch.setattr(getpass, "getuser", _no_user)
    monkeypatch.setattr(os, "getlogin", _no_user)
    f = tmp_path / "frozen.csv"
    f.write_text("a,b\n", encoding="utf-8")
    dw_io._write_remote_provenance("https://example.com/frozen.csv", str(f))
    prov = json.loads(Path(f"{f}.provenance.json").read_text(encoding="utf-8"))
    assert prov["fetched_by"] == ""


def test_report_preamble_and_generated_headers_name_the_same_user(monkeypatch, tmp_path):
    _env(monkeypatch, LOGNAME="lg", USER="us")
    f = tmp_path / "in.csv"
    f.write_text("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE\nAAA,2019,ED_1,12.5\n",
                 encoding="utf-8")
    m.dw_generate_markdown_report(f, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE",
                               output_path=tmp_path)
    assert "- **User**: lg" in (tmp_path / "in.md").read_text(encoding="utf-8").splitlines()

    s = m.dw_create_sector_script("Water", "ws", base_dir=tmp_path)
    assert "Author   : lg" in Path(s).read_text(encoding="utf-8").splitlines()

    p = m.dw_profile_create("proj-x", output_path=tmp_path)
    assert "Author : lg" in Path(p).read_text(encoding="utf-8").splitlines()


def test_report_preamble_and_sector_script_survive_no_user_at_all(monkeypatch, tmp_path):
    # Review of #311: both took os.environ["USERNAME"] or getpass.getuser(),
    # which raises when no variable is set and there is no password
    # database (Windows); they now use _current_user(), which gives "".
    _env(monkeypatch)

    def _no_user():
        raise OSError("no user")

    monkeypatch.setattr(getpass, "getuser", _no_user)
    monkeypatch.setattr(os, "getlogin", _no_user)
    f = tmp_path / "in.csv"
    f.write_text("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE\nAAA,2019,ED_1,12.5\n",
                 encoding="utf-8")
    m.dw_generate_markdown_report(f, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE",
                               output_path=tmp_path)
    assert "- **User**: " in (tmp_path / "in.md").read_text(encoding="utf-8").splitlines()
    s = m.dw_create_sector_script("Water", "ws", base_dir=tmp_path)
    assert Path(s).exists()
