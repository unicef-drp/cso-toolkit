"""Report the arguments that no test sets: the forgotten-argument report.

For every public R and Python function (the API-surface lock,
conformance/fixtures/expected/api_surface.json) this lists each argument and
where a test sets it:

  table   a row of an options table (conformance/fixtures/options/*.json) sets it;
  exempt  the table's `not_in_table` block names it, with the reason;
  unit    no table row sets it, but a unit test that calls the function does
          (a guess: a line in a test file that names the function, or a few
          lines after one, has `arg =` in R or `arg=` in Python);
  never   nothing found.

An alias (dw_<name> with the same arguments as <name>) is reported under
<name>, and a test that calls either counts.

    python tools/arg_coverage.py              # functions with an options table
    python tools/arg_coverage.py --all        # every public function
    python tools/arg_coverage.py --never      # only the arguments no test sets

It always exits 0: it is a report. tools/test_arg_coverage.py is the gate, and
only for the functions that have a table: there every argument must be set by a
row or named in `not_in_table`, so a new argument needs a new row.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SURFACE = ROOT / "conformance" / "fixtures" / "expected" / "api_surface.json"
TABLES = ROOT / "conformance" / "fixtures" / "options"
UNIT = {
    "r": sorted((ROOT / "r" / "tests" / "testthat").glob("test-*.R")),
    "python": sorted((ROOT / "python" / "tests").glob("test_*.py")),
}
# A call often spans lines; look this many lines past the function's name.
WINDOW = 6


def arg_names(entries: list[str]) -> list[str]:
    """The argument names in a lock entry: "a", "b = 1" (R), "c=2" or "*" (Python)."""
    return [e.split("=", 1)[0].strip() for e in entries if e.strip() != "*"]


def load_tables(folder: Path = TABLES) -> dict:
    """fn -> {"set": {lang: set of names}, "exempt": {name: reason}, "tables": [file]}.

    Names are each language's own: the table's Python names are mapped to R's
    with its `names` block.
    """
    out: dict = {}
    for path in sorted(folder.glob("*.json")):
        spec = json.loads(path.read_text(encoding="utf-8"))
        for row in spec["rows"]:
            fn = row["fn"]
            rmap = spec.get("names", {}).get(fn, {}).get("r", {})
            entry = out.setdefault(fn, {"set": {"r": set(), "python": set()},
                                        "exempt": {}, "tables": []})
            if path.name not in entry["tables"]:
                entry["tables"].append(path.name)
            names = set(row["args"]) | ({"data"} if row.get("data") else set())
            entry["set"]["python"] |= names
            entry["set"]["r"] |= {rmap.get(n, n) for n in names}
            entry["exempt"].update(spec.get("not_in_table", {}))
    return out


def aliases(functions: dict) -> dict:
    """alias -> canonical name: dw_<name> with the same arguments as <name>."""
    return {fn: fn[3:] for fn, entries in functions.items()
            if fn.startswith("dw_") and functions.get(fn[3:]) == entries}


def unit_hits(lang: str, fns: list[str], arg: str, files: dict = UNIT) -> list[str]:
    """The unit-test files that seem to set `arg` in a call to any of `fns`."""
    call = re.compile(r"(?<![\w.])(?:" + "|".join(map(re.escape, fns)) + r")\s*\(")
    setter = re.compile(rf"(?<![\w.]){re.escape(arg)}\s*=(?!=)")
    hits = []
    for f in files[lang]:
        lines = f.read_text(encoding="utf-8", errors="replace").splitlines()
        for i, ln in enumerate(lines):
            if call.search(ln) and any(setter.search(x) for x in lines[i:i + WINDOW]):
                hits.append(f.name)
                break
    return hits


def report(all_functions: bool = False, root_surface: Path = SURFACE,
           tables_dir: Path = TABLES, files: dict = UNIT) -> list[dict]:
    """One record per (language, function, argument): where a test sets it."""
    surface = json.loads(root_surface.read_text(encoding="utf-8"))
    tables = load_tables(tables_dir)
    rows = []
    for lang in ("r", "python"):
        alias = aliases(surface[lang])
        for fn, entries in sorted(surface[lang].items()):
            if fn in alias:
                continue  # reported under its canonical name, which it calls
            names = [fn] + sorted(a for a, c in alias.items() if c == fn)
            t = tables.get(fn)
            if t is None and not all_functions:
                continue
            for arg in arg_names(entries):
                if t and arg in t["set"][lang]:
                    rows.append({"lang": lang, "fn": fn, "arg": arg, "where": "table",
                                 "detail": ", ".join(t["tables"])})
                    continue
                hits = unit_hits(lang, names, arg, files)
                if t and arg in t["exempt"]:
                    where = "exempt"
                    detail = f"{t['exempt'][arg]} Unit tests that set it: {', '.join(hits) or 'none'}."
                else:
                    where, detail = ("unit", ", ".join(hits)) if hits else ("never", "")
                rows.append({"lang": lang, "fn": fn, "arg": arg, "where": where, "detail": detail})
    return rows


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--all", action="store_true", help="every public function, not only those with a table")
    ap.add_argument("--never", action="store_true", help="only the arguments no test sets")
    a = ap.parse_args(argv)
    rows = report(all_functions=a.all)
    shown = [r for r in rows if r["where"] == "never"] if a.never else rows
    for r in shown:
        print(f"{r['lang']:<7} {r['fn']:<32} {r['arg']:<22} {r['where']:<7} {r['detail']}")
    counts = {w: sum(r["where"] == w for r in rows) for w in ("table", "exempt", "unit", "never")}
    print(f"\n{len(rows)} argument(s): " + ", ".join(f"{n} {w}" for w, n in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
