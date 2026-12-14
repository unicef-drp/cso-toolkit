"""The Stata part of the API-surface lock, and tests of tools/api_surface.py's parser.

Each public Stata command's -syntax- statement must match the "stata" section of
conformance/fixtures/expected/api_surface.json. Read from the .ado files, so it
needs no Stata and runs in CI. R and Python check their own sections
(r/tests/testthat/test-api_surface.R, python/tests/test_api_surface.py).

    python -m pytest tools
"""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
spec = importlib.util.spec_from_file_location("api_surface", HERE / "api_surface.py")
api = importlib.util.module_from_spec(spec)
spec.loader.exec_module(api)


def surface_file() -> dict:
    return json.loads((REPO / api.REL).read_text(encoding="utf-8"))


def test_every_stata_command_and_option_matches_the_api_surface_file():
    have, want = api.surface_stata(REPO), surface_file()["stata"]
    diff = [f"new command, not in the file: {c}" for c in sorted(set(have) - set(want))]
    diff += [f"in the file, no longer a command: {c}" for c in sorted(set(want) - set(have))]
    diff += [f"{c}: the file has `{want[c]}`, the code has `{have[c]}`"
             for c in sorted(set(have) & set(want)) if have[c] != want[c]]
    assert not diff, ("The Stata commands differ from " + api.REL + ":\n  " + "\n  ".join(diff)
                      + "\nIf the change is meant, run python tools/api_surface.py --write and say so in NEWS.")


def test_the_file_has_a_section_per_language_and_the_tool_writes_it_back_unchanged():
    s = surface_file()
    assert set(s) == {"about", "r", "python", "stata"}
    assert all(s[lang] for lang in ("r", "python", "stata"))
    assert (REPO / api.REL).read_text(encoding="utf-8") == api.render(s)


def test_the_syntax_of_the_program_named_after_the_file_is_read(tmp_path):
    ado = tmp_path / "dw_demo.ado"
    ado.write_text(
        "*! dw_demo\n"
        "program define _dw_demo_helper\n"
        "    syntax , wrong(string)\n"
        "end\n"
        "/* syntax , commented(string) */\n"
        "program define dw_demo, rclass\n"
        "    version 16\n"
        "    syntax , FILEname(string) ///\n"
        "        [ TOL(real 1e-8)   NOSidecar ]   // a trailing comment\n"
        "    display \"`filename'\"\n"
        "end\n", encoding="utf-8")
    assert api.stata_syntax(ado) == "syntax , FILEname(string) [ TOL(real 1e-8) NOSidecar ]"


def test_a_two_pass_syntax_is_read_whole(tmp_path):
    ado = tmp_path / "dw_two.ado"
    ado.write_text(
        "program define dw_two\n"
        "    local zero `\"`0'\"'\n"
        "    syntax , [noOVERwrite *]\n"
        "    local 0 `\"`zero'\"'\n"
        "    syntax , FILEname(string) [ OVERwrite ]\n"
        "end\n", encoding="utf-8")
    assert api.stata_syntax(ado) == "syntax , [noOVERwrite *] | syntax , FILEname(string) [ OVERwrite ]"


def test_a_command_with_no_syntax_statement_is_an_error(tmp_path):
    ado = tmp_path / "dw_none.ado"
    ado.write_text("program define dw_none\n    display 1\nend\n", encoding="utf-8")
    try:
        api.stata_syntax(ado)
    except ValueError as e:
        assert "no syntax statement in program dw_none" in str(e)
    else:
        raise AssertionError("expected a ValueError")


def test_internal_helpers_are_not_public_commands():
    names = [p.name for p in api.stata_commands(REPO)]
    assert names and not [n for n in names if n.startswith("_")]
