"""dw_is_canonical: the same rules as R's (r/tests/testthat/test-dw_io-canonical.R).

Besides the three Teams canonical roots, R treats two more places as
canonical, and Python now does too:

* the Z: copy (``dwZDrive``), an exact copy of the Teams deposit, so
  ``dw_use`` reads an explicit Z: path in place rather than looking for a
  repo-local copy (classification only: ``dw_verify_z`` compares a Teams
  path with its Z: copy, not a Z: path with Teams);
* the OneDrive-synced Teams library (``.../UNICEF/<team> - Documents/
  060.DW-MASTER/...``), which a profile may not name as a canonical root
  (#54: reviewer runs overwrote canonical files through that path).
"""
from __future__ import annotations

import pytest

from cso_toolkit import _state
from cso_toolkit import dw_is_canonical

KEYS = ("teamsWrkDataCanonical", "teamsRawDataCanonical", "teamsFolderCanonical", "dwZDrive")


@pytest.fixture
def roots(monkeypatch):
    def set_roots(**kv):
        for k in KEYS:
            monkeypatch.setattr(_state, k, kv.get(k), raising=False)
    set_roots()
    return set_roots


def test_no_canonical_roots_means_false(roots):
    assert dw_is_canonical("/data/wrk/ed/x.csv") is False


def test_the_root_itself_and_its_descendants(roots):
    roots(teamsWrkDataCanonical="/data/wrk-can", teamsRawDataCanonical="/data/raw-can")
    assert dw_is_canonical("/data/wrk-can") is True
    assert dw_is_canonical("/data/wrk-can/ed/x.csv") is True
    assert dw_is_canonical("/data/raw-can/ed/x.csv") is True


def test_siblings_of_a_root_do_not_match(roots):
    roots(teamsWrkDataCanonical="/data/wrk-can/")
    assert dw_is_canonical("/data/wrk-canary/ed/x.csv") is False
    assert dw_is_canonical("/data/wrk-canopen") is False
    assert dw_is_canonical("/data/wrk-can/ed/x.csv") is True


def test_a_teams_folder_canonical_root_alone(roots):
    # QA audit io-core gap 19: the third Teams root on its own.
    roots(teamsFolderCanonical="/data/can")
    assert dw_is_canonical("/data/can/ed/x.csv") is True
    assert dw_is_canonical("/data/can-other/x.csv") is False


def test_the_z_copy_is_canonical(roots):
    roots(dwZDrive="/data/zmirror/060.DW-MASTER")
    assert dw_is_canonical("/data/zmirror/060.DW-MASTER") is True
    assert dw_is_canonical("/data/zmirror/060.DW-MASTER/ed/x.csv") is True
    assert dw_is_canonical("/data/zmirror/060.DW-MASTER-other/x.csv") is False


@pytest.mark.parametrize("path", [
    "C:/Users/someone/UNICEF/DW Team - Documents/060.DW-MASTER/01_dw_prep/x.csv",
    "C:\\Users\\someone\\UNICEF\\DW Team - Documents\\060.DW-MASTER\\x.csv",
])
def test_the_onedrive_synced_teams_library_is_canonical(roots, path):
    assert dw_is_canonical(path) is True


def test_a_similar_onedrive_folder_is_not(roots):
    assert dw_is_canonical(
        "C:/Users/someone/UNICEF/DW Team - Documents/060.DW-MASTER-copy/x.csv") is False
