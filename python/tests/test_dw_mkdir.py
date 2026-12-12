"""Tests for dw_mkdir(). Mirror of r/tests/testthat/test-dw_mkdir.R; Stata's
dw_mkdir is checked by the parity case mkdir_nested."""
from __future__ import annotations

import os

import pytest

from cso_test_helpers import assert_envelope
from cso_toolkit import _state, dw_mkdir


def test_creates_every_missing_folder_and_returns_the_last_one(tmp_path):
    out = dw_mkdir(tmp_path, "a/b/c", verbose=False)
    assert (tmp_path / "a" / "b" / "c").is_dir()
    assert out == str(tmp_path).rstrip("/\\") + "/a/b/c"


def test_a_second_call_and_a_sibling_leave_what_exists_alone(tmp_path):
    dw_mkdir(tmp_path, "a/b/c", verbose=False)
    (tmp_path / "a" / "b" / "c" / "f.txt").write_text("keep")
    dw_mkdir(tmp_path, "a/b/c", verbose=False)
    dw_mkdir(tmp_path, "a/b/e", verbose=False)
    assert (tmp_path / "a" / "b" / "e").is_dir()
    assert (tmp_path / "a" / "b" / "c" / "f.txt").read_text() == "keep"


def test_backslashes_and_doubled_or_trailing_slashes_split_into_folders(tmp_path):
    out = dw_mkdir(tmp_path, "x\\y//z/", verbose=False)
    assert (tmp_path / "x" / "y" / "z").is_dir()
    assert out.endswith("/x/y/z")


def test_a_missing_parent_is_refused_with_the_envelope_and_nothing_is_created(tmp_path):
    with pytest.raises(FileNotFoundError) as e:
        dw_mkdir(tmp_path / "absent", "z", verbose=False)
    assert "does not exist" in assert_envelope(e.value, "dw_mkdir")
    assert not (tmp_path / "absent").exists()


def test_bad_arguments_are_refused_with_the_envelope(tmp_path):
    with pytest.raises(ValueError) as e:
        dw_mkdir(tmp_path, "//")
    assert_envelope(e.value, "dw_mkdir")
    with pytest.raises(ValueError) as e:
        dw_mkdir(tmp_path, None)
    assert_envelope(e.value, "dw_mkdir")
    (tmp_path / "afile").write_text("")
    with pytest.raises(OSError) as e:
        dw_mkdir(tmp_path, "afile/b", verbose=False)
    assert "Cannot create" in assert_envelope(e.value, "dw_mkdir")


def test_follows_the_verbosity_switch(tmp_path, capsys):
    _state.dw_verbose, _state.dw_debug = None, None
    dw_mkdir(tmp_path, "m")
    assert "[cso_toolkit.dw_mkdir] Folder [" in capsys.readouterr().out
    dw_mkdir(tmp_path, "m", verbose=False)
    assert capsys.readouterr().out == ""
    _state.dw_verbose = False
    dw_mkdir(tmp_path, "m")
    assert capsys.readouterr().out == ""
    dw_mkdir(tmp_path, "m/n", debug=True)
    assert "[cso_toolkit.dw_mkdir:debug]" in capsys.readouterr().out


def test_accepts_a_path_object_and_a_string(tmp_path):
    assert os.path.isdir(dw_mkdir(str(tmp_path), "s", verbose=False))
    assert os.path.isdir(dw_mkdir(tmp_path, "p", verbose=False))
