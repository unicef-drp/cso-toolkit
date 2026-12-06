"""Run dw_load_config in a child Stata with a changed environment.

Used by test_config_user_block.do, check 9. Stata reads its environment
once, at launch, so the user-lookup order can only be checked in a fresh
Stata. Called through Stata's Python (Stata 16+):

    python script "stata/tests/child_stata_user.py", args(<repo> <cfg>
        <sysdir_stata> <edition_real> NAME=value ...)

Sets the global cub_child_user to the r(user) the child's dw_load_config
returned, or to "SKIP: <reason>" when no Stata executable is found.
"""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

import sfi


def stata_exe(sysdir: str, edition: str):
    exe = os.environ.get("STATA_EXE", "")
    if exe and Path(exe).exists():
        return exe
    ed = edition.upper()
    for name in (f"Stata{ed}-64.exe", f"Stata{ed}.exe", "Stata-64.exe",
                 f"Stata{ed}.app/Contents/MacOS/stata-{ed.lower()}",
                 f"stata-{ed.lower()}", "stata"):
        p = Path(sysdir) / name
        if p.exists():
            return str(p)
    return None


def main(argv: list) -> str:
    repo, cfg, sysdir, edition, *assign = argv
    exe = stata_exe(sysdir, edition)
    if exe is None:
        return "SKIP: no Stata executable found (set STATA_EXE)"
    env = dict(os.environ)
    for a in assign:
        k, _, v = a.partition("=")
        if v:
            env[k] = v
        else:
            env.pop(k, None)
    work = Path(tempfile.mkdtemp(prefix="cso_cub_child_"))
    out = (work / "user.txt").as_posix()
    src = Path(repo, "stata", "src").as_posix()
    (work / "child.do").write_text(
        f'adopath ++ "{src}"\n'
        f'capture noisily dw_load_config, filepath("{Path(cfg).as_posix()}") project(proj-x)\n'
        'local u `"`r(user)\'"\'\n'
        'tempname fh\n'
        f'file open `fh\' using "{out}", write text replace\n'
        'file write `fh\' `"`u\'"\' _n\n'
        'file close `fh\'\n'
        'exit, clear STATA\n',
        encoding="utf-8")
    flag = "/e" if os.name == "nt" else "-b"
    try:
        subprocess.run([exe, flag, "do", "child.do"], cwd=work, env=env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=180)
    except subprocess.TimeoutExpired:
        pass                      # batch Stata may hang after it has finished
    p = Path(out)
    return p.read_text(encoding="utf-8").strip() if p.exists() else "NO RESULT"


sfi.Macro.setGlobal("cub_child_user", main(sys.argv[1:]))
