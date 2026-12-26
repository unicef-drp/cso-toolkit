"""Check-record templates, as the Python scaffolder writes them (#571).

Parity with ``r/tests/testthat/test-check-records.R`` for the two fixes of
#571: the ``EXEMPT_PATHS`` step of ``check-record.yml`` matches a file in a
subfolder while that folder is checked out, and the ``sidecars`` check of
``tools/check.R`` reads a Stata sidecar's ``sha256`` when it is there. The
step runs in bash with ``gh`` stubbed; ``tools/check.R`` runs in R. Each test
is skipped where its program is missing.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest
import yaml

import cso_toolkit as m
from cso_test_helpers import git


def _bash():
    # On Windows, bash.exe on the PATH can be the WSL launcher: take the
    # bash beside sh (Git for Windows, Rtools) instead.
    if os.name == "nt":
        sh = shutil.which("sh")
        cand = Path(sh).with_name("bash.exe") if sh else None
        return str(cand) if cand and cand.is_file() else None
    return shutil.which("bash")


def _rscript():
    cand = os.environ.get("RSCRIPT") or shutil.which("Rscript")
    if not cand:
        for p in sorted(Path("C:/Program Files/R").glob("R-*/bin/Rscript.exe")):
            cand = str(p)
    return cand


def _slash(p: Path) -> str:
    return str(p).replace(os.sep, "/")


@pytest.mark.skipif(not _bash(), reason="bash not available")
def test_exempt_paths_match_a_nested_file_with_the_folder_checked_out(tmp_path):
    root = tmp_path / "proj"
    m.create_research_project(root, "single-producer")
    wf = yaml.safe_load((root / ".github" / "workflows" / "check-record.yml").read_text(encoding="utf-8"))
    steps = wf["jobs"]["check-record"]["steps"]
    run = next(s["run"] for s in steps if s.get("id") == "exempt")
    co = tmp_path / "checkout"                    # the checked-out commit
    (co / "docs" / "handbook" / "chapters").mkdir(parents=True)
    (co / "docs" / "handbook" / "index.html").write_text("x\n", encoding="utf-8")
    script = tmp_path / "exempt.sh"
    script.write_bytes(('gh() { cat "$GH_STUB"; }\n' + run).encode("utf-8"))

    def exempt(changed, patterns="docs/handbook/*"):
        stub, out = tmp_path / "files.txt", tmp_path / "github_output.txt"
        stub.write_bytes(("\n".join(changed) + "\n").encode("utf-8"))
        out.write_bytes(b"")
        env = {**os.environ, "EXEMPT_PATHS": patterns, "GH_STUB": _slash(stub),
               "GITHUB_OUTPUT": _slash(out), "PR": "1", "GITHUB_REPOSITORY": "owner/repo"}
        res = subprocess.run([_bash(), _slash(script)], cwd=co, env=env,
                             capture_output=True, text=True)
        return res, out.read_text(encoding="utf-8").split()

    res, output = exempt(["docs/handbook/index.html", "docs/handbook/chapters/new.html"])
    assert res.returncode == 0, res.stderr
    assert output == ["exempt=true"]
    res, output = exempt(["docs/handbook/chapters/new.html", "R/clean.R"])
    assert output == ["exempt=false"]
    assert "needs a record: R/clean.R" in res.stdout


@pytest.mark.skipif(not _rscript(), reason="R not available")
def test_sidecars_check_reads_a_stata_sha256_when_present(tmp_path):
    root = tmp_path / "proj"
    m.create_research_project(root, "single-producer")
    git(root, "init", "-q")
    sidecar = root / "data" / "out.dta.provenance.json"
    sig = "9:9(12345):1234567890:0987654321"

    def check(**keys):
        p = {"format": "dw_save.provenance/1", "path": "data/out.dta",
             "written_at": "2026-12-26T10:00:00Z", "user": "tester", "dw_mode": "producer", **keys}
        sidecar.write_text(json.dumps(p, indent=2) + "\n", encoding="utf-8")
        git(root, "add", "-A")
        res = subprocess.run([_rscript(), "--no-init-file", "tools/check.R"], cwd=root,
                             env={**os.environ, "CHECKS": "sidecars"},
                             capture_output=True, text=True)
        if "the jsonlite package is not installed" in res.stdout + res.stderr:
            pytest.skip("jsonlite not installed")
        return res

    both = check(datasignature=sig, sha256="ab" * 32)
    assert "data/out.dta.provenance.json" in git(root, "ls-files").splitlines()  # the .gitignore keeps it
    assert both.returncode == 0, both.stdout + both.stderr
    # No hasher worked: Stata leaves the sha256 key out and datasignature stands alone.
    alone = check(datasignature=sig)
    assert alone.returncode == 0, alone.stdout + alone.stderr
    bad = check(datasignature=sig, sha256="4b7e0c9d2a")
    assert bad.returncode == 1
    assert "sha256 is not a 64-character hex digest" in bad.stdout + bad.stderr
    nosig = check(sha256="ab" * 32)
    assert nosig.returncode == 1
    assert "missing key(s): datasignature" in nosig.stdout + nosig.stderr
