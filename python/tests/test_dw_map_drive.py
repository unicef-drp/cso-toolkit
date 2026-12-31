"""Tests for dw_map_drive(). Mirror of r/tests/testthat/test-dw_map_drive.R;
Stata: stata/tests/test_dw_map_drive.do and the parity case map_drive_dryrun.

`net use` and the drive check are replaced, so the tests run on every system
and never map or remove a drive.
"""
from __future__ import annotations

import importlib
import os
import subprocess
import sys
import tempfile
import time

import pytest

from cso_test_helpers import assert_envelope
from cso_toolkit import dw_map_drive

# The package's name dw_map_drive is the function; the module is in sys.modules.
md = importlib.import_module("cso_toolkit.dw_map_drive")


@pytest.fixture
def drives(monkeypatch):
    """letter -> share ("" for a local disk); records the net use calls."""
    state = {"drives": {}, "calls": []}

    def net_use(args):
        state["calls"].append(list(args))
        share = state["drives"].get(args[0])
        if len(args) == 1 and share:
            return ["Local name        ", f"Remote name       {share}", "Resource type     Disk"]
        return ["The network connection could not be found."]

    monkeypatch.setattr(md, "_is_windows", lambda: True)
    monkeypatch.setattr(md, "_drive_available", lambda letter, timeout=3: letter in state["drives"])
    monkeypatch.setattr(md, "_net_use", net_use)
    return state


def test_a_dry_run_builds_the_command_and_maps_nothing(drives, capsys):
    res = dw_map_drive(letter="y", unc=r"\\host\share", dryrun=True)
    assert res == {"status": "dryrun", "letter": "Y:", "unc": r"\\host\share"}
    assert all(len(c) == 1 for c in drives["calls"])          # only the lookup ran
    assert r'[dryrun] net use Y: "\\host\share" /persistent:yes' in capsys.readouterr().out
    dw_map_drive(letter="y", unc=r"\\h\s", persistent=False, dryrun=True)
    assert "/persistent:no" in capsys.readouterr().out


def test_a_letter_with_the_same_share_or_no_share_is_left_alone(drives):
    drives["drives"].update({"C:": "", "Z:": r"\\srv\dw"})
    assert dw_map_drive(letter="c", unc=r"\\h\s", verbose=False)["status"] == "already-mapped"
    assert dw_map_drive(letter="Z:", unc=r"\\srv\dw", verbose=False)["status"] == "already-mapped"


def test_a_letter_mapped_elsewhere_needs_force(drives, capsys):
    drives["drives"]["Z:"] = r"\\other\x"
    with pytest.raises(ValueError) as e:
        dw_map_drive(letter="z", unc=r"\\srv\dw", verbose=False)
    assert "different share" in assert_envelope(e.value, "dw_map_drive")
    res = dw_map_drive(letter="z", unc=r"\\srv\dw", force=True, dryrun=True)
    assert res["status"] == "dryrun"
    out = capsys.readouterr().out.splitlines()
    assert "net use Z: /delete /y" in out[0]


def test_letter_and_share_come_from_the_user_block_then_the_top_level(drives, tmp_path, monkeypatch):
    cfg = tmp_path / "user_config.yml"
    cfg.write_text("tester:\n  dwZDriveUNC: '\\\\srv\\mine'\ndwZDrive: 'q:/'\ndwZDriveUNC: '\\\\srv\\top'\n",
                   encoding="utf-8")
    monkeypatch.setenv("USERNAME", "tester")
    res = dw_map_drive(config=cfg, dryrun=True, verbose=False)
    assert (res["letter"], res["unc"]) == ("Q:", r"\\srv\mine")
    res = dw_map_drive(config=cfg, letter="c", dryrun=True, verbose=False)
    assert (res["letter"], res["unc"]) == ("C:", r"\\srv\mine")
    monkeypatch.setenv("USERNAME", "someone-else")
    assert dw_map_drive(config=cfg, dryrun=True, verbose=False)["unc"] == r"\\srv\top"


def test_no_share_anywhere_and_a_missing_config_file_are_refused(drives, tmp_path):
    cfg = tmp_path / "c.yml"
    cfg.write_text("dwZDrive: 'q:/'\n", encoding="utf-8")
    with pytest.raises(ValueError) as e:
        dw_map_drive(config=cfg, dryrun=True, verbose=False)
    assert "No share to map" in assert_envelope(e.value, "dw_map_drive")
    with pytest.raises(FileNotFoundError) as e:
        dw_map_drive(config=tmp_path / "nope.yml")
    assert_envelope(e.value, "dw_map_drive")


def test_discover_reports_the_share_behind_a_letter_or_none(drives):
    drives["drives"].update({"C:": "", "Z:": r"\\srv\dw"})
    assert dw_map_drive(discover=True, verbose=False) == {"status": "discover", "letter": "Z:",
                                                           "unc": r"\\srv\dw"}
    assert dw_map_drive(letter="c", discover=True, verbose=False)["unc"] == ""


def test_a_real_run_maps_or_warns_with_what_net_use_said(monkeypatch):
    mapped = []
    monkeypatch.setattr(md, "_is_windows", lambda: True)
    monkeypatch.setattr(md, "_drive_available", lambda letter, timeout=3: bool(mapped))
    monkeypatch.setattr(md, "_net_use", lambda args: (mapped.append(1) if len(args) == 3 else None) or ["ok"])
    assert dw_map_drive(letter="y", unc=r"\\h\s", verbose=False)["status"] == "mapped"
    monkeypatch.setattr(md, "_drive_available", lambda letter, timeout=3: False)
    monkeypatch.setattr(md, "_net_use", lambda args: ["System error 53 has occurred."])
    with pytest.warns(UserWarning) as w:
        res = dw_map_drive(letter="y", unc=r"\\h\s", verbose=False)
    assert res["status"] == "failed"
    text = assert_envelope(w[0].message, "dw_map_drive")
    assert "DRIVE_NOT_MAPPED: " in text and "System error 53" in text


def test_off_windows_it_refuses_with_the_envelope(monkeypatch):
    monkeypatch.setattr(md, "_is_windows", lambda: False)
    with pytest.raises(OSError) as e:
        dw_map_drive(letter="y", unc=r"\\h\s", dryrun=True)
    assert "Windows" in assert_envelope(e.value, "dw_map_drive")


@pytest.mark.skipif(sys.platform != "win32", reason="asks Windows for a drive letter")
def test_the_drive_check_has_a_time_limit(monkeypatch):
    # Mirror of the R test (#617)
    assert md._drive_available(os.path.splitdrive(os.path.abspath(tempfile.gettempdir()))[0])
    real = subprocess.run
    # A command that never answers stands for a share that cannot be reached
    monkeypatch.setattr(md.subprocess, "run",
                        lambda args, **kw: real(["ping", "-n", "30", "127.0.0.1"], **kw))
    start = time.monotonic()
    assert md._drive_available("Q:", timeout=1) is False
    assert time.monotonic() - start < 10
