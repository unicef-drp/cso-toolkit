"""An ado file may hold no loop or block outside its programs.

Stata's ``do`` accepts a ``foreach`` between two programs; the same file then
stops with error 9611 when Stata loads it to run the command.
"""
import re
from pathlib import Path

import pytest

ADO = sorted((Path(__file__).resolve().parents[2] / "stata" / "src").glob("*.ado"))
BLOCK = re.compile(r"^\s*(?:(?:capture|cap|quietly|qui|noisily|noi)\s+)*(foreach|forvalues|forv|while|if)\b")
BEGIN = re.compile(r"^\s*(?:(?:capture|cap)\s+)?(?:program\s+def\w*\s+\S|prog\s+def\w*\s+\S|mata\s*:\s*$)")


def top_level_blocks(text):
    """The lines that open a loop or an ``if`` outside a program or Mata."""
    found, inside = [], False
    for number, line in enumerate(text.splitlines(), 1):
        if inside:
            inside = not re.match(r"^end\s*$", line)
        elif BEGIN.match(line):
            inside = True
        elif BLOCK.match(line):
            found.append(number)
    return found


@pytest.mark.parametrize("path", ADO, ids=lambda p: p.name)
def test_no_loop_outside_a_program(path):
    assert top_level_blocks(path.read_text(encoding="utf-8")) == []


def test_the_check_sees_a_loop():
    text = "program define a\n  foreach x in 1 {\n  }\nend\nforeach f in b c {\n}\nmata:\nif (1) x\nend\n"
    assert top_level_blocks(text) == [5]
