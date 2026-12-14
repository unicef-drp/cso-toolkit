"""Every example in the Python docstrings runs (QA plan, section 5.5).

Each module's doctests run in a temporary working directory, with the
package's names in scope as ``from cso_toolkit import *`` gives them, and the
session state restored afterwards (conftest.py). An example that needs the
network or a canonical drive is marked ``# doctest: +SKIP`` next to an
offline call that does run. Mirror: R runs its @examples in R CMD check.
"""
from __future__ import annotations

import doctest
import importlib
import pkgutil

import pytest

import cso_toolkit
from cso_toolkit import _state
from cso_toolkit._deprecation import RENAMED

MODULES = sorted(m.name for m in pkgutil.iter_modules(cso_toolkit.__path__))


def _run(module_name: str) -> doctest.TestResults:
    module = importlib.import_module(f"cso_toolkit.{module_name}")
    finder = doctest.DocTestFinder(exclude_empty=True)
    runner = doctest.DocTestRunner(optionflags=doctest.ELLIPSIS | doctest.NORMALIZE_WHITESPACE)
    names = {n: getattr(cso_toolkit, n) for n in cso_toolkit.__all__}
    for test in finder.find(module, module.__name__, extraglobs=names):
        # Each docstring starts from the same session state: what one
        # example configures must not reach the next.
        saved = {key: getattr(_state, key) for key in _state._PUBLIC_KEYS}
        try:
            runner.run(test)
        finally:
            for key, value in saved.items():
                setattr(_state, key, value)
    return runner.summarize(verbose=False)


@pytest.mark.parametrize("module_name", MODULES)
def test_docstring_examples_run(module_name, tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    result = _run(module_name)
    assert result.failed == 0, f"{result.failed} example(s) failed in cso_toolkit.{module_name}"


# Need the network or a checkout of the toolkit: their examples are skipped.
NETWORK_ONLY = {"cso_toolkit_diff", "cso_toolkit_pull", "cso_toolkit_sync", "cso_toolkit_update"}


def test_every_public_function_has_an_example_that_runs():
    parser = doctest.DocTestParser()
    missing = []
    for name in cso_toolkit.__all__:
        obj = getattr(cso_toolkit, name)
        if not callable(obj) or name in RENAMED:
            continue  # an old name is shown by its new name's example
        examples = parser.get_examples(obj.__doc__ or "")
        runs = [e for e in examples if not e.options.get(doctest.SKIP)]
        if not examples or (name not in NETWORK_ONLY and not runs):
            missing.append(name)
    assert missing == []
