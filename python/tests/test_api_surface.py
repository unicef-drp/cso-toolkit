"""The API-surface lock: the names in ``__all__``, their parameters and defaults
must match conformance/fixtures/expected/api_surface.json. A change to a
signature is then a change to that file too, and shows in review.

Mirror: r/tests/testthat/test-api_surface.R. Stata's part: tools/test_api_surface_stata.py.
"""
from __future__ import annotations

import json

import cso_toolkit as m
from cso_test_helpers import api_surface_args, api_surface_diff, api_surface_python, fixture_path


def surface_file() -> dict:
    return json.loads(fixture_path("expected", "api_surface.json").read_text(encoding="utf-8"))


def test_every_export_parameter_and_default_matches_the_api_surface_file():
    diff = api_surface_diff(api_surface_python(m), surface_file()["python"])
    assert not diff, ("The Python API differs from conformance/fixtures/expected/api_surface.json:\n  "
                      + "\n  ".join(diff)
                      + "\nIf the change is meant, run python tools/api_surface.py --write and say so in NEWS.")


def test_the_lock_notices_an_added_a_removed_and_a_changed_parameter():
    want = {"f": ["x", "y=1"], "g": ["z"]}
    assert api_surface_diff(want, want) == []
    d = api_surface_diff({"f": ["x", "y=2"], "h": []}, want)
    assert "f: the file has (x, y=1), the code has (x, y=2)" in d
    assert "new export, not in the file: h()" in d
    assert "in the file, no longer exported: g" in d


def test_parameters_are_written_as_in_the_signature_without_annotations():
    def f(x: int, path: str = None, *, kind="wrk", **kwargs):
        pass

    def g(a, *args, b=2):
        pass

    assert api_surface_args(f) == ["x", "path=None", "*", "kind='wrk'", "**kwargs"]
    assert api_surface_args(g) == ["a", "*args", "b=2"]


def test_the_dw_aliases_have_the_same_parameters_as_the_functions_they_alias():
    s = surface_file()["python"]
    pairs = [a for a in s if a.startswith("dw_") and a[3:] in s]
    assert pairs
    for a in pairs:
        assert s[a] == s[a[3:]], a
