"""The list of warning codes against the code of the three languages (#602).

conformance/warning_codes.json is the list. Each language holds a table of the
same codes, and raises them by name; no language is run here, the source is
read.
    python -m pytest conformance/tests
"""
from __future__ import annotations

import ast
import json
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
LIST = json.loads((ROOT / "conformance" / "warning_codes.json").read_text(encoding="utf-8"))
CODES = {c["code"]: c for c in LIST["codes"]}
WANT = {k: (c["level"]["producer"], c["level"]["reviewer"], c["file"]) for k, c in CODES.items()}
SOURCES = {"r": ("r/R", "*.R", r'(?:\.dw_(?:warn|stop)\(\s*|\bcode = (?:if \(.*\) )?|\belse |\badd\()"([A-Z][A-Z0-9_]+)"'),
           "python": ("python/src", "*.py", r'(?:(?<![\w.])_(?:warn|stop)|\badd)\(\s*"([A-Z0-9_]+)"'),
           "stata": ("stata/src", "*.ado", r'(?:_dw_warn\s+|_(?:csov|dwrun)_(?:warn|stop)\(")([A-Z0-9_]+)"?\s*,|_dwdl_coded ([A-Z_]+) |"([A-Z][A-Z_]+)\|')}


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
    return {next(filter(None, m.groups())) for p in (ROOT / folder).glob(pattern)
            for m in re.finditer(call, p.read_text(encoding="utf-8"))}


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


def uncoded(lang: str, text: str) -> list:
    """The lines of a source file that warn without a code (#602).

    Stata has no warning of its own: a line that displays "Warning: ", or a
    "Fix: " that is not in the colour of an error or is followed by
    -continue-, is one.
    """
    if lang == "python":
        return [n.lineno for n in ast.walk(ast.parse(text)) if isinstance(n, ast.Call) and
                isinstance(n.func, ast.Attribute) and n.func.attr in ("warn", "warn_explicit", "warning")]
    lines, found = text.split("\n"), []
    for i, line in enumerate(lines):
        if lang == "r":
            code = re.sub(r'"(?:[^"\\]|\\.)*"', '""', line).split("#")[0]
            if re.search(r"(?<![\w.])warning\(", code):
                found.append(i + 1)
        elif not line.lstrip().startswith(("*", "//")) and re.search(r"\bdi(?:splay)?\b|printf\(|_say\(", line):
            after = next((x for x in lines[i + 1:] if not re.search(r"\bdi(?:splay)? as error", x)), "")
            red = ("error" in line or "{err}" in line) and after.strip() != "continue"
            if re.search(r"(?i)\bwarning: ", line) or (re.search(r"\bFix: ", line) and not red):
                found.append(i + 1)
    return found


@pytest.mark.parametrize("lang", sorted(SOURCES))
def test_no_warning_without_a_code(lang):
    folder, pattern, _ = SOURCES[lang]
    helper = {"r": "dw_io.R", "python": "dw_warnings.py", "stata": "_dw_warn.ado"}[lang]
    found = {p.name: uncoded(lang, p.read_text(encoding="utf-8")) for p in sorted((ROOT / folder).glob(pattern))}
    assert len(found.pop(helper)) == 1, "the one place that shows a warning"
    assert {k: v for k, v in found.items() if v} == {}, "raise it with a code (conformance/warning_codes.json)"


@pytest.mark.parametrize("lang,text", [
    ("r", '\tif (n) warning("[cso_toolkit.f] no code", call. = FALSE)'),
    ("python", 'import warnings\nwarnings.warn("no code")'),
    ("python", '_log.warning("no code")'),
    ("stata", '    noi di as txt "{phang}[cso_toolkit.f] Warning: no code{p_end}"'),
    ("stata", '    noi di as txt "{phang}  Fix: no code.{p_end}"'),
    ("stata", '    noi di as error "{phang}  Fix: no code.{p_end}"\n    continue')])
def test_a_warning_without_a_code_is_found(lang, text):
    assert uncoded(lang, text)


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
            if not line.lstrip().startswith("*") for n in re.findall(r"\b(?:exit |error |_dwdl_stop |_dwdl_coded \w+ |rc\()(\d+)\b", line)}
    page = read("book/appendices/c-error-taxonomy.qmd").split("{#sec-stata-numbers}", 1)[1].split("\n## ", 1)[0]
    assert set(re.findall(r"^\| (\d+) \|", page, re.M)) == used - {"0"}
