"""require_test_dep(): a missing test dependency skips, or fails under CSO_STRICT_DEPS=1 (#474)."""
from __future__ import annotations

import json
import re
from pathlib import Path

import pytest

import cso_test_helpers as h

MISSING = "cso_toolkit_no_such_module_474"


def test_an_installed_module_is_returned(monkeypatch):
    monkeypatch.setenv(h.STRICT_DEPS, "1")
    assert h.require_test_dep("json") is json


def test_without_the_switch_a_missing_module_skips(monkeypatch):
    monkeypatch.delenv(h.STRICT_DEPS, raising=False)
    with pytest.raises(pytest.skip.Exception, match=MISSING):
        h.require_test_dep(MISSING)


def test_with_the_switch_a_missing_module_fails(monkeypatch):
    monkeypatch.setenv(h.STRICT_DEPS, "1")
    with pytest.raises(pytest.fail.Exception, match=f"CSO_STRICT_DEPS=1 and the test dependency {MISSING}"):
        h.require_test_dep(MISSING)


def test_only_the_value_1_turns_the_switch_on(monkeypatch):
    monkeypatch.setenv(h.STRICT_DEPS, "0")
    with pytest.raises(pytest.skip.Exception):
        h.require_test_dep(MISSING)


def test_the_message_names_the_extra_that_installs_a_known_module(monkeypatch):
    def no_yaml(name):
        raise ImportError(name)
    monkeypatch.setattr(h.importlib, "import_module", no_yaml)
    monkeypatch.setenv(h.STRICT_DEPS, "1")
    with pytest.raises(pytest.fail.Exception) as e:
        h.require_test_dep("yaml")
    assert 'pip install -e "./python[yaml]"' in str(e.value)
    assert h.ALL_TEST_DEPS in str(e.value)


def test_every_extra_named_exists_in_pyproject():
    text = (h.REPO / "python" / "pyproject.toml").read_text(encoding="utf-8")
    for extra in h.TEST_DEP_EXTRAS.values():
        assert re.search(rf"^{extra} = \[", text, re.M), extra
    for extra in re.search(r"\[([a-z,]+)\]", h.ALL_TEST_DEPS).group(1).split(","):
        assert re.search(rf"^{extra} = \[", text, re.M), extra


def test_no_test_file_skips_on_a_missing_module_by_itself():
    """Every optional import goes through require_test_dep, so the switch covers it."""
    here = Path(__file__).resolve().parent
    offenders = [p.name for p in here.rglob("test_*.py")
                 if "importorskip(" in p.read_text(encoding="utf-8") and p.name != Path(__file__).name]
    assert offenders == []


def test_ci_and_the_full_check_turn_the_switch_on():
    wf = (h.REPO / ".github" / "workflows" / "python-tests.yml").read_text(encoding="utf-8")
    assert wf.count("CSO_STRICT_DEPS: \"1\"") == 2      # the plain run and the coverage run
    check = (h.REPO / "tools" / "check").read_text(encoding="utf-8")
    assert "export CSO_STRICT_DEPS=1" in check
