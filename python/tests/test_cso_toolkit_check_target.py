"""cso_toolkit_check() target-version alert (#106 item 4).  Mirror of
r/tests/testthat/test-cso-toolkit-check-target.R.
"""

from __future__ import annotations

import importlib
import logging
import re
import sys

import pytest

import cso_toolkit as m
from cso_toolkit import _state
# The package exports the function cso_toolkit_sync(), which shadows the
# submodule of the same name as an attribute: take the module itself.
sync = importlib.import_module("cso_toolkit.cso_toolkit_sync")


@pytest.fixture
def manifest(tmp_path, monkeypatch):
    """Write a manifest and point dwFunct at it; returns a setter."""
    def _make(pulled: str, target: str | None = None, apis: bool = False):
        lines = ['source: "unicef-drp/cso-toolkit"', f'pulled_version: "{pulled}"']
        if target is not None:
            lines.append(f'target_version: "{target}"')
        (tmp_path / ".toolkit_manifest.yml").write_text("\n".join(lines) + "\n",
                                                        encoding="utf-8")
        monkeypatch.setattr(_state, "dwFunct", str(tmp_path), raising=False)
        monkeypatch.setattr(_state, "dw_apis_allowed", apis, raising=False)
    return _make


def test_t1_version_helpers():
    assert sync._cso_version_behind("v0.9.0", "v0.9.1") is True
    assert sync._cso_version_behind("v0.9.1", "v0.10.0") is True     # not lexical
    assert sync._cso_version_behind("v0.10.0", "v0.9.1") is False
    assert sync._cso_version_behind("0.9.1", "v0.9.1") is False
    assert sync._cso_version_behind("v1.0.0-rc1", "v1.0.0") is False
    assert sync._cso_version_behind("inrepo", "v0.9.1") is None
    assert sync._cso_tag("0.9.1") == "v0.9.1" and sync._cso_tag("v0.9.1") == "v0.9.1"


def test_t2_reviewer_target_ahead_warns(manifest):
    manifest("v0.9.0", "v0.9.1")
    with pytest.warns(UserWarning, match=r"\[cso_toolkit\.cso_toolkit_check\]") as rec:
        res = m.cso_toolkit_check(quiet=True)
    msg = str(rec[0].message)
    assert 'cso_toolkit_sync(target_version="v0.9.1")' in msg
    assert "cso_toolkit_pull(" not in msg and "re-pins the manifest" in msg   # #213
    assert rec[0].message.code == "SYNC_BEHIND_TARGET"
    assert "Fix:" in msg and "a reviewer's session makes no network call" in msg
    assert res["behind_target"] is True and res["target_source"] == "manifest"
    assert res["upstream_version"] is None


def test_t3_quiet_false_prints_box(manifest, capsys):
    manifest("v0.9.0", "v0.9.1")
    with pytest.warns(UserWarning):
        m.cso_toolkit_check(quiet=False)
    text = capsys.readouterr().err
    assert "BEHIND its target version" in text
    assert 'cso_toolkit_sync(target_version="v0.9.1")' in text
    assert "cso_toolkit_pull(" not in text   # #213


def test_t4_argument_overrides_manifest(manifest, recwarn):
    manifest("v0.9.1", "v0.9.2")
    res = m.cso_toolkit_check(quiet=True, target_version="v0.9.1")
    assert res["behind_target"] is False and res["target_source"] == "argument"
    assert not [w for w in recwarn if "cso_toolkit_check" in str(w.message)]


def test_t5_ahead_or_inrepo_no_warning(manifest, recwarn):
    manifest("v0.10.0", "v0.9.1")
    assert m.cso_toolkit_check(quiet=True)["behind_target"] is False
    manifest("inrepo", "v0.9.1")
    assert m.cso_toolkit_check(quiet=True)["behind_target"] is None
    assert not [w for w in recwarn if "cso_toolkit_check" in str(w.message)]


def test_without_pyyaml_the_check_says_so(manifest, monkeypatch):
    manifest("v0.9.0", "v0.9.1")
    monkeypatch.setitem(sys.modules, "yaml", None)
    with pytest.warns(UserWarning, match="SYNC_NO_YAML: "):
        assert m.cso_toolkit_check(quiet=True) is None


def test_t6_reviewer_without_target_returns_none(manifest):
    manifest("v0.9.0")
    assert m.cso_toolkit_check(quiet=True) is None


def test_t7_producer_newer_upstream_shows_a_note_no_warning(manifest, monkeypatch, capsys, recwarn):
    manifest("v0.9.0", apis=True)
    monkeypatch.setattr(sync, "_cso_upstream_latest_tag", lambda *_: "v0.9.1")
    m.dw_warnings(clear=True)
    res = m.cso_toolkit_check(quiet=False)
    assert res["updates_available"] is True and res["upstream_version"] == "v0.9.1"
    assert "SYNC_NEWER_RELEASE (note): A newer cso-toolkit release is available" in capsys.readouterr().err
    assert m.dw_warnings(clear=True)["level"].tolist() == ["note"]
    assert not [w for w in recwarn if "cso_toolkit_check" in str(w.message)]


def test_t8_vendored_ahead_of_upstream_not_behind(manifest, monkeypatch):
    manifest("v0.10.0", apis=True)
    monkeypatch.setattr(sync, "_cso_upstream_latest_tag", lambda *_: "v0.9.1")
    assert m.cso_toolkit_check(quiet=True)["updates_available"] is False


def test_t9_producer_behind_target_and_upstream_cites_target(manifest, monkeypatch):
    manifest("v0.9.0", "v0.9.1", apis=True)
    monkeypatch.setattr(sync, "_cso_upstream_latest_tag", lambda *_: "v0.9.2")
    with pytest.warns(UserWarning, match=r'target_version="v0\.9\.1"'):
        res = m.cso_toolkit_check(quiet=True)
    assert res["behind_target"] is True and res["updates_available"] is True


# ---- Lined up with r/tests/testthat/test-cso-toolkit-check-target.R and
# test-cso_toolkit_sync.R (QA revisit, apis-aggregation-vendoring gaps 30,
# 31, 67, 68) ----


def test_t3b_quiet_false_box_has_an_ascii_border(manifest, capsys):
    manifest("v0.9.0", "v0.9.1")
    with pytest.warns(UserWarning):
        m.cso_toolkit_check(quiet=False)
    assert re.search(r"(?m)^\+-+\+$", capsys.readouterr().err)


def test_t6b_reviewer_without_target_is_silent(manifest, caplog, capsys, recwarn):
    manifest("v0.9.0")
    with caplog.at_level(logging.DEBUG, logger=sync._log.name):
        assert m.cso_toolkit_check(quiet=True) is None
    assert caplog.records == [] and capsys.readouterr() == ("", "")
    assert not [w for w in recwarn if "cso_toolkit" in str(w.message)]


def test_t10_producer_upstream_unreachable_no_target_returns_none(manifest, monkeypatch, caplog):
    manifest("v0.9.0", apis=True)
    monkeypatch.setattr(sync, "_cso_upstream_latest_tag", lambda *_: None)
    with caplog.at_level(logging.DEBUG, logger=sync._log.name):
        assert m.cso_toolkit_check(quiet=True) is None
    assert caplog.records == []
    with caplog.at_level(logging.INFO, logger=sync._log.name):
        assert m.cso_toolkit_check(quiet=False) is None
    assert "not reachable or has no tags" in caplog.text


def test_t11_manifest_without_source_is_not_polled(tmp_path, monkeypatch, caplog):
    (tmp_path / ".toolkit_manifest.yml").write_text('pulled_version: "v0.9.0"\n', encoding="utf-8")
    monkeypatch.setattr(_state, "dwFunct", str(tmp_path), raising=False)
    monkeypatch.setattr(_state, "dw_apis_allowed", True, raising=False)
    calls = []
    monkeypatch.setattr(sync, "_cso_upstream_latest_tag", lambda *a: calls.append(a) or "v0.9.1")
    assert m.cso_toolkit_check(quiet=True) is None
    with caplog.at_level(logging.INFO, logger=sync._log.name):
        assert m.cso_toolkit_check(quiet=False) is None
    assert "manifest has no upstream source" in caplog.text
    assert calls == []


def test_t12_quiet_true_logs_and_prints_nothing(manifest, monkeypatch, caplog, capsys):
    manifest("v0.9.0", "v0.9.1")
    with caplog.at_level(logging.DEBUG, logger=sync._log.name):
        with pytest.warns(UserWarning, match="behind its target"):
            m.cso_toolkit_check(quiet=True)
        manifest("v0.9.0", apis=True)
        monkeypatch.setattr(sync, "_cso_upstream_latest_tag", lambda *_: "v0.9.1")
        assert m.cso_toolkit_check(quiet=True)["updates_available"] is True
    assert caplog.records == [] and capsys.readouterr() == ("", "")


def test_t13_no_manifest_returns_none(tmp_path, monkeypatch):
    monkeypatch.setattr(_state, "dwFunct", str(tmp_path / "empty"), raising=False)
    monkeypatch.setattr(_state, "dw_apis_allowed", True, raising=False)
    assert m.cso_toolkit_check(quiet=True) is None


# --- calls to removed names (#363) -----------------------------------------------
# With quiet=False, a producer behind its target or the latest release gets
# the calls to the names that release removes. A project folder (not git)
# holds the vendored folder and a script; the list is mocked (no network).
SCAN_ROWS = [{"name": "old_a", "replacement": "dw_a", "removed_in": "0.2.0", "languages": ["r"]}]


@pytest.fixture
def scan_project(tmp_path, monkeypatch):
    def _make(pulled: str, target: str | None = None, apis: bool = True):
        fd = tmp_path / "00_functions"
        fd.mkdir(exist_ok=True)
        lines = ['source: "unicef-drp/cso-toolkit"', f'pulled_version: "{pulled}"']
        if target is not None:
            lines.append(f'target_version: "{target}"')
        (fd / ".toolkit_manifest.yml").write_text("\n".join(lines) + "\n", encoding="utf-8")
        (fd / "vendored.R").write_text("old_a <- function(...) stop('removed')\n", encoding="utf-8")
        (tmp_path / "use.R").write_text("x <- old_a(1)\ny <- dw_a(2)\n", encoding="utf-8")
        monkeypatch.chdir(tmp_path)
        monkeypatch.setattr(_state, "dwFunct", str(fd), raising=False)
        monkeypatch.setattr(_state, "dw_apis_allowed", apis, raising=False)
    return _make


def test_check_lists_calls_to_removed_names_quiet_false_only(scan_project, monkeypatch, capsys):
    scan_project("v0.1.0")
    asked = []
    monkeypatch.setattr(sync, "_cso_upstream_latest_tag", lambda *_: "v0.2.0")
    monkeypatch.setattr(sync, "_cso_removed_list_remote",
                        lambda source, tag: asked.append(tag) or SCAN_ROWS)
    res = m.cso_toolkit_check(quiet=True)
    assert "removed_calls" in res and res["removed_calls"] is None
    assert asked == []                        # quiet: no network read for the scan
    with pytest.warns(UserWarning, match="does not rename them") as rec:
        res = m.cso_toolkit_check(quiet=False)
    assert [w.message.code for w in rec] == ["SYNC_NAMES_REMOVED"]
    assert asked == ["v0.2.0"]
    assert [(c["file"], c["line"]) for c in res["removed_calls"]["calls"]] == [("use.R", 1)]
    box = capsys.readouterr().err
    assert "1 call(s) to names v0.2.0 removes" in box
    assert "use.R:1  old_a() -> dw_a()" in box


def test_check_scan_target_reviewer_and_unreadable(scan_project, monkeypatch, caplog):
    scan_project("v0.1.0", target="v0.2.0")
    asked = []
    monkeypatch.setattr(sync, "_cso_upstream_latest_tag", lambda *_: "v0.3.0")
    monkeypatch.setattr(sync, "_cso_removed_list_remote",
                        lambda source, tag: asked.append(tag) or SCAN_ROWS)
    with pytest.warns(UserWarning):
        res = m.cso_toolkit_check(quiet=False)
    assert asked == ["v0.2.0"]
    assert len(res["removed_calls"]["calls"]) == 1
    monkeypatch.setattr(sync, "_cso_removed_list_remote", lambda *_: False)
    with caplog.at_level(logging.INFO, logger=sync._log.name), pytest.warns(UserWarning):
        res = m.cso_toolkit_check(quiet=False)
    assert "could not read the list of names v0.2.0 removes" in caplog.text
    assert res["removed_calls"] is None
    caplog.clear()
    monkeypatch.setattr(_state, "dw_apis_allowed", False, raising=False)

    def no_network(*_):
        raise AssertionError("no network in reviewer mode")
    monkeypatch.setattr(sync, "_cso_removed_list_remote", no_network)
    with caplog.at_level(logging.INFO, logger=sync._log.name), pytest.warns(UserWarning):
        res = m.cso_toolkit_check(quiet=False)
    assert "skipped (reviewer mode" in caplog.text
    assert res["removed_calls"] is None


# ---- one folder per language (#454) ---------------------------------------

def _lang_folders(root, pins):
    for sub, pin in pins.items():
        fd = root / "00_functions" / ("" if sub == "flat" else sub)
        fd.mkdir(parents=True, exist_ok=True)
        (fd / ".toolkit_manifest.yml").write_text(
            f'source: "unicef-drp/cso-toolkit"\npulled_version: "{pin}"\nvendored:\n  - a.py\n',
            encoding="utf-8")
    return root / "00_functions"


def test_own_language_folder_without_dwfunct(tmp_path, monkeypatch):
    fun = _lang_folders(tmp_path, {"R": "v0.9.1", "python": "v0.9.1"})
    monkeypatch.setattr(_state, "dwFunct", None, raising=False)
    monkeypatch.chdir(tmp_path)
    assert sync._cso_manifest_path().parent.name == "python"
    # The flat layout comes first; with neither, the flat path is the one named.
    (fun / ".toolkit_manifest.yml").write_bytes((fun / "R" / ".toolkit_manifest.yml").read_bytes())
    assert sync._cso_manifest_path().parent.name == "00_functions"
    (fun / ".toolkit_manifest.yml").unlink()
    (fun / "python" / ".toolkit_manifest.yml").unlink()
    assert sync._cso_manifest_path().parent.name == "00_functions"


def test_pins_that_differ_warn(tmp_path, monkeypatch, recwarn):
    monkeypatch.setattr(_state, "dw_apis_allowed", False, raising=False)

    def check(name, pins, sub="python"):
        fun = _lang_folders(tmp_path / name, pins)
        monkeypatch.setattr(_state, "dwFunct", str(fun / sub), raising=False)
        recwarn.clear()
        m.cso_toolkit_check(quiet=True)
        return [str(w.message) for w in recwarn if "cso_toolkit_check" in str(w.message)]

    w = check("differ", {"R": "v0.9.1", "python": "v0.10.0", "stata": "0.9.1"})
    assert len(w) == 1 and "R/ v0.9.1, python/ v0.10.0, stata/ v0.9.1" in w[0]
    assert check("same", {"R": "0.9.1", "python": "v0.9.1", "stata": "inrepo"}) == []
    # A flat manifest has no sibling folders.
    assert check("flat", {"flat": "v0.9.1", "R": "v0.10.0"}, sub="") == []


def test_scan_leaves_out_every_language_folder(tmp_path, monkeypatch):
    fun = _lang_folders(tmp_path, {"R": "v0.9.1", "python": "v0.9.1"})
    monkeypatch.chdir(tmp_path)
    sr = sync._cso_scan_root(fun / "python", {"vendored": ["a.py"]})
    assert sr["exclude"] == ["00_functions/python", "00_functions/R"]
