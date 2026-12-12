"""Tests for dw_publish() (dry run only, #15). Mirror of
r/tests/testthat/test-dw_publish.R and the parity case publish_dry_run."""
from __future__ import annotations

import hashlib
import re

import pytest

from cso_test_helpers import assert_envelope
from cso_toolkit import _state, dw_publish, dw_toolkit_version


@pytest.fixture
def artifact(tmp_path):
    p = tmp_path / "artifact.csv"
    p.write_bytes(b"a,b\n1,2\n")
    _state.configure(dw_mode="producer")
    return p


def test_reviewer_mode_is_refused_before_any_file_is_read():
    _state.configure(dw_mode="reviewer")
    with pytest.raises(PermissionError) as e:
        dw_publish("/nonexistent/should_not_be_read.csv", "U5MR", "2025", "hva")
    assert "Reviewer mode" in assert_envelope(e.value, "dw_publish")


def test_a_dry_run_returns_the_payload_and_submits_nothing(artifact, capsys):
    out = dw_publish(artifact, indicator="IND_X", vintage="2026-01", sector="ws")
    assert list(out) == ["submission_id", "status", "response_body", "idempotent"]
    assert out["status"] == "dry_run" and out["submission_id"] is None and out["idempotent"] is None
    b = out["response_body"]
    assert list(b) == ["path", "indicator", "vintage", "sector", "endpoint", "sha256", "bytes",
                       "built_at", "built_by", "toolkit"]
    assert b["path"] == str(artifact)
    assert (b["indicator"], b["vintage"], b["sector"], b["endpoint"]) == ("IND_X", "2026-01", "ws", "helix")
    assert b["sha256"] == hashlib.sha256(b"a,b\n1,2\n").hexdigest()
    assert b["bytes"] == 8
    assert re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\+0000", b["built_at"])
    assert b["toolkit"] == dw_toolkit_version()
    assert "DRY RUN" in capsys.readouterr().out


@pytest.mark.parametrize("kwargs, word", [
    ({"indicator": "", "vintage": "2025", "sector": "hva"}, "Empty"),
    ({"vintage": "2025", "sector": "hva"}, "Missing"),
    ({}, "Missing"),
    ({"indicator": "U5MR", "vintage": "2025", "sector": ["ws", "nt"]}, "single strings"),
])
def test_missing_empty_or_list_arguments_are_refused(artifact, kwargs, word):
    with pytest.raises(ValueError) as e:
        dw_publish(artifact, **kwargs)
    assert word in assert_envelope(e.value, "dw_publish")


def test_a_missing_file_or_a_folder_is_refused(artifact):
    for p in (artifact.parent / "absent.csv", artifact.parent):
        with pytest.raises(FileNotFoundError) as e:
            dw_publish(p, "IND_X", "2026-01", "ws")
        assert "not found" in assert_envelope(e.value, "dw_publish")


def test_another_endpoint_and_a_live_submission_are_refused(artifact):
    with pytest.raises(ValueError) as e:
        dw_publish(artifact, "IND_X", "2026-01", "ws", endpoint="sdmx")
    assert "Unsupported endpoint" in assert_envelope(e.value, "dw_publish")
    with pytest.raises(NotImplementedError) as e:
        dw_publish(artifact, "IND_X", "2026-01", "ws", dry_run=False)
    assert "#15" in assert_envelope(e.value, "dw_publish")


def test_follows_the_verbosity_switch(artifact, capsys):
    dw_publish(artifact, "IND_X", "2026-01", "ws", verbose=False)
    assert capsys.readouterr().out == ""
    _state.dw_verbose = False
    dw_publish(artifact, "IND_X", "2026-01", "ws")
    assert capsys.readouterr().out == ""
    dw_publish(artifact, "IND_X", "2026-01", "ws", debug=True)
    assert "[cso_toolkit.dw_publish:debug]" in capsys.readouterr().out
