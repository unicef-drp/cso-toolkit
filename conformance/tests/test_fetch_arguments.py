"""The arguments of each API source against the code of the three languages (#307).

conformance/fetch_arguments.json is the list. The request in a frozen copy's
record is built from it, so a table that differs in one language would make a
copy fetched there look like the answer to another request. No language is run
here, the source is read.
    python -m pytest conformance/tests
"""
from __future__ import annotations

import ast
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIST = json.loads((ROOT / "conformance" / "fetch_arguments.json").read_text(encoding="utf-8"))
WANT = {api: list(args.items()) for api, args in LIST["sources"].items()}


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def test_r():
    src = read("r/R/dw_api.R")
    body = src.split(".dw_fetch_args <- list(", 1)[1].split("\n)", 1)[0]
    got = {api: [(k, None if v == "NA" else v.strip('"')) for k, v in re.findall(r'(\w+) = ("[^"]*"|NA)', args)]
           for api, args in re.findall(r"^\t(\w+)\s*= c\((.*)\),?$", body, re.M)}
    assert got == WANT
    transport = re.search(r"^\.dw_fetch_transport <- c\((.*)\)$", src, re.M).group(1)
    assert re.findall(r'"(\w+)"', transport) == LIST["transport"]


def test_python():
    values = {}
    for node in ast.parse(read("python/src/dw_api.py")).body:
        target = node.target if isinstance(node, ast.AnnAssign) else node.targets[0] if isinstance(node, ast.Assign) else None
        if isinstance(target, ast.Name) and target.id in ("_FETCH_ARGS", "_FETCH_TRANSPORT"):
            values[target.id] = ast.literal_eval(node.value)
    assert {api: list(args.items()) for api, args in values["_FETCH_ARGS"].items()} == WANT
    assert list(values["_FETCH_TRANSPORT"]) == LIST["transport"]


def test_stata():
    src = read("stata/src/dw_api_fetch.ado")
    body = src.split("program define _dwaf_args, rclass", 1)[1].split("\nend", 1)[0]
    rows = re.findall(r'^    local (\w+) "(.*)"$', body, re.M)
    got = {api: [(k, d or None) for k, _, d in (a.partition("=") for a in args.split())] for api, args in rows if api != "names"}
    assert got == WANT
    skipped = re.search(r'inlist\("`base\'", (.*?)\) continue', src).group(1)
    assert re.findall(r'"(\w+)"', skipped) == LIST["transport"]
    known = re.search(r'^    local known "(.*)"$', src, re.M).group(1)
    assert sorted(known.split()) == sorted(WANT)
