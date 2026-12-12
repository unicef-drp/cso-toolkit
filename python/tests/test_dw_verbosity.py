"""Tests for dw_verbosity() and the session verbose/debug switch.

Mirror of r/tests/testthat/test-dw-verbosity.R. conftest.py restores the
session switch (``_state.dw_verbose``, ``_state.dw_debug``) after each test;
the fixture below restores the ``cso_toolkit`` logger's level.
"""
from __future__ import annotations

import logging

import pytest

from cso_toolkit import _state, dw_read_provenance, dw_verbosity


@pytest.fixture(autouse=True)
def _logger_level():
    logger = logging.getLogger("cso_toolkit")
    saved = logger.level
    _state.dw_verbose = None
    _state.dw_debug = None
    yield logger
    logger.setLevel(saved)


def test_vd_resolves_the_session_and_debug_implies_verbose():
    assert _state._vd() == (True, False)                  # unset: verbose on, debug off
    assert _state._vd(verbose=False, debug=True) == (True, True)
    assert _state._vd(verbose=False, debug=False) == (False, False)
    _state.dw_verbose, _state.dw_debug = False, False
    assert _state._vd() == (False, False)                 # the session switch is followed
    assert _state._vd(verbose=True) == (True, False)      # a call overrides it
    _state.dw_debug = True
    assert _state._vd(verbose=False) == (True, True)      # session debug implies verbose


def test_dw_verbosity_sets_the_session_and_returns_the_effective_state(capsys):
    res = dw_verbosity(verbose=False, debug=True)
    assert (_state.dw_verbose, _state.dw_debug) == (False, True)   # as given
    assert res == {"verbose": True, "debug": True}                 # debug implies verbose
    assert capsys.readouterr().out == "[cso_toolkit.dw_verbosity] verbose=True | debug=True\n"


def test_an_argument_left_out_is_left_unchanged(capsys):
    dw_verbosity(verbose=False)
    assert dw_verbosity(debug=False) == {"verbose": False, "debug": False}
    assert _state.dw_verbose is False
    assert dw_verbosity() == {"verbose": False, "debug": False}
    assert (_state.dw_verbose, _state.dw_debug) == (False, False)


def test_dw_verbosity_sets_the_logger_level(_logger_level, capsys):
    dw_verbosity(verbose=True, debug=False)
    assert _logger_level.level == logging.INFO
    dw_verbosity(debug=True)
    assert _logger_level.level == logging.DEBUG
    dw_verbosity(verbose=False, debug=False)
    assert _logger_level.level == logging.WARNING


def test_a_helper_left_at_none_follows_the_session(tmp_path, capsys):
    missing = tmp_path / "out.csv"   # no sidecar: the helper says so when verbose
    assert dw_read_provenance(missing) is None
    assert "[cso_toolkit.dw_read_provenance] no provenance sidecar" in capsys.readouterr().out

    dw_verbosity(verbose=False)
    capsys.readouterr()
    dw_read_provenance(missing)
    assert capsys.readouterr().out == ""                            # quiet session
    dw_read_provenance(missing, verbose=True)
    assert "no provenance sidecar" in capsys.readouterr().out       # the call overrides

    dw_verbosity(debug=True)
    capsys.readouterr()
    dw_read_provenance(missing)
    out = capsys.readouterr().out
    assert "sidecar=" in out and "no provenance sidecar" in out     # detail, and verbose implied
