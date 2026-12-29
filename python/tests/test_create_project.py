"""create_research_project / create_official_stats_project — Python parity
with ``r/tests/testthat/test-create_project.R``: the files written, refusal
to replace existing files, overwrite, workflows, vendoring, cso_project.yml,
the shipped template copies, and byte-for-byte parity with the R sibling
when R is available.
"""

from __future__ import annotations

import datetime as dt
import os
import re
import shutil
import subprocess
from pathlib import Path
from typing import Optional

import pytest
import yaml

import cso_toolkit as m
from cso_toolkit import create_project as cp
from cso_test_helpers import git

REPO = Path(__file__).resolve().parents[2]
PKG_TEMPLATES = Path(cp.__file__).resolve().parent / "templates"

RESEARCH_FILES = sorted([
    ".checks/README.md", ".claude/settings.json", ".gitattributes", ".githooks/pre-push",
    ".github/workflows/check-record.yml", ".gitignore", "00_functions/README.md", "CONTRIBUTING.md",
    "R/README.md", "README.md", "cso_project.yml", "data/README.md",
    "data/input_manifest.csv", "data/provenance/README.md", "docs/README.md",
    "output/README.md", "paper/README.md", "profile_proj.R", "references/README.md",
    "tests/testthat.R", "tests/testthat/helper-project.R",
    "tests/testthat/test-project.R", "tools/check", "tools/check.R", "AGENTS.md", "CLAUDE.md", "decisions.md",
])
OFFICIAL_FILES = sorted([
    ".checks/README.md", ".claude/settings.json", ".gitattributes", ".githooks/pre-push",
    ".github/workflows/check-record.yml", ".gitignore", "00_documentation/README.md",
    "00_functions/README.md", "01_dw_prep/README.md", "01_dw_prep/010_metadata/README.md",
    "01_dw_prep/011_rawdata/README.md", "01_dw_prep/012_codes/README.md", "CONTRIBUTING.md",
    "README.md", "_config_template/user_config.yml", "cso_project.yml",
    "inputs/README.md", "inputs/input_manifest.csv", "profile_proj.R", "releases/README.md",
    "tests/testthat.R", "tests/testthat/helper-project.R",
    "tests/testthat/test-project.R", "tools/check", "tools/check.R", "AGENTS.md", "CLAUDE.md", "decisions.md",
])


def on_disk(root: Path) -> list:
    return sorted(p.relative_to(root).as_posix() for p in root.rglob("*")
                  if p.is_file() and ".git" not in p.relative_to(root).parts[:1])


def stub_bytes(f: str, tag: str) -> bytes:
    return f"# stub {f} at {tag}\n".encode("utf-8")


def write_stubs(d: Path, files, tag: str) -> None:
    for f in files:
        (d / "r" / "R" / f).write_bytes(stub_bytes(f, tag))


def fake_clone(tmp_path: Path, files, tag: Optional[str] = "v9.8.7", name: str = "clone") -> Path:
    """A git repository holding r/DESCRIPTION and stub r/R/*.R files,
    committed and tagged ``tag`` (None: committed, not tagged)."""
    if shutil.which("git") is None:
        pytest.skip("git not installed")
    d = tmp_path / name
    (d / "r" / "R").mkdir(parents=True)
    (d / "r" / "DESCRIPTION").write_bytes(b"Package: csotoolkit\nVersion: 9.9.9\n")
    write_stubs(d, files, tag or "untagged")
    git(d, "init", "--quiet")
    git(d, "add", "--", "r")
    git(d, "commit", "--quiet", "-m", "stubs")
    if tag:
        git(d, "tag", tag)
    return d


def test_exported():
    assert m.create_research_project is cp.create_research_project
    assert "create_official_stats_project" in m.__all__


def test_research_files(tmp_path):
    root = tmp_path / "proj"
    res = m.create_research_project(root, "single-producer")
    assert list(res["path"]) == RESEARCH_FILES
    assert set(res["status"]) == {"written"}
    assert on_disk(root) == RESEARCH_FILES


def test_official_files(tmp_path):
    root = tmp_path / "proj"
    res = m.create_official_stats_project(root, "single-producer")
    assert list(res["path"]) == OFFICIAL_FILES
    assert on_disk(root) == OFFICIAL_FILES


def test_template_bytes(tmp_path):
    r = tmp_path / "r"
    m.create_research_project(r, "single-producer")
    assert (r / ".gitignore").read_bytes() == \
        (PKG_TEMPLATES / "gitignore" / "research-project.gitignore").read_bytes()
    assert (r / ".githooks" / "pre-push").read_bytes() == \
        (PKG_TEMPLATES / "hooks" / "pre-push").read_bytes()
    assert (r / ".gitattributes").read_bytes() == \
        (PKG_TEMPLATES / "gitattributes" / "project.gitattributes").read_bytes()
    assert b"\r" not in (r / ".githooks" / "pre-push").read_bytes()
    o = tmp_path / "o"
    m.create_official_stats_project(o, "single-producer")
    assert (o / ".gitignore").read_bytes() == \
        (PKG_TEMPLATES / "gitignore" / "official-stats.gitignore").read_bytes()


def test_per_kind_settings(tmp_path):
    r, o = tmp_path / "r", tmp_path / "o"
    m.create_research_project(r, "single-producer")
    m.create_official_stats_project(o, "single-producer")
    rchk = (r / "tools" / "check.R").read_text(encoding="utf-8").splitlines()
    ochk = (o / "tools" / "check.R").read_text(encoding="utf-8").splitlines()
    assert '  OUTPUT_DIRS = "",' in rchk
    assert '  OUTPUT_DIRS = "output outputs results wrk 013_wrkdata",' in ochk
    assert cp._DATA_DIRS_LINE in rchk
    assert '  DATA_DIRS   = "data inputs _apis _frozen 011_rawdata",' in ochk
    assert '  AUDIT_PATHS = "01_dw_prep/012_codes",' in ochk
    assert '  AUDIT_MODE  = "advisory",' in rchk
    assert '  AUDIT_MODE  = "blocking",' in ochk
    assert cp._AUDIT_MODE_LINE in (PKG_TEMPLATES / "tools" / "check.R").read_text(
        encoding="utf-8").splitlines()
    assert '  CHECKS      = "tracked-data large-files secret-scan sidecars tests",' in rchk
    for root in (r, o):
        for p in root.rglob("*"):
            if p.is_file():
                # an unfilled {{name}} placeholder (a workflow's ${{ expr }} is GitHub's)
                assert not re.search(r"(?<!\$)\{\{[a-z_]+\}\}", p.read_text(encoding="utf-8")), p


def test_profile(tmp_path):
    r, o = tmp_path / "r" / "proj", tmp_path / "o" / "proj"
    m.create_research_project(r, "multi-producer")
    m.create_official_stats_project(o, "single-producer")
    for root in (r, o):
        p = root / "profile_proj.R"
        src = p.read_text(encoding="utf-8").splitlines()
        assert "profile_proj <- TRUE" in src
        assert 'repo_name <- "proj"' in src
        # An R profile, the same bytes as R writes (test_r_python_parity);
        # R's dw_profile_review() audits it in test-create_project.R.
        assert "user_block <- " in "\n".join(src)
    assert any(line.strip().startswith("teamsWrkData <- ") for line in
               (o / "profile_proj.R").read_text(encoding="utf-8").splitlines())
    assert "teamsWrkData" not in (r / "profile_proj.R").read_text(encoding="utf-8")
    m.create_research_project(tmp_path / "my-paper.v2", "single-producer")
    assert "profile_my_paper_v2 <- TRUE" in (
        tmp_path / "my-paper.v2" / "profile_my-paper.v2.R").read_text(encoding="utf-8").splitlines()


def test_reg_413_fresh_project_has_no_audit_findings(tmp_path):
    # Python's auditor reads .py files and a new project has none, so it
    # finds nothing; R audits the same project's .R files
    # (r/tests/testthat/test-create_project.R), and the template's direct
    # YAML and JSON reads carry `# cso-allow:`.
    for name, create in (("r", m.create_research_project), ("o", m.create_official_stats_project)):
        root = tmp_path / name / "proj"
        create(root, "single-producer")
        assert len(m.dw_test_scripts(root, verbose=False)) == 0


def test_cso_project_yml(tmp_path):
    root = tmp_path / "proj"
    m.create_research_project(root, "multi-producer", members=["jpazvd", "kbarnes"])
    p = yaml.safe_load((root / "cso_project.yml").read_text(encoding="utf-8"))
    assert p["schema"] == "cso_project/1"
    assert p["collaboration"] == "multi-producer"
    assert str(p["collaboration_since"]) == dt.date.today().isoformat()
    assert p["members"] == ["jpazvd", "kbarnes"]
    assert m.dw_collaboration(root=root) == "multi-producer"


def test_collaboration_required(tmp_path):
    root = tmp_path / "proj"
    with pytest.raises(ValueError, match=r"\[cso_toolkit\.create_research_project\].*no default"):
        m.create_research_project(root)
    with pytest.raises(ValueError, match="no default"):
        m.create_official_stats_project(root, "co-producer")
    with pytest.raises(ValueError, match="plain YAML"):
        m.create_research_project(root, "single-producer", members=["a b: c"])
    assert not root.exists()


def test_refuse_then_overwrite(tmp_path):
    root = tmp_path / "proj"
    m.create_research_project(root, "single-producer")
    again = m.create_research_project(root, "single-producer")
    assert set(again["status"]) == {"unchanged"}
    (root / "README.md").write_text("my own readme\n", encoding="utf-8")
    with pytest.raises(FileExistsError, match=r"1 file\(s\) already exist(.|\n)*README.md"):
        m.create_research_project(root, "single-producer")
    assert (root / "README.md").read_text(encoding="utf-8") == "my own readme\n"
    res = m.create_research_project(root, "single-producer", overwrite=True)
    st = dict(zip(res["path"], res["status"]))
    assert st["README.md"] == "overwritten"
    assert {v for k, v in st.items() if k != "README.md"} == {"unchanged"}


def test_conflict_stops_before_any_write(tmp_path):
    root = tmp_path / "proj"
    (root / "tools").mkdir(parents=True)
    (root / "tools" / "check.R").write_text("# my checks\n", encoding="utf-8")
    with pytest.raises(FileExistsError, match="tools/check.R"):
        m.create_official_stats_project(root, "single-producer")
    assert on_disk(root) == ["tools/check.R"]


def test_workflows(tmp_path):
    root = tmp_path / "proj"
    res = m.create_research_project(root, "single-producer", workflows=True)
    wf = ["ci-contract-audit.yml", "ci-hygiene.yml", "ci-manuscript.yml", "ci-r-tests.yml"]
    for w in wf:
        assert f".github/workflows/{w}" in list(res["path"])
        assert (root / ".github" / "workflows" / w).read_bytes() == \
            (PKG_TEMPLATES / "workflows" / w).read_bytes()
        y = yaml.safe_load((root / ".github" / "workflows" / w).read_text(encoding="utf-8"))
        on = y.get("on", y.get(True))
        assert set(on) == {"workflow_dispatch", "pull_request"}
        assert on["pull_request"]["branches"] == ["main"]
    res2 = m.create_official_stats_project(tmp_path / "o", "single-producer", workflows=True)
    assert ".github/workflows/ci-manuscript.yml" not in list(res2["path"])
    assert sum(p.startswith(".github/workflows/") for p in res2["path"]) == 4  # 3 opt-in + check-record



def test_lintr_job_runs_the_local_lint_check(tmp_path):
    """#571; mirror of the test in test-create_project.R."""
    root = tmp_path / "proj"
    m.create_research_project(root, "single-producer", workflows=True)
    wf = root / ".github" / "workflows" / "ci-r-tests.yml"
    steps = yaml.safe_load(wf.read_text(encoding="utf-8"))["jobs"]["lintr"]["steps"]
    run = next(s["run"] for s in steps if s.get("name") == "lintr")
    assert run.strip() == "Rscript --no-init-file tools/check.R --only lint"
    assert "lint_dir" not in wf.read_text(encoding="utf-8")
    if not _rscript():
        pytest.skip("R not available")
    # Unvendored, TOOLKIT_DIR holds only its README: the check once stopped there.
    git(root, "init", "-q")
    res = subprocess.run([_rscript(), "--no-init-file", "tools/check.R", "--only", "lint"],
                         cwd=root, capture_output=True, text=True)
    out = res.stdout + res.stderr
    if re.search(r"^\[SKIP\] lint", out, re.M):
        pytest.skip("lintr not installed")
    assert res.returncode == 0, out
    assert re.search(r"^\[(PASS|WARN)\] lint", out, re.M), out


def test_every_action_in_the_workflow_templates_is_pinned_to_a_commit(tmp_path):
    """#571; mirror of the test in test-create_project.R."""
    root = tmp_path / "proj"
    m.create_research_project(root, "single-producer", workflows=True)
    files = sorted((root / ".github" / "workflows").glob("*.yml"))
    assert len(files) == 5
    uses = [ln for f in files for ln in f.read_text(encoding="utf-8").splitlines() if "uses:" in ln]
    assert uses
    pin = re.compile(r"uses: [A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40} # v?[0-9]+\.[0-9]+\.[0-9]+$")
    assert [u for u in uses if not pin.search(u)] == []

def _manifest(root: Path) -> dict:
    return yaml.safe_load((root / "00_functions" / "R" / ".toolkit_manifest.yml").read_text(encoding="utf-8"))


def test_vendor(tmp_path):
    files = cp._KINDS["research"]["vendor"]
    clone = fake_clone(tmp_path, files)
    root = tmp_path / "proj"
    res = m.create_research_project(root, "single-producer", vendor=True, toolkit_source=clone)
    for f in files:
        assert f"00_functions/R/{f}" in list(res["path"])
        assert (root / "00_functions" / "R" / f).read_bytes() == stub_bytes(f, "v9.8.7")
    man = _manifest(root)
    # The tag, not r/DESCRIPTION's version (9.9.9 here).
    assert man["pulled_version"] == "v9.8.7"
    assert man["pulled_commit"] == git(clone, "rev-list", "-n", "1", "v9.8.7")
    assert man["vendored"] == files
    assert man["local_edits"] == []
    assert cp._CHECKS_LINE in (root / "tools" / "check.R").read_text(encoding="utf-8").splitlines()


def test_vendor_reads_the_tag_not_the_working_tree(tmp_path):
    files = cp._KINDS["research"]["vendor"]
    clone = fake_clone(tmp_path, files)
    git(clone, "checkout", "--quiet", "-b", "feature/other")
    write_stubs(clone, files, "feature/other")
    git(clone, "commit", "--quiet", "-a", "-m", "newer")
    write_stubs(clone, files, "local edit")
    root = tmp_path / "proj"
    m.create_research_project(root, "single-producer", vendor=True, toolkit_source=clone,
                              toolkit_version="v9.8.7")
    for f in files:
        assert (root / "00_functions" / "R" / f).read_bytes() == stub_bytes(f, "v9.8.7")
    man = _manifest(root)
    assert man["pulled_commit"] == git(clone, "rev-list", "-n", "1", "v9.8.7")
    assert man["pulled_commit"] != git(clone, "rev-parse", "HEAD")


def test_vendor_version_choice(tmp_path):
    k = list(cp._VENDOR_REQUIRED)
    clone = fake_clone(tmp_path, k, tag="v1.2.0")
    for tag in ("v1.10.0", "v2.0.0-rc1"):
        write_stubs(clone, k, tag)
        git(clone, "commit", "--quiet", "-a", "-m", tag)
        git(clone, "tag", tag)

    def pulled(name, **kw):
        root = tmp_path / name
        m.create_research_project(root, "single-producer", vendor=k, toolkit_source=clone, **kw)
        return _manifest(root)["pulled_version"], (root / "00_functions" / "R" / "dw_io.R").read_bytes()

    # v1.10.0 sorts after v1.2.0 (version order), and the -rc1 tag is passed over.
    assert pulled("a") == ("v1.10.0", stub_bytes("dw_io.R", "v1.10.0"))
    assert pulled("b", toolkit_version="1.2.0") == ("v1.2.0", stub_bytes("dw_io.R", "v1.2.0"))
    assert pulled("c", toolkit_version="v2.0.0-rc1")[0] == "v2.0.0-rc1"


def test_vendor_missing_tag(tmp_path):
    clone = fake_clone(tmp_path, cp._VENDOR_REQUIRED)
    root = tmp_path / "proj"
    with pytest.raises(LookupError, match=r"\[cso_toolkit\.create_research_project\] Tag v0\.0\.1 "
                                          r"does not exist(.|\n)*Fix:(.|\n)*latest: v9\.8\.7"):
        m.create_research_project(root, "single-producer", vendor=True, toolkit_source=clone,
                                  toolkit_version="v0.0.1")
    untagged = fake_clone(tmp_path, cp._VENDOR_REQUIRED, tag=None, name="untagged")
    with pytest.raises(LookupError, match="has no release tag"):
        m.create_research_project(root, "single-producer", vendor=True, toolkit_source=untagged)
    assert not root.exists()


def test_vendor_default_set_skips_newer_helpers(tmp_path, caplog):
    clone = fake_clone(tmp_path, cp._VENDOR_REQUIRED)
    root = tmp_path / "proj"
    with caplog.at_level("INFO", logger="cso_toolkit.create_project"):
        m.create_research_project(root, "single-producer", vendor=True, toolkit_source=clone)
    assert "not in v9.8.7, so not vendored" in caplog.text and "dw_project.R" in caplog.text
    assert _manifest(root)["vendored"] == [f for f in cp._KINDS["research"]["vendor"]
                                           if f in cp._VENDOR_REQUIRED]
    root2 = tmp_path / "proj2"
    with pytest.raises(FileNotFoundError, match=r"Not in r/R/ at v9\.8\.7(.|\n)*dw_pop.R"):
        m.create_research_project(root2, "single-producer", vendor=["dw_pop.R"],
                                  toolkit_source=clone)
    clone2 = fake_clone(tmp_path, ["dw_io.R"], name="clone2")
    with pytest.raises(FileNotFoundError, match="cso_toolkit_sync.R"):
        m.create_research_project(root2, "single-producer", vendor=True, toolkit_source=clone2)
    assert not root2.exists()


def test_vendor_list_adds_required(tmp_path):
    clone = fake_clone(tmp_path, [*cp._VENDOR_REQUIRED, "dw_pop.R"])
    root = tmp_path / "proj"
    m.create_official_stats_project(root, "single-producer", vendor=["dw_pop.R"],
                                    toolkit_source=clone)
    assert _manifest(root)["vendored"] == [*cp._VENDOR_REQUIRED, "dw_pop.R"]


def test_vendor_errors(tmp_path):
    root = tmp_path / "proj"
    with pytest.raises(FileNotFoundError, match="No cso-toolkit clone"):
        m.create_research_project(root, "single-producer", vendor=True,
                                  toolkit_source=tmp_path / "nowhere")
    # A copy of the files without git history is not enough.
    plain = tmp_path / "plain"
    (plain / "r" / "R").mkdir(parents=True)
    (plain / "r" / "DESCRIPTION").write_text("Version: 1.0.0\n", encoding="utf-8")
    (plain / "r" / "R" / "dw_io.R").write_text("# dw_io\n", encoding="utf-8")
    with pytest.raises(FileNotFoundError, match="is not a git clone"):
        m.create_research_project(root, "single-producer", vendor=True, toolkit_source=plain)
    assert not root.exists()


@pytest.mark.skipif(shutil.which("git") is None, reason="git not installed")
def test_git(tmp_path):
    root = tmp_path / "proj"
    m.create_research_project(root, "single-producer", git=True)

    def g(*a):
        return subprocess.run(["git", "-C", str(root), *a], capture_output=True, text=True)
    assert g("symbolic-ref", "HEAD").stdout.strip() == "refs/heads/develop"
    assert g("config", "core.hooksPath").stdout.strip() == ".githooks"
    assert g("ls-files", "-s", "--", ".githooks/pre-push").stdout.startswith("100755 ")
    assert g("ls-files", "-s", "--", "tools/check").stdout.startswith("100755 ")
    assert g("rev-parse", "--verify", "--quiet", "HEAD").returncode != 0


def test_package_templates_match_repository():
    src = REPO / "templates"
    shipped = sorted(p.relative_to(PKG_TEMPLATES).as_posix()
                     for p in PKG_TEMPLATES.rglob("*") if p.is_file())
    assert len(shipped) > 20
    for rel in shipped:
        assert (src / rel).read_bytes() == (PKG_TEMPLATES / rel).read_bytes(), rel
    proj = sorted(p.relative_to(src).as_posix() for p in (src / "project").rglob("*") if p.is_file())
    assert proj == [s for s in shipped if s.startswith("project/")]
    # The R package ships the same copies.
    rpkg = REPO / "r" / "inst" / "templates"
    assert sorted(p.relative_to(rpkg).as_posix() for p in rpkg.rglob("*") if p.is_file()) == shipped


def _rscript():
    cand = os.environ.get("RSCRIPT") or shutil.which("Rscript")
    if not cand:
        for p in sorted(Path("C:/Program Files/R").glob("R-*/bin/Rscript.exe")):
            cand = str(p)
    return cand


@pytest.mark.skipif(not _rscript(), reason="R not available")
def test_r_python_parity(tmp_path):
    """Both languages write the same files, byte for byte."""
    clone = fake_clone(tmp_path, cp._KINDS["official-stats"]["vendor"])
    for kind, fn in (("research", "create_research_project"),
                     ("official-stats", "create_official_stats_project")):
        # Same folder name: it fills the {{project_name}} placeholder.
        py_root, r_root = tmp_path / "py" / kind, tmp_path / "r" / kind
        getattr(m, fn)(py_root, "multi-producer", members=["jpazvd", "kbarnes"],
                       title="A Title", vendor=True, toolkit_source=clone, workflows=True)
        code = (
            f"suppressMessages(pkgload::load_all({str(REPO / 'r').replace(os.sep, '/')!r}, quiet = TRUE));"
            f"invisible({fn}({str(r_root).replace(os.sep, '/')!r}, collaboration = 'multi-producer',"
            " members = c('jpazvd', 'kbarnes'), title = 'A Title', vendor = TRUE,"
            f" toolkit_source = {str(clone).replace(os.sep, '/')!r}, workflows = TRUE, verbose = FALSE))"
        )
        res = subprocess.run([_rscript(), "--no-init-file", "-e", code],
                             capture_output=True, text=True)
        if res.returncode != 0 and "there is no package called" in res.stderr:
            pytest.skip("pkgload not installed")
        assert res.returncode == 0, res.stderr
        assert on_disk(py_root) == on_disk(r_root)
        for rel in on_disk(py_root):
            assert (py_root / rel).read_bytes() == (r_root / rel).read_bytes(), rel



@pytest.mark.skipif(not _rscript(), reason="R not available")
def test_contract_audit_names_python_and_stata_files_it_does_not_read(tmp_path):
    """#571; mirror of the test of the same name in test-create_project.R."""
    root = tmp_path / "proj"
    m.create_research_project(root, "single-producer")
    git(root, "init", "-q")
    td = root / "00_functions" / "R"
    td.mkdir()
    (td / "dw_io.R").write_text("# dw_io stand-in\n", encoding="utf-8")
    # A stand-in auditor that finds a violation only when told to.
    (td / "test_scripts.R").write_text(
        "dw_test_scripts <- function(path, ...) {\n"
        "  if (nzchar(Sys.getenv('STANDIN_HIT'))) return(data.frame(file = file.path(path, 'a.R'), line = 1L, rule = 'io-read-csv'))\n"
        "  data.frame(file = character(), line = integer(), rule = character())\n"
        "}\n", encoding="utf-8")
    (root / "R" / "sub").mkdir(parents=True, exist_ok=True)
    (root / "R" / "clean.R").write_text("x <- 1\n", encoding="utf-8")

    def audit(**env):
        res = subprocess.run([_rscript(), "--no-init-file", "tools/check.R", "--only", "contract-audit"],
                             cwd=root, env={**os.environ, **env}, capture_output=True, text=True)
        return res, res.stdout + res.stderr

    res, out = audit()
    assert res.returncode == 0, out
    assert re.search(r"^\[PASS\] contract-audit", out, re.M)
    (root / "R" / "clean.py").write_text("import pandas\n", encoding="utf-8")
    (root / "R" / "sub" / "run.DO").write_text("use x\n", encoding="utf-8")
    (td / "helper.ado").write_text("program x\n", encoding="utf-8")   # the vendored folder: not named
    res, out = audit()
    assert res.returncode == 0, out
    assert re.search(r"^\[WARN\] contract-audit", out, re.M)
    assert "2 Python or Stata file(s) not audited" in out
    assert "R/clean.py" in out and "R/sub/run.DO" in out
    assert "helper.ado" not in out
    assert "cso_toolkit.dw_test_scripts(" in out
    # A violation in blocking mode still fails, and still names the unread files.
    res, out = audit(STANDIN_HIT="1", AUDIT_MODE="blocking")
    assert res.returncode == 1, out
    assert re.search(r"^\[FAIL\] contract-audit", out, re.M)
    assert "2 Python or Stata file(s) not audited" in out

def test_agent_files(tmp_path):
    """#173: AGENTS.md (embargo in official statistics), CLAUDE.md, decisions.md, settings."""
    import json
    r, o = tmp_path / "r", tmp_path / "o"
    m.create_research_project(r, "single-producer")
    m.create_official_stats_project(o, "single-producer")
    ra = (r / "AGENTS.md").read_text(encoding="utf-8")
    oa = (o / "AGENTS.md").read_text(encoding="utf-8")
    assert "profile_r.R" in ra and "{{" not in ra
    assert "Official statistics: the embargo" not in ra
    assert "Official statistics: the embargo" in oa
    assert (r / "CLAUDE.md").read_text(encoding="utf-8").strip() == "@AGENTS.md"
    s = json.loads((r / ".claude" / "settings.json").read_text(encoding="utf-8"))
    assert "Edit(**/00_functions/**)" in s["permissions"]["deny"]
    assert s["enabledPlugins"]["cso-toolkit@unicef-cso"] is True
    assert s["extraKnownMarketplaces"]["unicef-cso"]["source"]["repo"] == "unicef-drp/cso-toolkit"


@pytest.mark.parametrize("vendored", [True, False])
def test_vendor_layout(tmp_path, vendored):
    """One folder per language by default, one flat folder on request (#454)."""
    k = list(cp._VENDOR_REQUIRED)
    clone = fake_clone(tmp_path, k)

    def named(root):
        def line(rel, start):
            return next(x for x in (root / rel).read_text(encoding="utf-8").splitlines()
                        if x.strip().startswith(start))
        return [line("tools/check.R", "TOOLKIT_DIR ="), line("tests/testthat.R", "TOOLKIT_DIR <-"),
                line(f"profile_{root.name}.R", "dwFunct <-")]

    vendor = k if vendored else False
    lang, flat = tmp_path / "lang", tmp_path / "flat"
    res = m.create_research_project(lang, "single-producer", vendor=vendor, toolkit_source=clone)
    assert all('"00_functions/R"' in x for x in named(lang))
    assert ("00_functions/R/dw_io.R" in list(res["path"])) is vendored
    res = m.create_official_stats_project(flat, "single-producer", vendor=vendor,
                                          toolkit_source=clone, vendor_layout="flat")
    assert all('"00_functions"' in x for x in named(flat))
    assert ("00_functions/dw_io.R" in list(res["path"])) is vendored
    assert not [p for p in res["path"] if p.startswith("00_functions/R/")]


def test_vendor_layout_refused(tmp_path):
    with pytest.raises(ValueError, match="`vendor_layout` must be"):
        m.create_research_project(tmp_path / "bad", "single-producer", vendor_layout="both")
    assert not (tmp_path / "bad").exists()
