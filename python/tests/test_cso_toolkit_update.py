"""cso_toolkit_update: the whole update of a consumer repository, up to the
commit.  Mirror of r/tests/testthat/test-cso_toolkit_update.R.

Offline: a throwaway upstream repository with tags v0.1.0 and v0.2.0 stands
in for cso-toolkit, read through ``toolkit_source``; a consumer repository
(git, branch main) holds 00_functions/ at v0.1.0.  v0.2.0 changes a.R, b.R
and p.py, drops gone.R and kept.R, and adds n.R (the replacement for gone.R)
and x.R.  The consumer edited b.R and kept.R and lists both under
local_edits.
"""

from __future__ import annotations

import hashlib
import importlib
import re
import shutil
import types
from pathlib import Path

import pytest

from cso_toolkit import _state, cso_toolkit_update
from cso_test_helpers import git

sync = importlib.import_module("cso_toolkit.cso_toolkit_sync")

NEWS_1 = "# NEWS\n\n## v0.1.0 (2026-01-01)\n\n### Added\n\n- first release\n"
NEWS_2 = ("# NEWS\n\n## v0.2.0 (2026-02-01)\n\n### Changed\n\n- a.R now returns a list\n\n"
          "### Removed\n\n- gone.R, replaced by n.R; kept.R\n\n"
          "## v0.1.0 (2026-01-01)\n\n### Added\n\n- first release\n")

MANIFEST = (
    "# Vendoring manifest\n"
    'source: "unicef-drp/cso-toolkit"\n'
    'pulled_version: "v0.1.0"\n'
    'pulled_date: "2026-01-02"\n'
    'pulled_by: "someone"\n'
    "\n"
    "vendored:\n"
    "  - a.R\n  - b.R\n  - c.R\n  - gone.R   # replaced upstream\n  - kept.R\n  - p.py\n"
    "\n"
    "local_edits:\n  - b.R\n  - kept.R\n"
)

MESSAGE = [
    "Update cso-toolkit v0.1.0 -> v0.2.0",
    "",
    "Release: unicef-drp/cso-toolkit v0.2.0 (%SHA7%)",
    "Updated: a.R, p.py",
    "Added: n.R",
    "Dropped: gone.R",
    "Skipped, local edits: b.R",
    "Kept, not in v0.2.0 (edited here, or not from v0.1.0): kept.R",
    "New in v0.2.0, not taken: x.R",
    "Verified: 4 vendored file(s) match v0.2.0, line endings aside; the files: block matches "
    "the files on disk",
    "Tests: passed: git --version",
]


def put(d: Path, rel: str, text: str) -> None:
    p = d / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_bytes(text.encode("utf-8"))


def make_upstream(root: Path, removed: str = None, name: str = "upstream") -> Path:
    if shutil.which("git") is None:
        pytest.skip("git not installed")
    d = root / name
    d.mkdir(parents=True)
    put(d, "r/DESCRIPTION", "Package: csotoolkit\nVersion: 0.0.1\n")
    for f in ("a", "b", "c", "gone", "kept"):
        put(d, f"r/R/{f}.R", f"# {f} at v0.1.0\n")
    put(d, "python/src/p.py", "# p at v0.1.0\n")
    put(d, "NEWS.md", NEWS_1)
    git(d, "init", "--quiet")
    git(d, "add", "-A")
    git(d, "commit", "--quiet", "-m", "v0.1.0")
    git(d, "tag", "v0.1.0")
    for f in ("a", "b"):
        put(d, f"r/R/{f}.R", f"# {f} at v0.2.0\n")
    for f in ("n", "x"):
        put(d, f"r/R/{f}.R", f"# {f}, new in v0.2.0\n")
    put(d, "python/src/p.py", "# p at v0.2.0\n")
    (d / "r/R/gone.R").unlink()
    (d / "r/R/kept.R").unlink()
    put(d, "NEWS.md", NEWS_2)
    if removed is not None:
        put(d, "conformance/removed_names.json", removed)
    git(d, "add", "-A")
    git(d, "commit", "--quiet", "-m", "v0.2.0")
    git(d, "tag", "-a", "v0.2.0", "-m", "v0.2.0")
    return d


def make_repo(root: Path, up: Path, name: str = "repo", files_block: bool = False,
              check: str = None, manifest: str = MANIFEST) -> Path:
    d = root / name
    fd = d / "00_functions"
    fd.mkdir(parents=True)
    sha = git(up, "rev-list", "-n", "1", "v0.1.0")
    for f in ("a.R", "b.R", "c.R", "gone.R", "kept.R"):
        (fd / f).write_bytes(sync._cso_git_blob(up, sha, f"r/R/{f}"))
    (fd / "p.py").write_bytes(sync._cso_git_blob(up, sha, "python/src/p.py"))
    put(fd, "b.R", "# b at v0.1.0, edited here\n")
    put(fd, "kept.R", "# kept at v0.1.0, edited here\n")
    if files_block:
        fs = ["a.R", "b.R", "c.R", "gone.R", "kept.R", "p.py"]
        manifest += "\nfiles:\n" + "".join(
            f'  {f}: "{hashlib.sha256((fd / f).read_bytes()).hexdigest()}"\n' for f in fs)
    put(fd, ".toolkit_manifest.yml", manifest)
    put(d, "README.md", "# consumer\n")
    if check is not None:
        put(d, "tools/check", check)
    git(d, "init", "--quiet")
    git(d, "symbolic-ref", "HEAD", "refs/heads/main")
    for k, v in (("user.name", "test"), ("user.email", "test@example.org"),
                 ("core.autocrlf", "false"), ("commit.gpgsign", "false")):
        git(d, "config", k, v)
    git(d, "add", "-A")
    git(d, "commit", "--quiet", "-m", "vendor-v0.1.0")
    return fd


def mf(fd: Path) -> list:
    return (fd / ".toolkit_manifest.yml").read_text(encoding="utf-8").splitlines()


def head(fd: Path) -> str:
    return git(fd.parent, "rev-parse", "HEAD")


def branch(fd: Path) -> str:
    return git(fd.parent, "symbolic-ref", "--short", "HEAD")


def branches(fd: Path) -> list:
    return sorted(git(fd.parent, "for-each-ref", "--format=%(refname:short)", "refs/heads").split("\n"))


def commit_msg(fd: Path) -> str:
    return git(fd.parent, "log", "-1", "--format=%B").rstrip("\n")


def changed(fd: Path) -> list:
    return git(fd.parent, "show", "--name-status", "--format=", "HEAD").split("\n")


def snap(fd: Path) -> dict:
    return {p.name: p.read_bytes() for p in sorted(fd.iterdir()) if p.is_file()}


@pytest.fixture
def env(tmp_path, monkeypatch):
    """upstream + a maker of consumer repositories; producer mode."""
    monkeypatch.delenv("CSO_TOOLKIT_ROOT", raising=False)
    up = make_upstream(tmp_path)
    n = [0]

    def repo(apis: bool = True, **kw) -> Path:
        n[0] += 1
        fd = make_repo(tmp_path, up, name=f"repo{n[0]}", **kw)
        monkeypatch.setattr(_state, "dwFunct", str(fd), raising=False)
        monkeypatch.setattr(_state, "dw_apis_allowed", apis, raising=False)
        return fd
    return up, repo


def upd(up, *a, **kw):
    kw.setdefault("toolkit_source", up)
    kw.setdefault("verbose", False)
    with pytest.warns(UserWarning):    # kept.R: not in the release, kept as vendored
        return cso_toolkit_update(*a, **kw)


def test_update_end_to_end(env):
    up, repo = env
    fd = repo(files_block=True)
    main = head(fd)
    res = upd(up, "v0.2.0", add=["n.R"], test_command=["git", "--version"])
    sha7 = git(up, "rev-list", "-n", "1", "v0.2.0")[:7]
    assert branch(fd) == "chore/vendor-cso-toolkit-v0.2.0"
    assert git(fd.parent, "rev-parse", "main") == main
    assert git(fd.parent, "rev-parse", "HEAD~1") == main
    assert res["commit"] == head(fd)
    assert res["base"] == "main"
    assert commit_msg(fd) == "\n".join(MESSAGE).replace("%SHA7%", sha7)
    assert sorted(changed(fd)) == sorted([
        "M\t00_functions/.toolkit_manifest.yml", "M\t00_functions/a.R",
        "D\t00_functions/gone.R", "A\t00_functions/n.R", "M\t00_functions/p.py"])
    assert git(fd.parent, "status", "--porcelain") == ""
    assert (fd / "a.R").read_bytes() == b"# a at v0.2.0\n"
    assert (fd / "n.R").read_bytes() == b"# n, new in v0.2.0\n"
    assert (fd / "b.R").read_bytes() == b"# b at v0.1.0, edited here\n"
    assert (fd / "kept.R").read_bytes() == b"# kept at v0.1.0, edited here\n"
    assert not (fd / "gone.R").exists()
    assert not (fd / "x.R").exists()
    lines = mf(fd)
    i, k = lines.index("vendored:"), lines.index("local_edits:")
    assert lines[i:k - 1] == ["vendored:", "  - a.R", "  - b.R", "  - c.R", "  - kept.R",
                              "  - p.py", "  - n.R"]
    assert 'pulled_version: "v0.2.0"' in lines
    fb = lines[lines.index("files:") + 1:]
    assert [ln.strip().split(":")[0] for ln in fb] == ["a.R", "b.R", "c.R", "kept.R", "p.py", "n.R"]
    assert res["updated"] == ["a.R", "p.py"]
    assert res["added"] == ["n.R"]
    assert res["dropped"] == ["gone.R"]
    assert res["skipped"] == ["b.R"]
    assert res["kept"] == ["kept.R"]
    assert res["not_taken"] == ["x.R"]
    gitdir = git(fd.parent, "rev-parse", "--absolute-git-dir")
    assert res["pr_body_file"] == f"{gitdir}/CSO_TOOLKIT_UPDATE_PR.md"
    body = Path(res["pr_body_file"]).read_bytes().decode("utf-8")
    assert body == res["pr_body"]
    assert body.startswith("Updates the vendored cso-toolkit from v0.1.0 to v0.2.0 "
                           f"(unicef-drp/cso-toolkit, commit `{sha7}`)")
    assert "\n- Dropped: gone.R\n" in body
    assert ("Release notes flagged Breaking or Changed (read them before merging):\n"
            "- v0.2.0: ### Changed\n") in body
    assert res["commands"] == [
        "git push -u <remote> chore/vendor-cso-toolkit-v0.2.0",
        "gh pr create --base main --head chore/vendor-cso-toolkit-v0.2.0 --title "
        f"\"Update cso-toolkit v0.1.0 -> v0.2.0\" --body-file \"{res['pr_body_file']}\""]
    assert git(fd.parent, "remote") == ""


def test_update_push_names_origin(env):
    up, repo = env
    fd = repo()
    git(fd.parent, "remote", "add", "origin", "https://example.org/never-contacted.git")
    (fd.parent / ".checks").mkdir()                     # keeps check records
    res = upd(up, "v0.2.0", test_command=False)
    assert res["commands"][:2] == ["sh tools/check --record",
                                   "git push -u origin chore/vendor-cso-toolkit-v0.2.0"]
    assert res["tests"] == "turned off"
    msg = commit_msg(fd)
    assert msg.endswith("\nTests: turned off")
    assert ("\nVerified: 3 vendored file(s) match v0.2.0, line endings aside; no files: block\n"
            in msg)
    assert "\nNew in v0.2.0, not taken: n.R, x.R\n" in msg


def test_update_runs_tools_check_and_stops_on_failure(env):
    if shutil.which("sh") is None:
        pytest.skip("sh not on the PATH")
    up, repo = env
    fd = repo(check="echo checks-ran > ran.txt\nexit 0\n")
    res = upd(up, "v0.2.0")
    assert res["tests"] == "passed: sh tools/check"
    assert (fd.parent / "ran.txt").exists()
    assert "ran.txt" not in [c.split("\t", 1)[1] for c in changed(fd)]

    fd2 = repo(check="exit 3\n")
    main = head(fd2)
    with pytest.raises(RuntimeError) as e:
        upd(up, "v0.2.0")
    msg = str(e.value)
    assert "[cso_toolkit.cso_toolkit_update] The tests failed (sh tools/check exited with 3)." in msg
    assert "git checkout -f main, then git branch -D chore/vendor-cso-toolkit-v0.2.0" in msg
    assert head(fd2) == main
    assert branch(fd2) == "chore/vendor-cso-toolkit-v0.2.0"
    assert "M  00_functions/a.R" in git(fd2.parent, "status", "--porcelain").split("\n")


def test_update_without_tests_says_so(env):
    up, repo = env
    fd = repo()
    res = upd(up, "v0.2.0")
    assert res["tests"] == "none found (no tools/check in the repository)"
    assert commit_msg(fd).endswith("\nTests: none found (no tools/check in the repository)")


def test_update_dry_run(env):
    up, repo = env
    fd = repo()
    put(fd, "c.R", "# c, uncommitted\n")
    before = snap(fd)
    res = upd(up, "v0.2.0", add=["n.R"], dry_run=True)
    assert snap(fd) == before
    assert branches(fd) == ["main"]
    assert res["commit"] is None
    act = dict(zip(res["files"]["file"], res["files"]["action"]))
    assert act["a.R"] == "would_update"
    assert act["n.R"] == "would_add"
    assert act["kept.R"] == "kept"
    assert "gone.R" not in act
    assert res["dropped"] == ["gone.R"]
    assert res["not_taken"] == ["x.R"]
    assert len(res["problems"]) == 1
    assert "has uncommitted changes:" in res["problems"][0]
    assert res["news"][0] == "   ## v0.2.0 (2026-02-01)"


def test_update_refusals(env, monkeypatch):
    up, repo = env
    fd = repo()

    def refused(pattern, *a, **kw):
        before, h = snap(fd), head(fd)
        kw.setdefault("test_command", False)
        with pytest.raises(Exception) as e:
            cso_toolkit_update(*a, toolkit_source=up, verbose=False, **kw)
        msg = str(e.value)
        assert msg.startswith("[cso_toolkit.cso_toolkit_update] "), msg
        assert pattern in msg, msg
        assert "\n  Fix: " in msg
        assert snap(fd) == before
        assert head(fd) == h

    monkeypatch.setattr(_state, "dw_apis_allowed", False, raising=False)
    refused("Forbidden in reviewer mode.", "v0.2.0")
    monkeypatch.setattr(_state, "dw_apis_allowed", True, raising=False)
    refused("`target_version` is required.")
    refused("nope.R is not a file of cso-toolkit v0.2.0", "v0.2.0", add=["nope.R"])
    refused("a.R is already vendored.", "v0.2.0", add=["a.R"])
    refused("`add` must name files", "v0.2.0", add=["sub/"])
    refused("The test command's program, no-such-program-here, is not on the PATH.", "v0.2.0",
            test_command=["no-such-program-here"])
    refused("The test command's program, no-such-program-here, is not on the PATH.", "v0.2.0",
            test_command="no-such-program-here")              # one string: the program, as in R
    git(fd.parent, "branch", "chore/vendor-cso-toolkit-v0.2.0")
    refused("Branch chore/vendor-cso-toolkit-v0.2.0 already exists.", "v0.2.0")
    git(fd.parent, "branch", "-D", "chore/vendor-cso-toolkit-v0.2.0")
    put(fd.parent, "README.md", "# consumer, edited\n")
    refused("has uncommitted changes:", "v0.2.0")
    git(fd.parent, "checkout", "--quiet", "--", "README.md")
    git(fd.parent, "config", "status.showUntrackedFiles", "no")     # must not hide it
    put(fd, "scratch.R", "# untracked, in the vendored folder\n")
    refused("?? 00_functions/scratch.R", "v0.2.0")
    (fd / "scratch.R").unlink()
    git(fd.parent, "checkout", "--quiet", "--detach")
    refused("HEAD is detached", "v0.2.0")
    git(fd.parent, "checkout", "--quiet", "main")
    assert branches(fd) == ["main"]
    # An add file already in the folder (here committed, not vendored).
    put(fd, "x.R", "# the consumer's own x.R\n")
    git(fd.parent, "add", "-A")
    git(fd.parent, "commit", "--quiet", "-m", "own-x.R")
    refused("x.R is already in ", "v0.2.0", add=["x.R"])
    assert branches(fd) == ["main"]
    # A README.md that the update would make ambiguous (*.R and, added, *.py).
    fd3 = repo(manifest=MANIFEST.replace("  - p.py\n", "  - README.md\n"))
    git(fd3.parent, "rm", "--quiet", "00_functions/p.py")
    git(fd3.parent, "commit", "--quiet", "-m", "no-p.py")
    h3 = head(fd3)
    with pytest.raises(ValueError) as e:
        cso_toolkit_update("v0.2.0", add=["p.py"], toolkit_source=up, test_command=False,
                           verbose=False)
    assert "Cannot tell which README.md the vendored copy follows." in str(e.value)
    assert branches(fd3) == ["main"]
    assert head(fd3) == h3
    assert git(fd3.parent, "status", "--porcelain") == ""
    flow = MANIFEST.replace(
        "vendored:\n  - a.R\n  - b.R\n  - c.R\n  - gone.R   # replaced upstream\n  - kept.R\n  - p.py\n",
        "vendored: [a.R, b.R, c.R, gone.R, kept.R, p.py]\n")
    fd2 = repo(manifest=flow)
    with pytest.raises(ValueError) as e:
        cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=False, verbose=False)
    assert "The manifest's `vendored:` list cannot be edited line by line." in str(e.value)
    assert branches(fd2) == ["main"]
    assert git(fd2.parent, "status", "--porcelain") == ""


def test_update_drops_only_unchanged_files_pulled_version_shipped(env):
    up, repo = env
    # gone.R as shipped: dropped. kept.R as shipped but under local_edits by a
    # path: kept. own.R, never in a release: kept. In the package copy,
    # local_config.py is the consumer's own and ignored by git: kept.
    man = MANIFEST.replace("  - p.py\n", "  - own.R\n  - cso_toolkit/\n")
    man = man[:-len("  - kept.R\n")] + "  - 00_functions/kept.R\n"
    fd = repo(manifest=man)
    sha = git(up, "rev-list", "-n", "1", "v0.1.0")
    (fd / "kept.R").write_bytes(sync._cso_git_blob(up, sha, "r/R/kept.R"))
    put(fd, "own.R", "# the consumer's own\n")
    (fd / "cso_toolkit").mkdir()
    (fd / "cso_toolkit" / "p.py").write_bytes(sync._cso_git_blob(up, sha, "python/src/p.py"))
    put(fd.parent, ".gitignore", "00_functions/cso_toolkit/local_config.py\n")
    git(fd.parent, "add", "-A")
    git(fd.parent, "commit", "--quiet", "-m", "own-files")
    put(fd, "cso_toolkit/local_config.py", "TOKEN_FILE = 'here'\n")
    res = upd(up, "v0.2.0", test_command=False)
    assert res["dropped"] == ["gone.R"]
    assert res["kept"] == ["kept.R", "own.R", "cso_toolkit/local_config.py"]
    assert not (fd / "gone.R").exists()
    for f in ("kept.R", "own.R", "cso_toolkit/local_config.py"):
        assert (fd / f).exists()
    assert (fd / "cso_toolkit" / "p.py").read_bytes() == b"# p at v0.2.0\n"
    assert ("\nKept, not in v0.2.0 (edited here, or not from v0.1.0): kept.R, own.R, "
            "cso_toolkit/local_config.py\n") in commit_msg(fd)

    # A dropped file edited here, though not under local_edits: kept.
    fd2 = repo(manifest=MANIFEST[:-len("  - kept.R\n")])
    res = upd(up, "v0.2.0", test_command=False)
    assert res["dropped"] == ["gone.R"]
    assert res["kept"] == ["kept.R"]
    assert (fd2 / "kept.R").read_bytes() == b"# kept at v0.1.0, edited here\n"

    # pulled_version not a version (inrepo): nothing can be told from the
    # release, so nothing is deleted, and the title shows it as it is.
    fd3 = repo(manifest=MANIFEST.replace('pulled_version: "v0.1.0"', 'pulled_version: "inrepo"'))
    res = upd(up, "v0.2.0", test_command=False)
    assert res["from"] == "inrepo"
    assert res["dropped"] == []
    assert res["kept"] == ["gone.R", "kept.R"]
    assert commit_msg(fd3).startswith("Update cso-toolkit inrepo -> v0.2.0\n")
    assert ("\nNew in v0.2.0, not taken: cannot tell (the pulled_version tag is not readable)\n"
            in commit_msg(fd3))


def test_update_already_there_and_downgrade(env, capsys):
    up, repo = env
    fd = repo(manifest=MANIFEST.replace('pulled_version: "v0.1.0"', 'pulled_version: "v0.2.0"'))
    assert cso_toolkit_update("v0.2.0", toolkit_source=up, verbose=False) is None
    capsys.readouterr()
    cso_toolkit_update("0.2.0", toolkit_source=up)
    assert "already at v0.2.0" in capsys.readouterr().out
    with pytest.raises(ValueError, match="v0.1.0 is older than the vendored v0.2.0"):
        cso_toolkit_update("v0.1.0", toolkit_source=up, verbose=False)
    assert branches(fd) == ["main"]


# --- regression tests for the paths the tests above do not reach ------------------------

def test_update_refuses_bad_arguments_and_a_folder_outside_git(env, monkeypatch, tmp_path):
    up, repo = env
    fd = repo()
    before, h = snap(fd), head(fd)
    with pytest.raises(ValueError, match="`test_command` must be a program and its arguments"):
        cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=3, verbose=False)
    with pytest.raises(ValueError, match="`test_command` must be a program and its arguments"):
        cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=[], verbose=False)
    with pytest.raises(ValueError, match="`branch` must be one valid branch name"):
        cso_toolkit_update("v0.2.0", toolkit_source=up, branch="bad..name", test_command=False,
                           verbose=False)
    real_which = shutil.which
    monkeypatch.setattr(shutil, "which", lambda p, *a, **k: None if p == "git" else real_which(p, *a, **k))
    with pytest.raises(RuntimeError, match="The update makes a branch and a commit, but git is not on the PATH"):
        cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=False, verbose=False)
    monkeypatch.setattr(shutil, "which", real_which)
    assert snap(fd) == before and head(fd) == h and branches(fd) == ["main"]
    # The same vendored folder, but not in a git repository.
    monkeypatch.setenv("GIT_CEILING_DIRECTORIES", str(tmp_path))
    loose = tmp_path / "loose" / "00_functions"
    loose.mkdir(parents=True)
    for f in fd.iterdir():
        if f.is_file():
            (loose / f.name).write_bytes(f.read_bytes())
    monkeypatch.setattr(_state, "dwFunct", str(loose), raising=False)
    with pytest.raises(RuntimeError, match="is not in a git repository"):
        cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=False, verbose=False)
    assert not (loose.parent / ".git").exists()


@pytest.mark.filterwarnings("ignore::UserWarning")
def test_update_stops_when_the_pull_does_not_verify(env, monkeypatch):
    up, repo = env
    real = sync._cso_pull_impl
    target = {}

    def pull_then_spoil(*a, **kw):
        out = real(*a, **kw)
        if not a[3] and "spoil" in target:      # the real pull, not the dry run
            target["spoil"]()
        return out
    monkeypatch.setattr(sync, "_cso_pull_impl", pull_then_spoil)

    # A vendored file that does not end up as the tag's bytes.
    fd = repo()
    main = head(fd)
    target["spoil"] = lambda: (fd / "a.R").write_bytes(b"# not the release's a.R\n")
    with pytest.raises(RuntimeError) as e:
        cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=False, verbose=False)
    msg = str(e.value)
    assert "[cso_toolkit.cso_toolkit_update] The update did not verify." in msg
    assert "files that differ from v0.2.0: a.R\n" in msg
    assert "no files: block" in msg
    assert "git checkout -f main, then git branch -D chore/vendor-cso-toolkit-v0.2.0" in msg
    assert head(fd) == main
    assert branch(fd) == "chore/vendor-cso-toolkit-v0.2.0"

    # A files: block that no longer lists the files on disk.
    fd2 = repo(files_block=True)
    main2 = head(fd2)

    def spoil_block():
        p = fd2 / ".toolkit_manifest.yml"
        p.write_bytes(re.sub(rb'(\n  a\.R: ")[0-9a-f]{64}', rb"\g<1>" + b"0" * 64,
                             p.read_bytes()))
    target["spoil"] = spoil_block
    with pytest.raises(RuntimeError) as e:
        cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=False, verbose=False)
    msg = str(e.value)
    assert "files that differ from v0.2.0: none\n" in msg
    assert "the files: block does NOT match the files on disk" in msg
    assert head(fd2) == main2


@pytest.mark.filterwarnings("ignore::UserWarning")
def test_update_reports_a_commit_a_hook_refuses(env):
    if shutil.which("sh") is None:
        pytest.skip("sh not on the PATH")
    up, repo = env
    fd = repo()
    main = head(fd)
    hooks = fd.parent / "hooks"
    put(hooks, "pre-commit", "#!/bin/sh\necho refused-by-hook >&2\nexit 1\n")
    (hooks / "pre-commit").chmod(0o755)
    git(fd.parent, "config", "core.hooksPath", str(hooks))
    with pytest.raises(RuntimeError) as e:
        cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=False, verbose=False)
    msg = str(e.value)
    assert "[cso_toolkit.cso_toolkit_update] git did not commit (a hook may have refused):" in msg
    assert "refused-by-hook" in msg
    assert "the update is staged on chore/vendor-cso-toolkit-v0.2.0" in msg
    assert head(fd) == main
    assert branch(fd) == "chore/vendor-cso-toolkit-v0.2.0"
    assert "M  00_functions/a.R" in git(fd.parent, "status", "--porcelain").split("\n")


@pytest.mark.filterwarnings("ignore::UserWarning")
def test_update_prints_notes_plan_and_next_steps(env, capsys):
    up, repo = env
    repo()
    res = cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=["git", "--version"],
                             dry_run=True)
    out = capsys.readouterr().out
    assert "[cso_toolkit.cso_toolkit_update] release notes v0.1.0 -> v0.2.0" in out
    assert "!! " in out
    assert "[cso_toolkit.cso_toolkit_update] plan v0.1.0 -> v0.2.0 in " in out
    assert "   drop (not in v0.2.0): gone.R\n" in out
    assert "   keep (not in v0.2.0; edited here, or not from v0.1.0): kept.R\n" in out
    assert "   add (add=): none\n" in out
    assert "   new in v0.2.0, not taken: n.R, x.R (pass add= to take them)\n" in out
    assert "   tests: git --version\n" in out
    assert "dry run: a real run would go ahead. Nothing written, no branch made." in out
    assert res["commit"] is None
    res = cso_toolkit_update("v0.2.0", toolkit_source=up, test_command=["git", "--version"])
    out = capsys.readouterr().out
    assert "[cso_toolkit.cso_toolkit_update] running the tests: git --version" in out
    assert (f"[cso_toolkit.cso_toolkit_update] committed {res['commit'][:7]} on "
            "chore/vendor-cso-toolkit-v0.2.0: \"Update cso-toolkit v0.1.0 -> v0.2.0\". "
            "Nothing pushed.") in out
    assert "   git push -u <remote> chore/vendor-cso-toolkit-v0.2.0\n" in out
    assert f"pull-request body ({res['pr_body_file']}):" in out


def test_news_show_without_news(tmp_path, capsys):
    if shutil.which("git") is None:
        pytest.skip("git not installed")
    d = tmp_path / "nonews"
    put(d, "r/R/a.R", "# a\n")
    git(d, "init", "--quiet")
    git(d, "add", "-A")
    git(d, "commit", "--quiet", "-m", "one")
    tree = types.SimpleNamespace(dir=d, sha=git(d, "rev-parse", "HEAD"))
    assert sync._cso_news_show("f", tree, "v0.1.0", "v0.2.0", False) == {"lines": [], "flagged": []}
    assert capsys.readouterr().out == ""
    assert sync._cso_news_show("f", tree, "v0.1.0", "v0.2.0", True) == {"lines": [], "flagged": []}
    assert capsys.readouterr().out == "[cso_toolkit.f] no NEWS.md at v0.2.0\n"


def test_files_block_helpers_on_odd_lines():
    a, b, c = "a" * 64, "b" * 64, "c" * 64
    lines = ["pulled_version: \"v0.1.0\"", "files:", "  # hashes", '  "a.R": "pending"',
             "  stray text", f'  b.R: "{a}"', f'  c.R: "{b}"', "next: 1"]
    out = sync._cso_files_block_set(lines, 1, {"a.R": "1" * 64, "b.R": c, "n.R": "2" * 64})
    assert out == ["pulled_version: \"v0.1.0\"", "files:", "  # hashes",
                   '  "a.R": "' + "1" * 64 + '"', "  stray text", f'  b.R: "{c}"',
                   '  n.R: "' + "2" * 64 + '"', "next: 1"]
    assert sync._cso_files_block_read(out, 1) == {"a.R": "1" * 64, "b.R": c, "n.R": "2" * 64}
    # A line with no hash reads as None; the stray line is not an entry.
    assert sync._cso_files_block_read(lines, 1) == {"a.R": None, "b.R": a, "c.R": b}


# --- calls to removed names (#363) -------------------------------------------------
# v0.2.0 lists old_a (R and Python) and old_b (R) as removed in it, and old_c
# as removed in v0.3.0. The consumer calls all three and defines old_b.
REMOVED = ('{"removed": ['
           '{"name": "old_a", "replacement": "dw_a", "removed_in": "0.2.0", "languages": ["r", "python"]}, '
           '{"name": "old_b", "replacement": "dw_b", "removed_in": "0.2.0", "languages": ["r"]}, '
           '{"name": "old_c", "replacement": "dw_c", "removed_in": "0.3.0", "languages": ["r"]}]}')
USE = "x <- old_a(1)\n# old_a(2)\ny <- old_b(3); z <- old_c(4)\n"


def scripts(fd: Path) -> None:
    put(fd.parent, "scripts/use.R", USE)
    put(fd.parent, "scripts/mine.R", "old_b <- function(...) NULL\n")
    git(fd.parent, "add", "-A")
    git(fd.parent, "commit", "--quiet", "-m", "scripts")


def test_update_lists_calls_to_removed_names(tmp_path, monkeypatch, capsys):
    monkeypatch.delenv("CSO_TOOLKIT_ROOT", raising=False)
    up = make_upstream(tmp_path, removed=REMOVED, name="upstream_rm")
    fd = make_repo(tmp_path, up, name="rm1")
    scripts(fd)
    monkeypatch.setattr(_state, "dwFunct", str(fd), raising=False)
    monkeypatch.setattr(_state, "dw_apis_allowed", True, raising=False)
    dry = upd(up, "v0.2.0", dry_run=True, test_command=False, verbose=True)
    rc = dry["removed_calls"]
    assert rc == {"calls": [{"file": "scripts/use.R", "line": 1, "language": "r", "old": "old_a",
                             "new": "dw_a"}],
                  "own": [{"name": "old_b", "language": "r", "file": "scripts/mine.R", "line": 1}]}
    plan = capsys.readouterr().out
    assert "   calls to names v0.2.0 removes: 1 (rename them; the update does not)" in plan
    assert "      scripts/use.R:1  old_a() -> dw_a()" in plan
    assert "      defined in this repository, not flagged: old_b" in plan
    res = upd(up, "v0.2.0", test_command=False)
    assert res["removed_calls"] == rc
    assert res["pr_body"].endswith(
        "\n\nCalls to names v0.2.0 removes (rename each; the update does not):\n"
        "- `scripts/use.R:1`: `old_a()` -> `dw_a()`\n"
        "Names this repository defines itself, not flagged: `old_b` (`scripts/mine.R:1`).\n")
    assert "old_a" not in res["message"]          # the commit message is unchanged
    # A report: the scripts are not renamed.
    assert (fd.parent / "scripts" / "use.R").read_bytes() == USE.encode()


def test_update_release_without_list_adds_nothing(env):
    up, repo = env
    fd = repo()
    scripts(fd)
    dry = upd(up, "v0.2.0", dry_run=True, test_command=False)
    assert "removed_calls" in dry and dry["removed_calls"] is None
    res = upd(up, "v0.2.0", test_command=False)
    assert res["removed_calls"] is None
    assert "removes" not in res["pr_body"]


def test_scan_root_leaves_out_the_vendored_copy(tmp_path, monkeypatch):
    assert sync._cso_scan_root(tmp_path, {"vendored": ["a.R"]})["exclude"] == []   # outside the working folder
    monkeypatch.chdir(tmp_path)
    (tmp_path / "00_functions").mkdir()
    assert sync._cso_scan_root(tmp_path / "00_functions", {})["exclude"] == ["00_functions"]
    assert sync._cso_scan_root(tmp_path, {"vendored": ["a.R", "b.py"]})["exclude"] == ["a.R", "b.py"]
