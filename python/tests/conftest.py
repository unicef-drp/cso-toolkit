"""pytest configuration for the package's test suite.

`manual/` holds scripts run by hand (`python python/tests/manual/smoke_test.py`).
They run their checks at module scope and end with `sys.exit(1)` on a failure,
so pytest must not import them: `error_envelope_test.py` matches pytest's
`*_test.py` pattern.
"""

import pytest

from cso_toolkit import _state

collect_ignore = ["manual"]


@pytest.fixture(autouse=True)
def _restore_session_state():
    """Give every test the session state the one before it started with.

    Tests set the toolkit's session globals (mode, API flag, roots) with
    ``_state.configure(...)``. Without this, what one test sets stays set for
    every later test, so a result can depend on test order. The public keys
    (``_state._PUBLIC_KEYS``, the ones ``configure`` accepts) are saved before
    each test and put back after it.
    """
    saved = {key: getattr(_state, key) for key in _state._PUBLIC_KEYS}
    yield
    for key, value in saved.items():
        setattr(_state, key, value)
