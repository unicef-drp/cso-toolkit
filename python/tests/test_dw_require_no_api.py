"""The gate a script calls before its own network call (#607)."""
import pytest

from cso_toolkit import _state, dw_require_no_api


@pytest.fixture
def gate(monkeypatch):
    def run(mode, allowed):
        monkeypatch.setattr(_state, "dw_mode", mode, raising=False)
        monkeypatch.setattr(_state, "dw_apis_allowed", allowed, raising=False)
        return dw_require_no_api(context="xx")
    return run


def test_it_returns_in_a_producers_session(gate):
    assert gate("producer", True) == {"dw_mode": "producer", "context": "xx"}


@pytest.mark.parametrize("mode, allowed, said", [
    ("reviewer", True, r"Reviewer mode forbids live API calls \(context: xx\)(?s:.*)Fix: switch the call to dw_use"),
    ("publisher", True, r"Publisher mode forbids live API calls \(context: xx\)"),
    ("producer", False, r"A session where dw_apis_allowed is not True forbids(?s:.*)Fix: run the profile"),
    (None, True, r"A session without dw_mode forbids(?s:.*)Fix: run the profile"),
])
def test_it_stops_in_every_other(gate, mode, allowed, said):
    with pytest.raises(PermissionError, match=said):
        gate(mode, allowed)


def test_an_unknown_mode_stops(gate):
    with pytest.raises(ValueError, match="Unknown dw_mode"):
        gate("editor", True)
