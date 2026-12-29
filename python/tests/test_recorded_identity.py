"""The name the toolkit records (#261): the identity a user chose, else the
login; and ``written_with``, what wrote each file (#600). The login still
selects the user's block of ``user_config.yml``. Mirror:
``r/tests/testthat/test-recorded_identity.R``.
"""
from __future__ import annotations

import json
import os
import platform
import runpy

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_toolkit.dw_io import _write_remote_provenance
from cso_toolkit.dw_project import _login

LOGIN = "zq_login"
ID = "Data team"


@pytest.fixture(autouse=True)
def session(monkeypatch, tmp_path):   # tmp_path first: its folder is named after the user
    for key in ("dw_mode", "teamsWrkDataCanonical", "teamsRawDataCanonical", "teamsFolderCanonical",
                "dwZDrive", "rootFolder", "dw_project_file", "dw_session_start"):
        monkeypatch.setattr(_state, key, None, raising=False)
    monkeypatch.setattr(_state, "dw_collaboration_model", "single-producer", raising=False)
    monkeypatch.setattr(_state, "dw_z_available", False, raising=False)
    monkeypatch.setenv("USERNAME", LOGIN)
    # setenv first: the profile test writes the variable itself, and this restores it.
    monkeypatch.setenv("CSO_USER_ID", "")
    monkeypatch.delenv("CSO_USER_ID")


def sidecar(path) -> dict:
    with open(f"{path}.provenance.json", encoding="utf-8") as f:
        return json.load(f)


def test_the_recorded_name_is_the_identity_when_one_is_set_else_the_login(monkeypatch):
    assert m.dw_current_user() == LOGIN
    monkeypatch.setenv("CSO_USER_ID", f"  {ID} ")
    assert m.dw_current_user() == ID and _login() == LOGIN
    monkeypatch.setenv("CSO_USER_ID", "   ")
    assert m.dw_current_user() == LOGIN


def write_everything(d) -> dict:
    """Everything the toolkit writes that records a user, in one folder."""
    m.dw_save(pd.DataFrame({"a": [1, 2]}), path=str(d / "x.csv"), overwrite=True)
    (d / "src.csv").write_text("a\n1\n", encoding="utf-8")
    _write_remote_provenance("https://example.org/src.csv", str(d / "src.csv"))
    (d / "r.csv").write_text("c,y,i,v\nAFG,2020,X,1\nALB,2021,X,2\n", encoding="utf-8")
    for sub in ("reports", "profile", "scripts"):
        (d / sub).mkdir()
    m.dw_generate_markdown_report(str(d / "r.csv"), "c", "y", "i", "v", output_path=str(d / "reports"))
    m.dw_profile_create("proj-x", output_path=str(d / "profile"))
    m.dw_create_sector_script("Nutrition", "nt", base_dir=str(d / "scripts"))
    (d / "proj" / ".git").mkdir(parents=True)
    m.dw_set_collaboration("multi-producer", root=str(d / "proj"), baseline=False)
    return {p.name: p.read_text(encoding="utf-8") for p in d.rglob("*") if p.is_file()}


def test_with_an_identity_no_file_holds_the_login(tmp_path, monkeypatch):
    monkeypatch.setenv("CSO_USER_ID", ID)
    text = write_everything(tmp_path)
    assert len(text) > 6
    assert [f for f, t in text.items() if LOGIN in t] == []
    assert json.loads(text["x.csv.provenance.json"])["user"] == ID
    assert json.loads(text["src.csv.provenance.json"])["fetched_by"] == ID


def test_without_one_the_same_files_record_the_login(tmp_path):
    text = write_everything(tmp_path)
    assert json.loads(text["x.csv.provenance.json"])["user"] == LOGIN
    assert json.loads(text["src.csv.provenance.json"])["fetched_by"] == LOGIN
    assert sum(LOGIN in t for t in text.values()) > 3


def test_every_sidecar_says_what_wrote_the_file(tmp_path):
    want = {"language": "Python", "version": platform.python_version(), "toolkit": m.dw_toolkit_version()}
    p = tmp_path / "x.csv"
    m.dw_save(pd.DataFrame({"a": [1]}), path=str(p), overwrite=True)
    assert sidecar(p)["written_with"] == want
    assert m.dw_provenance_read(str(p))["written_with"] == want
    _write_remote_provenance("https://example.org/x.csv", str(p))
    assert sidecar(p)["written_with"] == want


def test_setting_the_identity_in_a_multi_producer_project_takes_one_takeover_save(tmp_path, monkeypatch):
    monkeypatch.setattr(_state, "dw_collaboration_model", "multi-producer")
    monkeypatch.setattr(_state, "dw_session_start", "2000-01-01T00:00:00+0000")
    p = tmp_path / "x.csv"

    def save(v, **kw):
        m.dw_save(pd.DataFrame({"a": [v]}), path=str(p), overwrite=True, **kw)

    save(1)
    monkeypatch.setenv("CSO_USER_ID", ID)
    with pytest.raises(Exception, match="takeover=True"):
        save(2)
    save(2, takeover=True)
    assert sidecar(p)["takeover"]["user"] == ID
    save(3)


def test_the_generated_profile_finds_the_block_by_the_login_and_copies_dw_user_id(tmp_path, monkeypatch):
    (tmp_path / ".config").mkdir()
    (tmp_path / ".config" / "user_config.yml").write_text(
        "other:\n  dw_mode: producer\n  dw_user_id: Not mine\n"
        f"{LOGIN}:\n  dw_mode: reviewer\n  dw_user_id: '  {ID} '\n"
        "dw_user_id: Top level\n", encoding="utf-8")
    m.dw_profile_create("proj-x", output_path=str(tmp_path), include_z_drive_check=False)
    monkeypatch.setenv("USERPROFILE", str(tmp_path))
    monkeypatch.chdir(tmp_path)
    ns = runpy.run_path(str(tmp_path / "profile_proj-x.py"))
    assert ns["dw_mode"] == "reviewer"
    assert os.environ["CSO_USER_ID"] == ID and m.dw_current_user() == ID
    monkeypatch.setenv("CSO_USER_ID", "Set by hand")
    runpy.run_path(str(tmp_path / "profile_proj-x.py"))
    assert m.dw_current_user() == "Set by hand"
