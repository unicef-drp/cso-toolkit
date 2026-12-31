"""The producer / reviewer mode contract of dw_save and dw_use (#14).

Python port of r/tests/testthat/test-dw_io-mode-contract.R, plus the
guards from test-dw_io-save-roundtrip.R, test-dw_io-remote-freeze.R and
test-dw_io-provenance-failure.R (QA audit, docs/qa-audit-2026-12-05/,
io-core gaps 2, 4-9 and 11). Every root is a temporary folder; nothing
touches Teams, Z: or the network. conftest.py restores the session state
after each test.
"""

from __future__ import annotations

import warnings
from pathlib import Path

import pandas as pd
import pytest

import cso_toolkit as m
from cso_toolkit import _state
from cso_test_helpers import assert_envelope


def _envelope(exc, fn="dw_save"):
    return assert_envelope(exc, fn)


def _files(root: Path) -> list:
    return sorted(str(p.relative_to(root)).replace("\\", "/")
                  for p in root.rglob("*") if p.is_file())


@pytest.fixture
def producer_roots(tmp_path):
    """A local primary root, a Teams canonical root and a Z: root."""
    roots = {k: tmp_path / k for k in ("wrk-local", "wrk-canon", "z_drive")}
    for p in roots.values():
        p.mkdir()
    _state.configure(
        dw_mode="producer",
        teamsWrkData=str(roots["wrk-local"]),
        teamsWrkDataCanonical=str(roots["wrk-canon"]),
        teamsFolderCanonical=str(roots["wrk-canon"]),
        dwZDrive=str(roots["z_drive"]),
        dw_z_available=True,
    )
    return roots


# --- Reviewer writes ----------------------------------------------------------

def test_reviewer_refuses_a_canonical_write(tmp_path):
    canon = tmp_path / "canon"
    canon.mkdir()
    _state.configure(dw_mode="reviewer", teamsWrkDataCanonical=str(canon),
                     teamsRawDataCanonical=str(canon), teamsFolderCanonical=str(canon))
    with pytest.raises(PermissionError) as err:
        m.dw_save(pd.DataFrame({"a": [1, 2, 3]}), str(canon / "x.csv"))
    msg = _envelope(err.value)
    assert "Reviewer mode forbids writes to canonical (Teams) deposit" in msg
    assert _files(canon) == []


def test_reviewer_refuses_a_z_write(tmp_path):
    z = tmp_path / "z_root"
    z.mkdir()
    _state.configure(dw_mode="reviewer", dwZDrive=str(z), dw_z_available=True)
    with pytest.raises(PermissionError) as err:
        m.dw_save(pd.DataFrame({"a": [1, 2, 3]}), str(z / "x.csv"))
    msg = _envelope(err.value)
    assert "Reviewer mode forbids writes to Z: drive" in msg
    assert _files(z) == []


def test_reviewer_allow_canonical_write_lets_the_write_through(tmp_path):
    canon = tmp_path / "canonical"
    canon.mkdir()
    _state.configure(dw_mode="reviewer", teamsWrkData=str(tmp_path),
                     teamsFolderCanonical=str(canon))
    out = m.dw_save(pd.DataFrame({"a": [1], "b": [2]}), str(canon / "x.csv"),
                    allow_canonical_write=True)
    assert Path(out).exists()
    assert pd.read_csv(out).to_dict("list") == {"a": [1], "b": [2]}


# --- Producer pre-flight and fan-out ------------------------------------------

def test_producer_stops_when_neither_teams_nor_z_is_configured(tmp_path):
    _state.configure(dw_mode="producer", dw_z_available=False)
    with pytest.raises(PermissionError) as err:
        m.dw_save(pd.DataFrame({"a": [1, 2, 3]}), str(tmp_path / "isolated.csv"))
    msg = _envelope(err.value)
    assert "neither has a place for" in msg
    assert _files(tmp_path) == []


def test_producer_writes_to_teams_and_z_with_sidecars(producer_roots):
    r = producer_roots
    df = pd.DataFrame({"REF_AREA": ["AGO", "BFA"], "value": [1.0, 2.0]})
    out = m.dw_save(df, str(r["wrk-local"] / "sec" / "x.csv"), isid=["REF_AREA"])
    for copy in (Path(out), r["wrk-canon"] / "sec" / "x.csv", r["z_drive"] / "sec" / "x.csv"):
        assert copy.exists(), copy
        assert Path(f"{copy}.provenance.json").exists(), copy
        assert copy.read_bytes() == Path(out).read_bytes()


def test_producer_tolerates_teams_only(producer_roots):
    r = producer_roots
    _state.configure(dwZDrive=None, dw_z_available=False)
    out = m.dw_save(pd.DataFrame({"REF_AREA": ["AGO"], "value": [1]}),
                    str(r["wrk-local"] / "sec" / "x.csv"), isid=["REF_AREA"])
    teams = r["wrk-canon"] / "sec" / "x.csv"
    assert Path(out).exists()
    assert teams.exists() and Path(f"{teams}.provenance.json").exists()
    assert _files(r["z_drive"]) == []


# --- Overwrite gate -----------------------------------------------------------

def test_overwrite_gate_refuses_when_any_copy_exists_and_touches_none(producer_roots):
    r = producer_roots
    primary = r["wrk-local"] / "sec" / "x.csv"
    teams = r["wrk-canon"] / "sec" / "x.csv"
    z = r["z_drive"] / "sec" / "x.csv"
    m.dw_save(pd.DataFrame({"REF_AREA": ["AGO"], "value": [1]}), str(primary), isid=["REF_AREA"])
    before = [p.read_bytes() for p in (primary, teams, z)]

    second = pd.DataFrame({"REF_AREA": ["BFA"], "value": [2]})
    with pytest.raises(FileExistsError) as err:
        m.dw_save(second, str(primary), isid=["REF_AREA"])
    msg = _envelope(err.value)
    assert "Refusing to overwrite existing deposit (overwrite=False)" in msg
    assert [p.read_bytes() for p in (primary, teams, z)] == before
    assert not Path(f"{primary}.tmp").exists()

    # Only the mirrors exist: still refused, naming the Teams mirror; no new
    # primary is written and the mirror keeps its bytes.
    primary.unlink()
    Path(f"{primary}.provenance.json").unlink()
    with pytest.raises(FileExistsError) as err:
        m.dw_save(second, str(primary), isid=["REF_AREA"])
    msg = _envelope(err.value)
    assert "Teams mirror: " in msg and "wrk-canon" in msg
    assert not primary.exists()
    assert teams.read_bytes() == before[1]

    # overwrite=True alone stops too: nobody can answer a prompt here (#614).
    with pytest.raises(FileExistsError) as err:
        m.dw_save(second, str(primary), isid=["REF_AREA"], overwrite=True)
    msg = _envelope(err.value)
    assert "non-interactively" in msg and "force=True" in msg and "wrk-canon" in msg
    assert not primary.exists() and teams.read_bytes() == before[1]

    # overwrite=True and force=True replace every copy.
    m.dw_save(second, str(primary), isid=["REF_AREA"], overwrite=True, force=True)
    for p in (primary, teams, z):
        assert pd.read_csv(p)["REF_AREA"].tolist() == ["BFA"], p


@pytest.mark.parametrize("answer, replaced", [("y", True), (" YES ", True), ("", False), ("n", False)])
def test_an_interactive_producer_is_asked(producer_roots, monkeypatch, answer, replaced):
    p = producer_roots["wrk-local"] / "sec" / "x.csv"
    m.dw_save(pd.DataFrame({"a": [1]}), str(p))
    monkeypatch.setattr(m.dw_io, "_interactive", lambda: True)
    monkeypatch.setattr("builtins.input", lambda prompt="": answer)
    if replaced:
        m.dw_save(pd.DataFrame({"a": [2]}), str(p), overwrite=True)
    else:
        with pytest.raises(FileExistsError, match="declined at the prompt"):
            m.dw_save(pd.DataFrame({"a": [2]}), str(p), overwrite=True)
    assert pd.read_csv(p)["a"].tolist() == [2 if replaced else 1]


def test_a_prompt_nobody_can_answer_stops(producer_roots, monkeypatch):
    p = producer_roots["wrk-local"] / "sec" / "x.csv"
    m.dw_save(pd.DataFrame({"a": [1]}), str(p))

    def no_stdin(prompt=""):
        raise EOFError

    monkeypatch.setattr(m.dw_io, "_interactive", lambda: True)
    monkeypatch.setattr("builtins.input", no_stdin)
    with pytest.raises(FileExistsError, match="non-interactively"):
        m.dw_save(pd.DataFrame({"a": [2]}), str(p), overwrite=True)
    assert pd.read_csv(p)["a"].tolist() == [1]


def test_reviewer_resave_replaces_the_sandbox_file_by_default(tmp_path):
    # Step 4, decision 1 (docs/qa-audit-2026-12-05/decisions.md): as in R,
    # overwrite left unset means True in reviewer mode.
    _state.configure(dw_mode="reviewer", teamsWrkData=str(tmp_path))
    path = tmp_path / "ed" / "x.csv"
    m.dw_save(pd.DataFrame({"a": [1], "b": [2]}), str(path))
    out = m.dw_save(pd.DataFrame({"a": [9], "b": [9]}), str(path))
    assert pd.read_csv(out)["a"].tolist() == [9]


def test_reviewer_explicit_overwrite_false_still_refuses(tmp_path):
    _state.configure(dw_mode="reviewer", teamsWrkData=str(tmp_path))
    path = tmp_path / "ed" / "x.csv"
    m.dw_save(pd.DataFrame({"a": [1], "b": [2]}), str(path))
    with pytest.raises(FileExistsError) as err:
        m.dw_save(pd.DataFrame({"a": [9], "b": [9]}), str(path), overwrite=False)
    _envelope(err.value)
    assert pd.read_csv(path)["a"].tolist() == [1]


@pytest.mark.parametrize("target", ["canonical", "z"])
def test_reviewer_default_does_not_overwrite_a_canonical_or_z_file(tmp_path, target):
    # Step 4, decision 1 (JP, 6 Dec, on the review of #309): the reviewer's
    # overwrite default is True for sandbox targets only. A canonical or Z:
    # file needs an explicit overwrite, even with allow_canonical_write.
    root = tmp_path / target
    root.mkdir()
    if target == "canonical":
        _state.configure(dw_mode="reviewer", teamsWrkData=str(tmp_path / "wrk"),
                         teamsFolderCanonical=str(root))
    else:
        _state.configure(dw_mode="reviewer", teamsWrkData=str(tmp_path / "wrk"),
                         dwZDrive=str(root), dw_z_available=True)
    path = root / "x.csv"
    m.dw_save(pd.DataFrame({"a": [1]}), str(path), allow_canonical_write=True)
    with pytest.raises(FileExistsError) as err:
        m.dw_save(pd.DataFrame({"a": [9]}), str(path), allow_canonical_write=True)
    _envelope(err.value)
    assert pd.read_csv(path)["a"].tolist() == [1]
    m.dw_save(pd.DataFrame({"a": [9]}), str(path), allow_canonical_write=True,
              overwrite=True)
    assert pd.read_csv(path)["a"].tolist() == [9]


def test_resave_with_no_mode_set_refuses_by_default(tmp_path):
    _state.configure(dw_mode=None, teamsWrkData=str(tmp_path))
    path = tmp_path / "x.csv"
    m.dw_save(pd.DataFrame({"a": [1]}), str(path))
    with pytest.raises(FileExistsError):
        m.dw_save(pd.DataFrame({"a": [9]}), str(path))
    assert pd.read_csv(path)["a"].tolist() == [1]


def test_a_duplicate_key_save_writes_nothing(tmp_path):
    _state.configure(teamsWrkData=str(tmp_path))
    bad = pd.DataFrame({"REF_AREA": ["AGO", "AGO"], "OBS_VALUE": [0.5, 0.7]})
    with pytest.raises(ValueError) as err:
        m.dw_save(bad, name="bad.csv", sector="ed", kind="wrk", isid=["REF_AREA"])
    _envelope(err.value, "dw_isid")
    assert _files(tmp_path) == []


# --- Reviewer reads -----------------------------------------------------------

def _reviewer_read_roots(tmp_path):
    local, canon = tmp_path / "wrk-local", tmp_path / "wrk-canon"
    (local / "sec").mkdir(parents=True)
    canon.mkdir()
    _state.configure(dw_mode="reviewer", teamsWrkData=str(local),
                     teamsWrkDataCanonical=str(canon), teamsFolderCanonical=str(canon),
                     dw_z_available=False)
    return local, canon


def test_reviewer_read_prefers_teams_over_the_local_copy(tmp_path):
    local, canon = _reviewer_read_roots(tmp_path)
    (canon / "sec").mkdir()
    (canon / "sec" / "x.csv").write_text("REF_AREA,value\nAGO,42\n", encoding="utf-8")
    (local / "sec" / "x.csv").write_text("REF_AREA,value\nAGO,99\n", encoding="utf-8")
    df = m.dw_use(str(local / "sec" / "x.csv"), verify_z=False)
    assert df["value"].tolist() == [42]


def test_reviewer_local_fallback_warns_about_provenance(tmp_path):
    local, _ = _reviewer_read_roots(tmp_path)
    (local / "sec" / "x.csv").write_text("REF_AREA,value\nAGO,99\n", encoding="utf-8")
    with pytest.warns(UserWarning) as rec:
        df = m.dw_use(str(local / "sec" / "x.csv"), verify_z=False)
    assert [w.message.code for w in rec] == ["USE_LOCAL_COPY"]
    assert "falling back to local copy" in str(rec[0].message)
    assert df["value"].tolist() == [99]


def test_reviewer_read_stops_when_the_file_is_missing_everywhere(tmp_path):
    local, _ = _reviewer_read_roots(tmp_path)
    with pytest.raises(FileNotFoundError) as err:
        m.dw_use(str(local / "missing.csv"), verify_z=False)
    msg = _envelope(err.value, "dw_use")
    assert "missing in Teams, Z:, and locally" in msg


# --- Remote URLs (frozen cache; no network) -----------------------------------

def test_url_refused_when_the_allowlist_is_empty():
    _state.configure(dw_url_allowlist=())
    with pytest.raises(PermissionError) as err:
        m.dw_use("https://example.com/data.csv")
    msg = _envelope(err.value, "dw_use")
    assert "URL not in `dw_url_allowlist`" in msg
    assert "Configured allowlist: <empty>" in msg


def test_url_refused_when_no_pattern_matches():
    _state.configure(dw_url_allowlist=(r"^https://allowed\.example\.com/",))
    with pytest.raises(PermissionError) as err:
        m.dw_use("https://other.example.com/data.csv")
    _envelope(err.value, "dw_use")


def test_reviewer_refuses_to_fetch_an_unfrozen_url(tmp_path):
    _state.configure(dw_url_allowlist=(r"^https://example\.com/",),
                     dw_mode="reviewer", dw_frozen_root=str(tmp_path))
    with pytest.raises(PermissionError) as err:
        m.dw_use("https://example.com/never-frozen.csv")
    msg = _envelope(err.value, "dw_use:remote")
    assert "Reviewer mode forbids fetching from the network" in msg
    assert _files(tmp_path) == []


def test_a_frozen_url_is_read_from_disk(tmp_path):
    _state.configure(dw_url_allowlist=(r"^https://example\.com/",),
                     dw_mode="reviewer", dw_frozen_root=str(tmp_path))
    frozen = tmp_path / "example.com" / "frozen-content.csv"
    frozen.parent.mkdir(parents=True)
    frozen.write_text("a,b\n1,x\n2,y\n", encoding="utf-8")
    back = m.dw_use("https://example.com/frozen-content.csv")
    assert back["a"].tolist() == [1, 2]


# --- Sidecar failure ----------------------------------------------------------

def test_a_failed_sidecar_write_warns_and_keeps_the_primary(tmp_path):
    _state.configure(teamsWrkData=str(tmp_path))
    out_path = tmp_path / "survives.csv"
    # A folder where the sidecar should go makes its write fail.
    Path(f"{out_path}.provenance.json").mkdir()
    with warnings.catch_warnings(record=True) as rec:
        warnings.simplefilter("always")
        out = m.dw_save(pd.DataFrame({"a": [1], "b": [2]}), str(out_path))
    assert Path(out) == out_path and out_path.exists()
    msgs = [str(w.message) for w in rec if "Provenance sidecar write failed" in str(w.message)]
    assert msgs, [str(w.message) for w in rec]
    _envelope(msgs[0])


def test_a_publisher_read_is_not_called_a_reviewers_and_a_read_from_z_says_so(tmp_path):
    for p in ("t/sec", "z/sec"):
        (tmp_path / p).mkdir(parents=True)
    (tmp_path / "z/sec/x.csv").write_text("a\n1\n", encoding="utf-8")
    _state.configure(dw_mode="publisher", teamsWrkData=str(tmp_path / "t"), teamsWrkDataCanonical=str(tmp_path / "t"),
                     teamsFolderCanonical=str(tmp_path / "t"), dwZDrive=str(tmp_path / "z"), dw_z_available=True)
    with pytest.raises(FileNotFoundError, match="Publisher mode could not resolve"):
        m.dw_use(str(tmp_path / "t/sec/no.csv"))
    with pytest.warns(UserWarning) as rec:
        m.dw_use(str(tmp_path / "t/sec/x.csv"))
    assert [w.message.code for w in rec] == ["USE_Z_COPY"]
    assert "The deposit does not have x.csv" in str(rec[0].message)


def test_a_producer_does_not_save_straight_on_z(tmp_path):
    for p in ("t", "z"):
        (tmp_path / p).mkdir()
    _state.configure(dw_mode="producer", teamsWrkData=str(tmp_path / "t"), teamsWrkDataCanonical=str(tmp_path / "t"),
                     teamsFolderCanonical=str(tmp_path / "t"), dwZDrive=str(tmp_path / "z"), dw_z_available=True)
    with pytest.raises(PermissionError) as err:
        m.dw_save(pd.DataFrame({"a": [1]}), str(tmp_path / "z/x.csv"))
    assert "not saved straight on the Z: drive" in _envelope(err.value)
    assert _files(tmp_path) == []
