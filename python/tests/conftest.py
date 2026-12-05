"""pytest configuration for the package's test suite.

`manual/` holds scripts run by hand (`python python/tests/manual/smoke_test.py`).
They run their checks at module scope and end with `sys.exit(1)` on a failure,
so pytest must not import them: `error_envelope_test.py` matches pytest's
`*_test.py` pattern.
"""

collect_ignore = ["manual"]
