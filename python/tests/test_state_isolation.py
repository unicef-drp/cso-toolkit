"""Each test starts from the session state the package was imported with.

Several tests call ``_state.configure(...)`` directly, with no monkeypatch,
so without a reset the values they set (``dw_mode = "reviewer"``,
``dw_apis_allowed = False``, root paths) leak into every later test, and a
test's outcome can depend on which tests ran before it. ``conftest.py``
saves the public ``_state`` keys before each test and restores them after.
The two tests below run in file order: the first sets state, the second
checks that none of it is left.
"""

from cso_toolkit import _state

_SET = dict(
    teamsWrkData="/leak/wrk",
    teamsRawData="/leak/raw",
    dw_mode="reviewer",
    dw_apis_allowed=True,
    dwZDrive="/leak/z",
    dw_z_available=True,
)


def test_a_configure_sets_state():
    _state.configure(**_SET)
    for key, value in _SET.items():
        assert getattr(_state, key) == value


def test_b_state_set_by_an_earlier_test_is_gone():
    for key, value in _SET.items():
        assert getattr(_state, key) != value, key
    # Every public key is back at its import-time default.
    assert _state.dw_mode is None
    assert _state.teamsWrkData is None
    assert _state.dw_apis_allowed is False
    assert _state.dw_z_available is False
