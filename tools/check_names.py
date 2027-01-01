"""Check the public names against the naming scheme (#363).

    python tools/check_names.py     # exit 1 and list the problems, if any

Fails when:

1. an exported name does not follow the scheme: `dw_` for the toolkit's
   functions and commands, `cso_toolkit_` for its maintenance functions.
   An old name of a renamed function is allowed (R keeps each as a stub
   that stops, #363), and so are the names in EXCEPTIONS below, each with
   its reason;
2. R and Python disagree on which names were renamed and removed, or with
   conformance/removed_names.json; an old name is not exported in R (its
   stub), or is still exported in Python, where it was removed; or its new
   name is not exported; or a command removed from Stata has no stub. The tables are R's stubs
   (`old <- function(...) .dw_defunct("old", "new"...)`) and
   python/src/_deprecation.py RENAMED;
3. a name is defined in more than one file: any top-level name in r/R/ (R
   loads the files into one namespace), a public top-level function or
   class in python/src/, a program in stata/src/;
4. a function is missing from a language without a note saying why
   (book/_data/coverage.json; the same check `sh tools/docs-tables --check`
   makes);
5. a public Stata command has no help file, or the packages in stata/ (what
   `net install` copies) do not list each .ado and .sthlp file of stata/src/
   once, in its own package, or one lists more files than Stata takes;
6. a public function or command is not named in README.md (in backticks,
   as `name` or `name()`), so the README's function lists stay complete.

Standard library only. Run by python/tests via tools/test_check_names.py,
so CI runs it with the Python tests.
"""
from __future__ import annotations

import ast
import importlib.util
import re
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# What net install copies: each package of stata/ and the files that belong in
# it. Stata refuses a package of more than 100 files ("package file too long",
# r(640)), so the commands, their helpers and their help are three packages.
STATA_PACKAGE_MAX = 100
STATA_PACKAGES = {
    "cso_toolkit": lambda n: n.endswith(".ado") and not n.startswith("_"),
    "cso_toolkit_helpers": lambda n: n.endswith(".ado") and n.startswith("_"),
    "cso_toolkit_help": lambda n: n.endswith(".sthlp"),
}

# Exported names outside the scheme, each with its reason.
EXCEPTIONS = {
    "create_dw_sector_script": "scaffolds a DW-Production sector; create_* names the "
                               "scaffolding family, and a rename would break every profile",
    "create_official_stats_project": "scaffolding family (create_*), called once per repository",
    "create_research_project": "scaffolding family (create_*), called once per repository",
}

# Old names in one language only, with the reason.
ONE_LANGUAGE_OLD_NAMES = {
    "dw_regions": ("r", "renamed dw_aggregate_groupings() in v0.15.0, before Python had it"),
}

R_OLD = re.compile(r'^(\w+) <- function\(\.\.\.\) \.dw_defunct\("\1", "(\w+)"', re.M)

REMOVED = "conformance/removed_names.json"


def r_exports(root: Path = ROOT) -> set:
    text = (root / "r" / "NAMESPACE").read_text(encoding="utf-8")
    return set(re.findall(r"^export\(([^)]+)\)", text, re.M))


def python_exports(root: Path = ROOT) -> set:
    tree = ast.parse((root / "python" / "src" / "__init__.py").read_text(encoding="utf-8"))
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "__all__"
                                                for t in node.targets):
            return {n for n in ast.literal_eval(node.value) if not n.startswith("_")}
    raise SystemExit("[check_names] python/src/__init__.py has no __all__ list.")


def stata_exports(root: Path = ROOT) -> set:
    return {p.stem for p in (root / "stata" / "src").glob("*.ado") if not p.stem.startswith("_")}


def r_renamed(root: Path = ROOT) -> dict:
    out = {}
    for p in sorted((root / "r" / "R").glob("*.R")):
        for old, new in R_OLD.findall(p.read_text(encoding="utf-8")):
            out[old] = new
    return out


def python_renamed(root: Path = ROOT) -> dict:
    tree = ast.parse((root / "python" / "src" / "_deprecation.py").read_text(encoding="utf-8"))
    for node in tree.body:
        target = node.target if isinstance(node, ast.AnnAssign) else (
            node.targets[0] if isinstance(node, ast.Assign) else None)
        if isinstance(target, ast.Name) and target.id == "RENAMED":
            return ast.literal_eval(node.value)
    raise SystemExit("[check_names] python/src/_deprecation.py has no RENAMED table.")


def scheme_problems(exports: dict, old_names: set) -> list:
    out = []
    for lang, names in exports.items():
        for n in sorted(names):
            if n.startswith(("dw_", "cso_toolkit_")) or n in old_names or n in EXCEPTIONS:
                continue
            out.append(f"{lang}: `{n}` does not start with dw_ or cso_toolkit_ (rename it, "
                       f"or add it to EXCEPTIONS in tools/check_names.py with the reason)")
    return out


def renamed_problems(r_table: dict, py_table: dict, exports: dict) -> list:
    out = []
    for old in sorted(set(r_table) ^ set(py_table)):
        out.append(f"`{old}` is an old name in {'R' if old in r_table else 'Python'} only: "
                   f"rename it in both languages")
    for old in sorted(set(r_table) & set(py_table)):
        if r_table[old] != py_table[old]:
            out.append(f"`{old}` is renamed {r_table[old]} in R but {py_table[old]} in Python")
    for lang, table in (("r", r_table), ("python", py_table)):
        for old, new in sorted(table.items()):
            if lang == "r" and old not in exports[lang]:
                out.append(f"{lang}: the old name `{old}` is not exported (R keeps it as a stub)")
            if lang == "python" and old in exports[lang]:
                out.append(f"{lang}: the old name `{old}` is still in __all__ (it was removed)")
            if new not in exports[lang]:
                out.append(f"{lang}: `{old}` is renamed `{new}`, which is not exported")
    return out


def removed_list(root: Path = ROOT) -> dict:
    """{language: {old name: new name}} from conformance/removed_names.json."""
    import json
    rows = json.loads((root / REMOVED).read_text(encoding="utf-8"))["removed"]
    return {lang: {r["name"]: r["replacement"] for r in rows if lang in r["languages"]}
            for lang in ("r", "python", "stata")}


def stata_stub_problems(listed: dict, root: Path = ROOT) -> list:
    """A command removed from Stata stays as a stub that names the new one."""
    out = []
    for old, new in sorted(listed["stata"].items()):
        ado = root / "stata" / "src" / f"{old}.ado"
        if not ado.is_file() or f"use {new}." not in ado.read_text(encoding="utf-8"):
            out.append(f"stata: `{old}` was removed ({REMOVED}); keep stata/src/{old}.ado as a stub "
                       f"that stops and says `use {new}.`")
    return out


def removed_list_problems(r_table: dict, py_table: dict, listed: dict) -> list:
    out = []
    for lang, table in (("r", r_table), ("python", py_table)):
        if table != listed[lang]:
            extra = sorted(set(table) - set(listed[lang]))
            missing = sorted(set(listed[lang]) - set(table))
            differ = sorted(k for k in set(table) & set(listed[lang]) if table[k] != listed[lang][k])
            out.append(f"{lang}: the old names do not follow {REMOVED} (not listed: {extra}; "
                       f"listed but not in the code: {missing}; other replacement: {differ})")
    return out


def duplicate_problems(root: Path = ROOT) -> list:
    out = []
    seen = defaultdict(set)
    for p in (root / "r" / "R").glob("*.R"):
        for m in re.finditer(r"^([A-Za-z.][A-Za-z0-9._]*)\s*(?:<-|=)", p.read_text(encoding="utf-8"), re.M):
            seen[("R", m.group(1))].add(p.name)
    for p in (root / "python" / "src").glob("*.py"):
        if p.name == "__init__.py":
            continue
        for node in ast.parse(p.read_text(encoding="utf-8")).body:
            if isinstance(node, (ast.FunctionDef, ast.ClassDef)) and not node.name.startswith("_"):
                seen[("Python", node.name)].add(p.name)
    for p in (root / "stata" / "src").glob("*.ado"):
        for name in re.findall(r"^\s*program\s+(?:define\s+)?(\w+)", p.read_text(encoding="utf-8",
                                                                             errors="replace"), re.M):
            if name not in ("drop", "define", "dir", "list"):
                seen[("Stata", name)].add(p.name)
    for (lang, name), files in sorted(seen.items()):
        if len(files) > 1:
            out.append(f"{lang}: `{name}` is defined in {len(files)} files ({', '.join(sorted(files))}): "
                       f"keep one definition")
    return out


def coverage_problems(root: Path = ROOT) -> list:
    spec = importlib.util.spec_from_file_location("gen_tables", root / "book" / "_scripts" / "gen_tables.py")
    gt = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(gt)
    import json
    notes = json.loads((root / "book" / "_data" / "coverage.json").read_text(encoding="utf-8"))
    return gt.coverage(notes)[2]


def stata_package_problems(root: Path = ROOT) -> list:
    src = root / "stata" / "src"
    files = {p.name for p in src.iterdir() if p.suffix in (".ado", ".sthlp")}
    out = [f"stata: `{c}` has no help file ({c}.sthlp)"
           for c in sorted(stata_exports(root)) if f"{c}.sthlp" not in files]
    toc = root / "stata" / "stata.toc"
    offered = re.findall(r"^p (\S+)", toc.read_text(encoding="utf-8"), re.M) if toc.exists() else []
    for name, belongs in STATA_PACKAGES.items():
        pkg = root / "stata" / f"{name}.pkg"
        if name not in offered:
            out.append(f"stata: stata.toc does not list the package {name}")
        if not pkg.exists():
            out.append(f"stata: stata/{name}.pkg is missing")
            continue
        # Every file line counts: f and F, and g and G, which name a platform first.
        paths = re.findall(r"^(?:[fF]|[gG]\s+\S+)\s+(\S+)", pkg.read_text(encoding="utf-8"), re.M)
        lines = [p[len("src/"):] if p.startswith("src/") else p for p in paths]
        listed, want = set(lines), {n for n in files if belongs(n)}
        out += [f"stata: {name}.pkg does not list src/{n}" for n in sorted(want - listed)]
        out += [f"stata: {name}.pkg lists {p}, which is not in stata/src"
                for p in sorted(set(paths)) if p not in {f"src/{n}" for n in files}]
        out += [f"stata: {name}.pkg lists src/{n}, which belongs in another package"
                for n in sorted((listed & files) - want)]
        out += [f"stata: {name}.pkg lists src/{n} more than once" for n in sorted(listed) if lines.count(n) > 1]
        if len(lines) > STATA_PACKAGE_MAX:
            out.append(f"stata: {name}.pkg lists {len(lines)} files, and net install takes at most "
                       f"{STATA_PACKAGE_MAX}: split it")
    return out


def readme_problems(names: set, root: Path = ROOT) -> list:
    text = (root / "README.md").read_text(encoding="utf-8")
    return [f"README.md does not name `{n}`: add it to its family's table under "
            f"\"What's inside\"" for n in sorted(names)
            if not re.search(r"`" + re.escape(n) + r"(\(\))?`", text)]


def problems(root: Path = ROOT) -> list:
    exports = {"r": r_exports(root), "python": python_exports(root), "stata": stata_exports(root)}
    r_table, py_table = r_renamed(root), python_renamed(root)
    listed = (removed_list_problems(r_table, py_table, removed_list(root))
              + stata_stub_problems(removed_list(root), root))
    r_table.update({k: None for k, (lang, _) in ONE_LANGUAGE_OLD_NAMES.items() if lang == "r"})
    old_names = set(r_table) | set(py_table)
    r_table = {k: v for k, v in r_table.items() if v is not None}
    return (scheme_problems(exports, old_names) + renamed_problems(r_table, py_table, exports) + listed
            + duplicate_problems(root) + coverage_problems(root) + stata_package_problems(root)
            + readme_problems(set().union(*exports.values()) - old_names, root))


def main() -> int:
    found = problems()
    if found:
        print("[check_names] the public names break the naming scheme (#363):")
        for p in found:
            print("  - " + p)
        return 1
    print("[check_names] PASS: every public name follows the naming scheme.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
