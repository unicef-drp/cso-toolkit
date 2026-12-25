"""Track T1 parity: dw_root and dw_default_unicef_allowlist.

The old dw_<x> / <x> alias pairs became old names of renamed functions,
removed in v0.20.0: see test_defunct_names.py (#363).
"""

from __future__ import annotations

import pytest

import cso_toolkit as m

def test_dw_root_returns_configured_root():
    from cso_toolkit import _state
    _state.configure(teamsWrkData="/tmp/wrk", teamsRawData="/tmp/raw", dwMetaData="/tmp/meta")
    assert m.dw_root("wrk") == "/tmp/wrk"
    assert m.dw_root("raw") == "/tmp/raw"
    assert m.dw_root("meta") == "/tmp/meta"
    assert m.dw_root() == "/tmp/wrk"  # default kind is wrk


def test_dw_root_none_when_unset(monkeypatch):
    from cso_toolkit import _state
    monkeypatch.setattr(_state, "dwMetaData", None, raising=False)
    assert m.dw_root("meta") is None  # matches R's NULL for an unset root


def test_dw_root_rejects_unknown_kind():
    with pytest.raises(ValueError):
        m.dw_root("bogus")


def test_dw_default_unicef_allowlist():
    al = m.dw_default_unicef_allowlist()
    assert isinstance(al, tuple)
    assert al == (
        r"^https://raw\.githubusercontent\.com/unicef-drp/",
        r"^https://github\.com/unicef-drp/",
    )
