"""dw_save gives the Teams mirror the same ``.gz`` name as the primary (#25).

The mirror paths were worked out before ``.gz`` was added to the path, so a
compressed producer save wrote gzip bytes to ``canonical/.../out.csv`` and
the overwrite check looked for that bare name. R fixed the order in #25;
these mirror r/tests/testthat/test-dw_io-compress-mirror.R.
"""

from __future__ import annotations

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state


@pytest.fixture
def producer(tmp_path, monkeypatch):
    primary, canonical = tmp_path / "primary", tmp_path / "canonical"
    primary.mkdir()
    canonical.mkdir()
    for key, value in {
        "dw_mode": "producer", "dw_apis_allowed": None,
        "teamsWrkData": str(primary), "teamsWrkDataCanonical": str(canonical),
        "teamsFolder": str(primary), "teamsFolderCanonical": str(canonical),
        "teamsRawData": None, "teamsRawDataCanonical": None,
        "dw_z_available": False, "dwZDrive": "",
        "dw_collaboration_model": "single-producer",
        "dw_session_start": "2000-01-01T00:00:00+0000",
    }.items():
        monkeypatch.setattr(_state, key, value, raising=False)
    return primary, canonical


def test_mirror_carries_gz_when_compress_is_true(producer):
    primary, canonical = producer
    out = m.dw_save(pd.DataFrame({"a": [1, 2, 3]}), path=str(primary / "sector" / "out.csv"),
                    compress=True)
    assert str(out).endswith(".csv.gz")
    assert (canonical / "sector" / "out.csv.gz").exists()
    assert not (canonical / "sector" / "out.csv").exists()
    assert (canonical / "sector" / "out.csv.gz").read_bytes()[:2] == b"\x1f\x8b"


def test_mirror_keeps_gz_when_the_path_ends_in_gz(producer):
    primary, canonical = producer
    out = m.dw_save(pd.DataFrame({"x": [1, 2, 3]}),
                    path=str(primary / "sector" / "explicit.csv.gz"))
    assert str(out).endswith(".csv.gz")
    assert (canonical / "sector" / "explicit.csv.gz").exists()


def test_overwrite_check_sees_the_gz_mirror(producer):
    primary, canonical = producer
    (canonical / "sector").mkdir()
    (canonical / "sector" / "collide.csv.gz").write_bytes(b"deposit")
    with pytest.raises(FileExistsError, match=r"collide\.csv\.gz"):
        m.dw_save(pd.DataFrame({"a": [1]}), path=str(primary / "sector" / "collide.csv"),
                  compress=True)
    assert (canonical / "sector" / "collide.csv.gz").read_bytes() == b"deposit"
    assert not (primary / "sector" / "collide.csv.gz").exists()
