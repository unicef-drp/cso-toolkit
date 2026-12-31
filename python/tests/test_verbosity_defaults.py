"""REG-411: functions whose `verbose` defaulted to True follow the session.

dw_profile_review, dw_test_scripts, dw_pop and dw_nestweight took
``verbose=True`` and printed after ``dw_verbosity(verbose=False)``. With
``verbose`` left out they now follow the session's switch; ``verbose=True``
still overrides it. Mirror: r/tests/testthat/test-verbosity-defaults.R.
"""

from __future__ import annotations

import logging
import re
from pathlib import Path

import pandas as pd
import pytest

from cso_toolkit import (_state, dw_nestweight, dw_pop, dw_profile_create,
                         dw_profile_review, dw_test_scripts, dw_verbosity)


@pytest.fixture(autouse=True)
def _restore_logger_level():
    # dw_verbosity() also sets the cso_toolkit logger's level; put it back.
    logger = logging.getLogger("cso_toolkit")
    level = logger.level
    yield
    logger.setLevel(level)


@pytest.fixture()
def pop_cache(tmp_path: Path):
    cache = tmp_path / "_apis" / "wb"
    cache.mkdir(parents=True)
    pd.DataFrame({"iso3c": ["AAA", "BBB"], "date": [2023, 2023],
                  "value": [1e6, 2e6]}).to_csv(cache / "wb_population_sp_pop_totl.csv",
                                               index=False)
    _state.configure(teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path),
                     dw_apis_allowed=False)
    return tmp_path


def _calls(tmp_path: Path):
    profile = dw_profile_create("proj-x", output_path=str(tmp_path))
    scripts = tmp_path / "scripts"
    scripts.mkdir()
    (scripts / "a.py").write_text("x = 1\n", encoding="utf-8")
    data = pd.DataFrame({"v": [1.0, None, 3.0], "s": ["a", "a", "b"], "w": [1.0, 1.0, 1.0]})
    return {
        "dw_profile_review": lambda **kw: dw_profile_review(profile, **kw),
        "dw_test_scripts": lambda **kw: dw_test_scripts(str(scripts), **kw),
        "dw_pop": lambda **kw: dw_pop(source="wb", **kw),
        "dw_nestweight": lambda **kw: dw_nestweight(data, "v", "s", weight="w", **kw),
    }


def _printed(capsys, caplog) -> str:
    cap = capsys.readouterr()
    text = cap.out + cap.err + caplog.text
    caplog.clear()
    # dw_pop() says which options it used in every call, whatever the session.
    text = re.sub(r"\[cso_toolkit\.dw_pop\] POP_OPTIONS \(note\):.*\n(?:  .*\n)*", "", text)
    return text


@pytest.mark.parametrize("fn", ["dw_profile_review", "dw_test_scripts", "dw_pop", "dw_nestweight"])
def test_reg_411_verbose_left_out_follows_the_session(fn, pop_cache, capsys, caplog):
    call = _calls(pop_cache)[fn]
    _printed(capsys, caplog)
    # The public session switch: it also sets the cso_toolkit logger's level,
    # which silences the INFO lines of dw_api_fetch() under dw_pop() (#411).
    dw_verbosity(verbose=False, debug=False)
    _printed(capsys, caplog)                           # its own confirmation line
    call()
    assert _printed(capsys, caplog) == "", fn          # session off: silent
    call(verbose=True)
    assert _printed(capsys, caplog) != "", fn          # the call overrides it
    dw_verbosity(verbose=True)
    _printed(capsys, caplog)
    call()
    assert _printed(capsys, caplog) != "", fn          # session on: prints
