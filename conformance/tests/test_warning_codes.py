"""The list of warning codes against the code of the three languages (#602).

conformance/warning_codes.json is the list. Each language holds a table of the
same codes, and raises them by name; no language is run here, the source is
read.
    python -m pytest conformance/tests
"""
from __future__ import annotations

import json
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
LIST = json.loads((ROOT / "conformance" / "warning_codes.json").read_text(encoding="utf-8"))
CODES = {c["code"]: c for c in LIST["codes"]}
WANT = {k: (c["level"]["producer"], c["level"]["reviewer"], c["file"]) for k, c in CODES.items()}
SOURCES = {"r": ("r/R", "*.R", r'\.dw_warn\(\s*"([A-Z0-9_]+)"'),
           "python": ("python/src", "*.py", r'(?<![\w.])_warn\(\s*"([A-Z0-9_]+)"'),
           "stata": ("stata/src", "*.ado", r"_dw_warn\s+([A-Z0-9_]+)\s*,")}


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def table(lang: str) -> dict:
    if lang == "r":
        rows = re.findall(r'^\t([A-Z0-9_]+)\s*= list\(producer = "(\w+)",\s*reviewer = "(\w+)",\s*file = (TRUE|FALSE)\)',
                          read("r/R/dw_io.R"), re.M)
        return {c: (p, r, f == "TRUE") for c, p, r, f in rows}
    if lang == "python":
        rows = re.findall(r'^    "([A-Z0-9_]+)": \("(\w+)", "(\w+)", (True|False)\)', read("python/src/dw_warnings.py"), re.M)
        return {c: (p, r, f == "True") for c, p, r, f in rows}
    rows = re.findall(r'^    local ([A-Z0-9_]+)\s+"(\w+)\s+(\w+)\s+([01])"', read("stata/src/_dw_warn.ado"), re.M)
    return {c: (p, r, f == "1") for c, p, r, f in rows}


def raised(lang: str) -> set:
    folder, pattern, call = SOURCES[lang]
    return {c for p in (ROOT / folder).glob(pattern) for c in re.findall(call, p.read_text(encoding="utf-8"))}


def test_the_list_is_sorted_and_complete():
    codes = [c["code"] for c in LIST["codes"]]
    assert codes == sorted(set(codes))
    for c in LIST["codes"]:
        assert set(c) == {"code", "meaning", "fix", "level", "file", "languages"}
        assert c["meaning"].endswith(".") and c["fix"].endswith(".")
        assert set(c["level"].values()) <= {"note", "warning", "stop"}
        assert set(c["languages"]) <= set(SOURCES) and c["languages"]


@pytest.mark.parametrize("lang", sorted(SOURCES))
def test_each_language_has_the_same_table(lang):
    assert table(lang) == WANT


@pytest.mark.parametrize("lang", sorted(SOURCES))
def test_each_code_is_raised_where_the_list_says(lang):
    assert raised(lang) == {k for k, c in CODES.items() if lang in c["languages"]}


def test_the_stata_help_lists_every_code():
    page = read("stata/src/dw_warnings.sthlp").split("{title:Codes}", 1)[1].split("{marker examples}", 1)[0]
    assert re.findall(r"^\{cmd:([A-Z0-9_]+)\} \{hline 2\}", page, re.M) == sorted(CODES)


def test_the_fields_are_the_same():
    want = LIST["fields"]
    r = read("r/R/dw_io.R").split(".dw_warning_fields <- c(", 1)[1].split(")", 1)[0]
    py = read("python/src/dw_warnings.py").split("_FIELDS = [", 1)[1].split("]", 1)[0]
    assert re.findall(r'"(\w+)"', r) == want
    assert re.findall(r'"(\w+)"', py) == want
    for f in ("_dw_warn", "dw_warnings"):
        st = re.search(r"^    local fields (.*)$", read(f"stata/src/{f}.ado"), re.M)
        assert st and st.group(1).split() == want


def test_the_handbook_explains_each_stata_error_number():
    """Appendix C says what each number that a command stops with means here."""
    used = {n for p in (ROOT / "stata" / "src").glob("*.ado") for line in p.read_text(encoding="utf-8").splitlines()
            if not line.lstrip().startswith("*") for n in re.findall(r"\b(?:exit|error|_dwdl_stop) (\d+)\b", line)}
    page = read("book/appendices/c-error-taxonomy.qmd").split("{#sec-stata-numbers}", 1)[1].split("\n## ", 1)[0]
    assert set(re.findall(r"^\| (\d+) \|", page, re.M)) == used - {"0"}
