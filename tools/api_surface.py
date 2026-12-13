"""Write the API-surface lock: every public function's arguments and defaults, per language.

conformance/fixtures/expected/api_surface.json lists, for R, Python and Stata,
every exported function or command and its arguments with their defaults. A
test in each language compares the live code with it:

    R       r/tests/testthat/test-api_surface.R
    Python  python/tests/test_api_surface.py
    Stata   tools/test_api_surface_stata.py (reads each command's -syntax- line)

so a change to a signature is also a change to this file, and shows in review.

    python tools/api_surface.py --write    # rewrite the file from the code
    python tools/api_surface.py --stata    # print the Stata section

--write needs R with the package's dependencies (set CSO_RSCRIPT if Rscript is
not on the PATH, and R_LIBS_USER if your packages are there) and a Python that
can import the package's dependencies. It then runs tools/sync_fixtures.py, so
the manifest and R's copy follow. The R and Python sections are read by the
same helpers the tests use (helper-api_surface.R, cso_test_helpers.py).
"""

from __future__ import annotations

import glob
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REL = "conformance/fixtures/expected/api_surface.json"
ABOUT = ("The API-surface lock. For each language, every exported function or command "
         "and its arguments with their defaults, as the code declares them. Written by "
         "python tools/api_surface.py --write; compared with the code by "
         "r/tests/testthat/test-api_surface.R, python/tests/test_api_surface.py and "
         "tools/test_api_surface_stata.py. R: \"arg\" has no default, \"arg = value\" has one. "
         "Python: as in the signature without annotations, with a bare \"*\" before "
         "keyword-only parameters. "
         "Stata: the command's -syntax- statement, whitespace collapsed; two, joined by \" | \", "
         "for a command that reads its no- options on a first pass.")


# --- Stata ------------------------------------------------------------------

def stata_commands(root: Path = ROOT) -> list[Path]:
    """The public commands: stata/src/*.ado whose names do not start with _."""
    return sorted(p for p in (root / "stata" / "src").glob("*.ado") if not p.name.startswith("_"))


def logical_lines(text: str) -> list[str]:
    """The do-file's lines with /* */ comments removed and /// continuations joined."""
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    out, buf = [], ""
    for ln in text.splitlines():
        m = re.search(r"\s///.*$", " " + ln)
        if m:
            buf += (" " + ln)[: m.start()] + " "
            continue
        out.append(buf + ln)
        buf = ""
    if buf:
        out.append(buf)
    return out


def stata_syntax(path: Path) -> str:
    """The -syntax- statements of the program named after the file, whitespace collapsed.

    A program that parses its options in two passes (to tell -nooverwrite- from
    no option at all: declared beside -overwrite-, Stata reads it as turning
    -overwrite- off and sets no macro) has two statements; they are joined
    with " | ", in order.
    """
    name = path.stem
    inside = False
    found = []
    for ln in logical_lines(path.read_text(encoding="utf-8", errors="replace")):
        s = ln.strip()
        if re.match(rf"program\s+(define\s+)?{re.escape(name)}\b", s):
            inside = True
            continue
        if inside and re.match(r"end\b", s):
            break
        if inside and re.match(r"syntax\b", s):
            s = re.sub(r"\s+//.*$", "", s)
            found.append(" ".join(s.split()))
    if not found:
        raise ValueError(f"{path.name}: no syntax statement in program {name}")
    return " | ".join(found)


def surface_stata(root: Path = ROOT) -> dict:
    return {p.stem: stata_syntax(p) for p in stata_commands(root)}


# --- R and Python -----------------------------------------------------------

def rscript() -> str:
    if os.environ.get("CSO_RSCRIPT"):
        return os.environ["CSO_RSCRIPT"]
    found = shutil.which("Rscript")
    if found:
        return found
    cands = sorted(glob.glob("C:/Program Files/R/R-*/bin/Rscript.exe"),
                   key=lambda p: [int(x) for x in re.findall(r"\d+", p)])
    if cands:
        return cands[-1]
    sys.exit("api_surface: Rscript not found; set CSO_RSCRIPT.")


def surface_r(root: Path = ROOT) -> dict:
    code = (
        'suppressMessages(pkgload::load_all("r", quiet = TRUE, export_all = FALSE, helpers = FALSE));'
        'source("r/tests/testthat/helper-api_surface.R");'
        'cat(jsonlite::toJSON(api_surface_r(asNamespace("csotoolkit")), auto_unbox = FALSE))'
    )
    env = dict(os.environ)
    if os.name == "nt":
        env.pop("HOME", None)   # Git Bash's HOME hides R's own, where .Renviron lives
    res = subprocess.run([rscript(), "--no-init-file", "-e", code], cwd=root, env=env,
                         capture_output=True, text=True, encoding="utf-8")
    if res.returncode != 0:
        sys.exit("api_surface: R failed:\n" + res.stderr)
    out = res.stdout[res.stdout.index("{"):]
    return {k: list(v) for k, v in json.loads(out).items()}


def surface_python(root: Path = ROOT) -> dict:
    src = root / "python" / "src"
    spec = importlib.util.spec_from_file_location("cso_toolkit", src / "__init__.py",
                                                  submodule_search_locations=[str(src)])
    mod = importlib.util.module_from_spec(spec)
    sys.modules["cso_toolkit"] = mod
    spec.loader.exec_module(mod)
    sys.path.insert(0, str(root / "python" / "tests"))
    from cso_test_helpers import api_surface_python
    return api_surface_python(mod)


def render(surface: dict) -> str:
    return json.dumps(surface, indent=2, ensure_ascii=False) + "\n"


def main(argv: list[str]) -> int:
    if "--stata" in argv:
        print(json.dumps(surface_stata(), indent=2))
        return 0
    if "--write" in argv:
        surface = {"about": ABOUT, "r": surface_r(), "python": surface_python(),
                   "stata": surface_stata()}
        p = ROOT / REL
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(render(surface).encode("utf-8"))
        print(f"wrote {REL}: {len(surface['r'])} R, {len(surface['python'])} Python, "
              f"{len(surface['stata'])} Stata")
        sys.path.insert(0, str(ROOT / "tools"))
        import sync_fixtures
        return sync_fixtures.main([])
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
