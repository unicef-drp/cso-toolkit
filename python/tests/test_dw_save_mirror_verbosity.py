"""dw_save's mirror messages follow the session verbosity (#412).

Python's ``dw_save`` logs the Teams and Z: mirror lines at INFO through the
``cso_toolkit`` logger, whose level ``dw_verbosity()`` sets, so
``dw_verbosity(False)`` silences them; a failed mirror copy still warns.
Mirror: r/tests/testthat/test-dw_io-mirror-verbosity.R.
"""

from __future__ import annotations

import logging

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state


@pytest.fixture
def producer(tmp_path, monkeypatch):
    primary, canonical, zdir = tmp_path / "primary", tmp_path / "canonical", tmp_path / "z"
    for d in (primary, canonical, zdir):
        d.mkdir()
    for key, value in {
        "dw_mode": "producer", "dw_apis_allowed": None,
        "teamsWrkData": str(primary), "teamsWrkDataCanonical": str(canonical),
        "teamsFolder": str(primary), "teamsFolderCanonical": str(canonical),
        "teamsRawData": None, "teamsRawDataCanonical": None,
        "dw_z_available": True, "dwZDrive": str(zdir),
        "dw_collaboration_model": "single-producer",
        "dw_session_start": "2000-01-01T00:00:00+0000",
        "dw_verbose": None, "dw_debug": None,
    }.items():
        monkeypatch.setattr(_state, key, value, raising=False)
    logger = logging.getLogger("cso_toolkit")
    level = logger.level
    yield primary, canonical, zdir
    logger.setLevel(level)


def _mirror_lines(caplog):
    return [r.getMessage() for r in caplog.records if "mirror ->" in r.getMessage()]


def test_reg_412_mirror_lines_follow_dw_verbosity(producer, caplog):
    primary, canonical, zdir = producer
    df = pd.DataFrame({"a": [1, 2]})

    m.dw_verbosity(False)
    caplog.clear()
    m.dw_save(df, path=str(primary / "s" / "q.csv"))
    assert _mirror_lines(caplog) == []
    assert (canonical / "s" / "q.csv").exists()
    assert (zdir / "s" / "q.csv").exists()

    m.dw_verbosity(True)
    caplog.clear()
    m.dw_save(df, path=str(primary / "s" / "l.csv"))
    lines = _mirror_lines(caplog)
    assert any("Teams mirror ->" in x for x in lines)
    assert any("Z: mirror ->" in x for x in lines)


def test_reg_412_canonical_write_mirrors_to_z_quietly(producer, caplog):
    primary, canonical, zdir = producer
    m.dw_verbosity(False)
    caplog.clear()
    m.dw_save(pd.DataFrame({"a": [1]}), path=str(canonical / "s" / "c.csv"),
              allow_canonical_write=True)
    assert _mirror_lines(caplog) == []
    assert (zdir / "s" / "c.csv").exists()


def test_reg_412_failed_mirror_still_warns(producer, caplog, monkeypatch):
    primary, canonical, zdir = producer
    blocker = canonical.parent / "blocker"
    blocker.write_text("not a folder")
    monkeypatch.setattr(_state, "teamsWrkDataCanonical", str(blocker / "canonical"))
    monkeypatch.setattr(_state, "teamsFolderCanonical", str(blocker / "canonical"))
    m.dw_verbosity(False)
    caplog.clear()
    with pytest.warns(UserWarning, match="Teams mirror FAILED"):
        m.dw_save(pd.DataFrame({"a": [1]}), path=str(primary / "s" / "f.csv"))
    assert _mirror_lines(caplog) == []
