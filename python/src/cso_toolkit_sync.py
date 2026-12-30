"""Vintage-management helpers for the vendored copies of cso-toolkit code.

Python port of ``r/R/cso_toolkit_sync.R``.

Helpers in ``00_functions/`` are vendored copies of cso-toolkit code,
not installed via ``pip``.  This pins the vintage per consuming repo.
``.toolkit_manifest.yml`` records the upstream release tag the copies came
from (``pulled_version``, ``pulled_commit``) and the vendored files.

* :func:`cso_toolkit_check` — checks the vendored copy against a target
  version (offline) and, in producer mode, the latest upstream tag.
* :func:`cso_toolkit_diff` — compares each vendored file with the file at a
  release tag.
* :func:`cso_toolkit_pull` — refreshes the vendored files to a release tag
  and re-pins the manifest.
* :func:`cso_toolkit_sync` — the one call: latest tag, its NEWS, diff, pull.
* :func:`cso_toolkit_update` — the whole update of a consumer: branch, drops
  and adds, pull, verify, tests, commit; prints the push and pull-request
  commands.

Upstream files always come from a release tag, never a working tree: with
``toolkit_source`` (or ``CSO_TOOLKIT_ROOT``) from that local clone's git
history (``git cat-file``; the clone is never fetched or changed);
otherwise from a shallow clone of the tag over HTTPS from
``https://github.com/<source>.git`` (works where proxies block
api.github.com).  The git helpers here are also used by
``create_project.py``.
"""

from __future__ import annotations

import datetime as _dt
import difflib
import hashlib
import json
import logging
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Union

from . import _state
from .dw_project import _current_user
from .dw_warnings import _stop, _warn

_log = logging.getLogger(__name__)


#: The folder of each language's vendored copy, in a one-folder-per-language
#: layout (<repo>/00_functions/R/, python/, stata/).
_CSO_LANG_DIRS = ("R", "python", "stata")


def _cso_manifest_path() -> Path:
    """Locate the toolkit manifest next to vendored helpers.

    ``dwFunct``, else ``<working folder>/00_functions``. When that folder has
    no manifest, its ``python/`` folder is tried: the flat layout first, then
    one folder per language."""
    root = Path(_state._get("dwFunct") or os.path.join(os.getcwd(), "00_functions"))
    flat = root / ".toolkit_manifest.yml"
    own = root / "python" / ".toolkit_manifest.yml"
    return own if not flat.exists() and own.exists() else flat


def _cso_sibling_dirs(mdir: Path) -> List[Path]:
    """The other languages' vendored folders beside ``mdir``: none unless
    ``mdir`` is itself a language folder, so a flat layout has none."""
    mdir = Path(mdir).resolve()
    if mdir.name not in _CSO_LANG_DIRS:
        return []
    return [mdir.parent / x for x in _CSO_LANG_DIRS
            if x != mdir.name and (mdir.parent / x / ".toolkit_manifest.yml").exists()]


def _cso_warn_pins(mdir: Path, pinned: str) -> bool:
    """Warn when the languages' vendored copies are pinned to different
    releases (:func:`cso_toolkit_check`). Offline. A sibling manifest that
    cannot be read, or whose ``pulled_version`` is not a version (``inrepo``),
    is left out."""
    import yaml

    pins = {Path(mdir).resolve().name: str(pinned)}
    for s in _cso_sibling_dirs(mdir):
        try:
            with open(s / ".toolkit_manifest.yml", encoding="utf-8") as f:
                p = (yaml.safe_load(f) or {}).get("pulled_version")
        except (OSError, ValueError, AttributeError, yaml.YAMLError):
            p = None
        if p:
            pins[s.name] = str(p)
    tags = [(x, _cso_tag(pins[x])) for x in _CSO_LANG_DIRS
            if x in pins and _cso_version_norm(pins[x]) is not None]   # "inrepo"
    if len({t for _, t in tags}) < 2:
        return False
    _warn(
        "SYNC_PINS_DIFFER", "cso_toolkit_check",
        "The languages' vendored copies are pinned to different cso-toolkit releases: "
        f"{', '.join(f'{x}/ {t}' for x, t in tags)}.",
        why="the toolkit behaves the same in R, Python and Stata only within one release.",
        fix="in producer mode, update the older copies to the same release (the handbook, "
            '"Vendoring and updates", One folder per language).',
    )
    return True


def _cso_load_manifest() -> Optional[dict]:
    """Read the toolkit manifest into a dict.  Returns ``None`` on
    missing file or missing PyYAML."""
    try:
        import yaml
    except ImportError:
        _warn("SYNC_NO_YAML", "cso_toolkit_check",
              "The package PyYAML is not installed, so the vendored copy was not checked.",
              why="the manifest that says which release is vendored is a YAML file.",
              fix="pip install pyyaml, then run it again.")
        return None
    mpath = _cso_manifest_path()
    if not mpath.exists():
        _log.info(
            "cso_toolkit_sync: no manifest at %s — helpers are not "
            "vendored from any upstream.", mpath,
        )
        return None
    with open(mpath, encoding="utf-8") as f:
        return yaml.safe_load(f)


# ---------------------------------------------------------------------------
# git and release-tag helpers (create_project.py uses them too)
# ---------------------------------------------------------------------------

def _cso_toolkit_source(toolkit_source: Optional[Union[str, Path]], fn: str,
                        checkout: bool = True,
                        alt: str = "or pass vendor=False and vendor by hand later") -> Path:
    """A local cso-toolkit clone: ``toolkit_source``, else ``CSO_TOOLKIT_ROOT``,
    else (``checkout=True``) the source checkout this file lives in."""
    src = str(toolkit_source) if toolkit_source else os.environ.get("CSO_TOOLKIT_ROOT", "")
    if not src and checkout:
        # A source checkout (pip install -e python/): this file is <clone>/python/src/.
        root = Path(__file__).resolve().parents[2]
        if (root / "r" / "R" / "dw_io.R").is_file():
            src = str(root)
    # A clone: the helpers are read from its git history (a release tag), so
    # the working tree only has to be a git repository of the toolkit.
    ok = bool(src) and (Path(src) / ".git").exists() \
        and (Path(src) / "r" / "DESCRIPTION").is_file()
    if not ok:
        where = f" ({src} is not a git clone of cso-toolkit)" if src else ""
        raise FileNotFoundError(
            f"[cso_toolkit.{fn}] No cso-toolkit clone to vendor the helpers from{where}.\n"
            "  Why: vendoring copies the helper files of a release tag from a git "
            "clone of the toolkit (git history, r/R/); the installed package does "
            "not carry them.\n"
            "  Fix: clone unicef-drp/cso-toolkit (with its tags) and pass "
            f"toolkit_source=\"<clone>\" (or set CSO_TOOLKIT_ROOT); {alt}."
        )
    if shutil.which("git") is None:
        raise RuntimeError(
            f"[cso_toolkit.{fn}] Vendoring reads the helpers from the clone's git "
            "history, but git is not on the PATH.\n"
            f"  Fix: install git, {alt}."
        )
    return Path(src).resolve()


def _cso_git_out(src: Union[str, Path], *args: str) -> Optional[List[str]]:
    """Run git in a clone; stdout lines, or None when git exits non-zero."""
    res = subprocess.run(["git", "-C", str(src), *args], capture_output=True)
    if res.returncode != 0:
        return None
    return res.stdout.decode("utf-8", "replace").splitlines()


def _cso_norm_tag(x: str) -> str:
    """A version written as a tag: ``0.9.1`` -> ``v0.9.1``; others unchanged."""
    return "v" + x if x[:1].isdigit() else x


def _cso_resolve_tag(src: Path, toolkit_version: Optional[str], fn: str,
                     arg: str = "toolkit_version") -> Dict[str, str]:
    """The release tag to vendor and the commit it points to.

    ``None`` takes the clone's latest release tag (``v`` and dot-separated
    numbers; pre-release tags are passed over). A version without the
    leading ``v`` gets one.
    """
    if toolkit_version is None:
        tags = [t for t in (_cso_git_out(src, "tag", "--list", "v*", "--sort=-v:refname") or [])
                if re.fullmatch(r"v[0-9]+(\.[0-9]+)*", t)]
        if not tags:
            raise LookupError(
                f"[cso_toolkit.{fn}] The clone at {src} has no release tag "
                "(v<major>.<minor>.<patch>).\n"
                "  Why: vendored helpers come from a release tag, never from a working "
                "tree, so the manifest names a real release.\n"
                f"  Fix: fetch the tags (git -C \"{src}\" fetch --tags), or pass "
                f"{arg}=\"vX.Y.Z\"."
            )
        tag = tags[0]
    else:
        if not isinstance(toolkit_version, str) or not toolkit_version:
            raise ValueError(
                f"[cso_toolkit.{fn}] `{arg}` must be one tag name, e.g. "
                "\"v0.9.1\".\n  Fix: pass a release tag of the clone, or None for its latest."
            )
        tag = _cso_norm_tag(toolkit_version)
    sha = _cso_git_out(src, "rev-list", "-n", "1", f"refs/tags/{tag}")
    if not sha or not re.fullmatch(r"[0-9a-f]{40}", sha[0]):
        have = _cso_git_out(src, "tag", "--list", "v*", "--sort=-v:refname") or []
        raise LookupError(
            f"[cso_toolkit.{fn}] Tag {tag} does not exist in the clone at {src}.\n"
            "  Why: vendored helpers come from a release tag, never from a working "
            "tree or a branch.\n"
            f"  Fix: pass one of the clone's tags (latest: "
            f"{', '.join(have[:5]) if have else 'none'}), or fetch the tags first "
            f"(git -C \"{src}\" fetch --tags)."
        )
    return {"tag": tag, "sha": sha[0]}


def _cso_git_blob(src: Union[str, Path], sha: str, path: str) -> Optional[bytes]:
    """Bytes of a file at a commit (git cat-file blob), or None if absent."""
    res = subprocess.run(["git", "-C", str(src), "cat-file", "blob", f"{sha}:{path}"],
                         capture_output=True)
    return res.stdout if res.returncode == 0 else None


def _cso_user() -> str:
    """The user name recorded as ``pulled_by``: the toolkit's one order."""
    return _current_user() or "unknown"


def _cso_latest_version_tag(tags) -> Optional[str]:
    """The highest release tag (``vX.Y.Z``, no pre-releases), compared numerically."""
    rel = {t for t in tags if re.fullmatch(r"v[0-9]+(\.[0-9]+)*", t)}
    if not rel:
        return None
    return max(rel, key=lambda t: tuple(int(p) for p in t[1:].split(".")))


def _cso_git_net(args: List[str], timeout: int = 300) -> subprocess.CompletedProcess:
    """Run a git command that reaches the network: no credential prompt, a
    timeout; returncode 124 on timeout."""
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0")
    try:
        return subprocess.run(["git", *args], capture_output=True, timeout=timeout, env=env)
    except (subprocess.TimeoutExpired, OSError) as e:
        return subprocess.CompletedProcess(args, 124, b"", str(e).encode())


def _cso_remote_url(source_repo: str) -> str:
    """HTTPS URL of a GitHub ``owner/repo``."""
    return f"https://github.com/{source_repo}.git"


def _cso_ls_remote_latest(source_repo: str) -> Optional[str]:
    """Latest release tag via ``git ls-remote`` (no API), or None."""
    if shutil.which("git") is None:
        return None
    res = _cso_git_net(["ls-remote", "--tags", "--refs", _cso_remote_url(source_repo)], 60)
    if res.returncode != 0:
        return None
    tags = [ln.split("\trefs/tags/", 1)[1]
            for ln in res.stdout.decode("utf-8", "replace").splitlines()
            if "\trefs/tags/" in ln]
    return _cso_latest_version_tag(tags)


def _cso_upstream_latest_tag(source_repo: str) -> Optional[str]:
    """Look up the latest tag at the upstream repo.

    Tries ``gh api repos/<source>/releases/latest --jq .tag_name`` first;
    then ``requests.get('https://api.github.com/...')``; then
    ``git ls-remote --tags`` over HTTPS (the highest ``vX.Y.Z``), which works
    where proxies block api.github.com.  Returns ``None`` when all fail.
    """
    if shutil.which("gh"):
        try:
            out = subprocess.check_output(
                ["gh", "api", f"repos/{source_repo}/releases/latest",
                 "--jq", ".tag_name"],
                stderr=subprocess.DEVNULL, timeout=30,
            ).decode("utf-8").strip()
            if out:
                return out
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError):
            pass

    try:
        import requests
    except ImportError:
        requests = None
    if requests is not None:
        try:
            resp = requests.get(
                f"https://api.github.com/repos/{source_repo}/releases/latest",
                timeout=30,
            )
            if resp.status_code == 200 and resp.json().get("tag_name"):
                return resp.json().get("tag_name")
        except requests.RequestException:
            pass
    return _cso_ls_remote_latest(source_repo)


def _cso_version_norm(x: Optional[str]) -> Optional[tuple]:
    """Normalise a toolkit tag to a tuple of ints for comparison.

    Strips a leading ``v`` and any pre-release / build suffix (``-rc1``,
    ``+meta``).  Returns ``None`` for anything that is not a dotted version
    number (e.g. ``"inrepo"``).  Mirror of R ``.cso_version_norm()``.
    """
    if x is None:
        return None
    s = str(x).strip()
    if s.startswith("v"):
        s = s[1:]
    s = re.split(r"[-+]", s, maxsplit=1)[0]
    if not re.fullmatch(r"[0-9]+(\.[0-9]+)*", s):
        return None
    return tuple(int(p) for p in s.split("."))


def _cso_version_cmp(a: tuple, b: tuple) -> int:
    """-1, 0, 1 for version tuples (shorter one padded with zeros)."""
    width = max(len(a), len(b))
    a = a + (0,) * (width - len(a))
    b = b + (0,) * (width - len(b))
    return (a > b) - (a < b)


def _cso_version_behind(pinned: Optional[str], target: Optional[str]) -> Optional[bool]:
    """``True`` when ``pinned`` is older than ``target`` (numeric compare),
    ``False`` when the same or newer, ``None`` when either is not a version.
    """
    p, t = _cso_version_norm(pinned), _cso_version_norm(target)
    if p is None or t is None:
        return None
    return _cso_version_cmp(p, t) < 0


def _cso_tag(x: str) -> str:
    """Format a tag with a single leading ``v``."""
    s = str(x)
    return "v" + (s[1:] if s.startswith("v") else s)


def _cso_box(lines: list) -> str:
    """Draw an ASCII box (renders the same in every console)."""
    lines = [ln for ln in lines if ln is not None]
    w = max(len(ln) for ln in lines) + 2
    bar = "+" + "-" * w + "+"
    return "\n".join([bar] + [f"| {ln.ljust(w - 2)} |" for ln in lines] + [bar])


def _cso_say_box(lines: list) -> None:
    """Show a box, on stderr as R's message() does."""
    print("\n" + _cso_box(lines), file=sys.stderr)


_CSO_ALT_GITHUB = ("or leave toolkit_source unset (and CSO_TOOLKIT_ROOT empty) "
                   "to read the tag from GitHub")
_CSO_STATUSES = ["changed", "local_edit", "missing_local", "missing_upstream", "unchanged"]


def _cso_local_source(toolkit_source) -> Optional[str]:
    """``toolkit_source``, else ``CSO_TOOLKIT_ROOT``, else None (= GitHub)."""
    if toolkit_source:
        return str(toolkit_source)
    return os.environ.get("CSO_TOOLKIT_ROOT") or None


_CSO_PKG = "cso_toolkit/"


def _cso_upstream_path(f: str, fn: str, files: Optional[List[str]] = None) -> str:
    """Where a vendored file lives in the toolkit repository.

    ``cso_toolkit/<path>`` (the Python package copy) maps to
    ``python/src/<path>``, whatever the file type. A flat ``*.R`` maps to
    ``r/R/``, a flat ``*.py`` to ``python/src/``. A flat ``README.md`` maps
    to the folder of the other flat vendored files (``files``):
    ``r/R/README.md`` when they are all R, ``python/src/README.md`` when they
    are all Python. A README is synced only when the manifest lists it: a
    scaffolded repository's ``00_functions/README.md`` comes from the
    project template.
    """
    if f.startswith(_CSO_PKG) and len(f) > len(_CSO_PKG) and not f.endswith("/"):
        return "python/src/" + f[len(_CSO_PKG):]
    if re.search(r"\.[Rr]$", f):
        return f"r/R/{f}"
    if f.endswith(".py"):
        return f"python/src/{f}"
    if f == "README.md":
        others = [x for x in (files if files is not None else [f]) if "/" not in x]
        has_r = any(re.search(r"\.[Rr]$", x) for x in others)
        has_py = any(x.endswith(".py") for x in others)
        if has_r and not has_py:
            return "r/R/README.md"
        if has_py and not has_r:
            return "python/src/README.md"
        raise ValueError(
            f"[cso_toolkit.{fn}] Cannot tell which README.md the vendored copy follows.\n"
            "  Why: README.md maps to the folder of the other vendored files, r/R/ when "
            "they are all *.R and python/src/ when they are all *.py; `vendored:` lists "
            f"{'both' if has_r else 'neither'}.\n"
            "  Fix: remove README.md from `vendored:` in .toolkit_manifest.yml and update "
            "it by hand."
        )
    raise ValueError(
        f"[cso_toolkit.{fn}] Cannot tell where the vendored file {f} lives in cso-toolkit.\n"
        "  Why: vendored files are mapped by extension: *.R to r/R/, *.py to python/src/ "
        "(and README.md to the folder of the others); cso_toolkit/<path> maps to "
        "python/src/<path>.\n"
        f"  Fix: remove {f} from `vendored:` in .toolkit_manifest.yml (vendor it by "
        "hand), or fix the file name."
    )


def _cso_pkg_local_files(pkg: Path) -> List[str]:
    """The files of a vendored package copy, as ``cso_toolkit/<path>``.
    Bytecode (``__pycache__/``, ``*.pyc``, ``*.pyo``) and the pull's own
    temporary files are not part of the copy."""
    if not pkg.is_dir():
        return []
    out = []
    for p in pkg.rglob("*"):
        rel = p.relative_to(pkg)
        if not p.is_file() or "__pycache__" in rel.parts or p.suffix in (".pyc", ".pyo") \
                or p.name.endswith(".cso_tmp"):
            continue
        out.append(_CSO_PKG + rel.as_posix())
    return out


def _cso_vendored_files(m: dict, mdir: Path, tree: "_Tree", fn: str) -> List[str]:
    """The manifest's ``vendored:`` list, with the folder entry
    ``cso_toolkit/`` expanded to every file under ``python/src/`` at the tag
    and every file already in the local copy (so files new upstream are
    added, and files removed upstream are kept and reported). Listed files
    keep their order; the folder's files follow at its place, sorted by
    code point (as R's ``sort(method = "radix")``)."""
    out: List[str] = []
    for e in [str(x) for x in (m.get("vendored") or [])]:
        if e.endswith("/"):
            if e != _CSO_PKG:
                raise ValueError(
                    f"[cso_toolkit.{fn}] `vendored:` lists the folder {e}, which the sync "
                    "helpers cannot map.\n"
                    "  Why: the one folder entry is cso_toolkit/, the Python package copy "
                    "(python/src/ at the tag); every other entry names one file.\n"
                    f"  Fix: list the files of {e} one by one, or rename the package copy's "
                    "folder to cso_toolkit/."
                )
            up = _cso_git_out(tree.dir, "-c", "core.quotepath=off", "ls-tree", "-r",
                              "--name-only", tree.sha, "--", "python/src") or []
            files = {_CSO_PKG + p[len("python/src/"):] for p in up if p.startswith("python/src/")}
            files |= set(_cso_pkg_local_files(mdir / _CSO_PKG.rstrip("/")))
            out.extend(sorted(f for f in files if f not in out))
        elif e not in out:
            out.append(e)
    return out


def _cso_dbg(fn: str, debug: bool, msg: str) -> None:
    if debug:
        print(f"[cso_toolkit.{fn}:debug] {msg}")


def _cso_target_tag(m: dict, target_version: Optional[str], local: Optional[str], fn: str) -> str:
    """The release tag a call works on: the argument, or the latest."""
    if target_version is not None:
        if not isinstance(target_version, str) or not re.fullmatch(r"[A-Za-z0-9._-]+", target_version):
            raise ValueError(
                f"[cso_toolkit.{fn}] `target_version` must be one tag name, e.g. \"v0.9.1\".\n"
                "  Fix: pass a release tag of cso-toolkit, or None for the latest."
            )
        return _cso_norm_tag(target_version)
    if local is not None:
        src = _cso_toolkit_source(local, fn, checkout=False, alt=_CSO_ALT_GITHUB)
        return _cso_resolve_tag(src, None, fn, arg="target_version")["tag"]
    tag = _cso_upstream_latest_tag(m["source"])
    if tag is None:
        raise _stop("SOURCE_NO_ANSWER", ConnectionError,
            f"[cso_toolkit.{fn}] Could not find the latest release of {m['source']}.\n"
            "  Why: neither the gh CLI, the GitHub API nor `git ls-remote` over HTTPS "
            "reached GitHub.\n"
            "  Fix: check the network, or pass target_version=\"vX.Y.Z\", or "
            "toolkit_source=\"<a local cso-toolkit clone>\"."
        )
    return _cso_norm_tag(tag)


class _Tree:
    """The upstream files at a release tag: a git dir to read blobs from."""

    def __init__(self, dir: str, tag: str, sha: str, local: bool):
        self.dir, self.tag, self.sha, self.local = dir, tag, sha, local
        self.base_sha: Optional[str] = None

    def cleanup(self) -> None:
        if not self.local:
            shutil.rmtree(self.dir, ignore_errors=True)
            if os.path.exists(self.dir):  # read-only pack files on Windows
                def _rw(func, path, _exc):
                    os.chmod(path, 0o700)
                    func(path)
                shutil.rmtree(self.dir, onerror=_rw)


def _cso_upstream_tree(source_repo: str, tag: str, toolkit_source, fn: str,
                       base: Optional[str] = None, base_commit: Optional[str] = None,
                       debug: bool = False) -> _Tree:
    """A local clone's history as is (no fetch), or a shallow clone of the tag
    from GitHub into a temporary folder (call ``cleanup()``).  ``base``
    (``pulled_version``) is resolved too when possible; ``base_commit``
    (``pulled_commit``) is the fallback."""
    local = _cso_local_source(toolkit_source)
    if local is not None:
        src = _cso_toolkit_source(local, fn, checkout=False, alt=_CSO_ALT_GITHUB)
        rel = _cso_resolve_tag(src, tag, fn, arg="target_version")
        tree = _Tree(str(src), rel["tag"], rel["sha"], True)
        _cso_dbg(fn, debug, f"reading {rel['tag']} ({rel['sha']}) from the local clone {src}")
    else:
        if shutil.which("git") is None:
            raise RuntimeError(
                f"[cso_toolkit.{fn}] Reading a cso-toolkit release needs git, which is not "
                "on the PATH.\n  Fix: install git."
            )
        if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", source_repo or ""):
            raise ValueError(
                f"[cso_toolkit.{fn}] The manifest's `source:` ({source_repo or '<unset>'}) is "
                "not a GitHub owner/repo.\n"
                "  Fix: set `source: \"unicef-drp/cso-toolkit\"` in .toolkit_manifest.yml."
            )
        d = tempfile.mkdtemp(prefix="cso_upstream_")
        url = _cso_remote_url(source_repo)
        _cso_dbg(fn, debug, f"git clone --depth 1 --branch {tag} --no-checkout {url}")
        res = _cso_git_net(["clone", "--quiet", "--depth", "1", "--branch", tag,
                            "--no-checkout", url, d], 300)
        if res.returncode != 0:
            _Tree(d, tag, "", False).cleanup()
            err = " | ".join((res.stderr or b"").decode("utf-8", "replace").strip().splitlines()[-3:])
            # git's words for a tag the source does not have; otherwise it was not reached
            raise _stop("SOURCE_REFUSED" if "not found in upstream" in err else "SOURCE_NO_ANSWER", ConnectionError,
                f"[cso_toolkit.{fn}] Could not read tag {tag} from {url}.\n"
                f"   git: {err}\n"
                "  Why: the tag does not exist there, or GitHub is not reachable over "
                "HTTPS from this machine.\n"
                "  Fix: check the tag name (cso_toolkit_check(quiet=False) shows the "
                "latest) and the network; or pass toolkit_source=\"<a local cso-toolkit "
                "clone>\" after `git -C <clone> fetch --tags`."
            )
        sha = (_cso_git_out(d, "rev-parse", "HEAD") or [""])[0]
        tree = _Tree(d, tag, sha, False)
        _cso_dbg(fn, debug, f"cloned {tag} ({sha}) into {d}")

    if base is not None and _cso_version_norm(base) is not None:
        btag = _cso_norm_tag(str(base))
        if btag == tree.tag:
            tree.base_sha = tree.sha
        else:
            if not tree.local:
                _cso_git_net(["-C", tree.dir, "fetch", "--quiet", "--depth", "1",
                              "origin", "tag", btag], 120)
            bsha = _cso_git_out(tree.dir, "rev-list", "-n", "1", f"refs/tags/{btag}")
            if bsha and re.fullmatch(r"[0-9a-f]{40}", bsha[0]):
                tree.base_sha = bsha[0]
    if tree.base_sha is None and isinstance(base_commit, str) \
            and re.fullmatch(r"[0-9a-f]{40}", base_commit):
        if _cso_git_out(tree.dir, "cat-file", "-t", base_commit) == ["commit"]:
            tree.base_sha = base_commit
    _cso_dbg(fn, debug, f"base (pulled_version {base}): "
             f"{tree.base_sha or 'not available; local edits cannot be told from upstream changes'}")
    return tree


def _cso_same(a: Optional[bytes], b: Optional[bytes]) -> bool:
    """Bytes equal, ignoring CRLF vs LF."""
    if a == b:
        return True
    if a is None or b is None:
        return False
    return a.replace(b"\r\n", b"\n") == b.replace(b"\r\n", b"\n")


def _cso_sha256(x: Optional[bytes]) -> Optional[str]:
    return None if x is None else hashlib.sha256(x).hexdigest()


def _cso_diff_core(m: dict, mdir: Path, tree: _Tree, fn: str):
    """Compare every vendored file with the tag: (rows, target bytes)."""
    files = _cso_vendored_files(m, mdir, tree, fn)
    up = [_cso_upstream_path(f, fn, files) for f in files]
    edits = [str(e) for e in (m.get("local_edits") or [])]
    edits = set(edits) | {os.path.basename(e) for e in edits}
    rows, target = [], {}
    for f, path in zip(files, up):
        lp = mdir / f
        loc = lp.read_bytes() if lp.is_file() else None
        tgt = _cso_git_blob(tree.dir, tree.sha, path)
        target[f] = tgt
        if tgt is None:
            status = "missing_upstream"
        elif loc is None:
            status = "missing_local"
        elif _cso_same(loc, tgt):
            status = "unchanged"
        elif f in edits:
            status = "local_edit"
        elif tree.base_sha is not None and not _cso_same(
                loc, _cso_git_blob(tree.dir, tree.base_sha, path)):
            # The vendored copy is not what pulled_version shipped: edited here.
            status = "local_edit"
        else:
            status = "changed"
        rows.append({"file": f, "status": status, "sha256_local": _cso_sha256(loc),
                     "sha256_target": _cso_sha256(tgt)})
    return rows, target


def _cso_frame(rows: List[dict], m: dict, tree: _Tree, action: bool = False):
    import pandas as pd
    cols = ["file", "status", "sha256_local", "sha256_target"] + (["action"] if action else [])
    df = pd.DataFrame(rows, columns=cols)
    df.attrs.update({"source": m.get("source"), "pulled_version": m.get("pulled_version"),
                     "target_version": tree.tag, "target_commit": tree.sha})
    return df


def _cso_diff_report(rows: List[dict], m: dict, tree: _Tree, mdir: Path, fn: str,
                     verbose: bool) -> None:
    if not verbose:
        return
    n = {s: sum(r["status"] == s for r in rows) for s in _CSO_STATUSES}
    head = (f"[cso_toolkit.{fn}] {m['source']} {tree.tag} ({tree.sha[:7]}) vs vendored "
            f"{_cso_tag(m.get('pulled_version') or '?')} in {mdir}: {n['changed']} changed, "
            f"{n['local_edit']} local edit(s), {n['missing_local']} missing locally, "
            f"{n['missing_upstream']} missing upstream, {n['unchanged']} unchanged")
    body = [f"   {r['status']:<17} {r['file']}" for r in rows if r["status"] != "unchanged"]
    print("\n".join([head] + body))


def _cso_show_diff(local: Optional[bytes], target: Optional[bytes], f: str, tag: str) -> None:
    a = (local or b"").decode("utf-8", "replace").splitlines(keepends=True)
    b = (target or b"").decode("utf-8", "replace").splitlines(keepends=True)
    print("".join(difflib.unified_diff(a, b, f"vendored/{f}", f"{tag}/{f}")))


def _cso_ask(prompt: str) -> str:
    """Prompt (separate so tests can replace it)."""
    return input(prompt)


def _cso_interactive() -> bool:
    """Interactive session? (separate so tests can replace it)."""
    return bool(sys.stdin) and sys.stdin.isatty()


def _cso_confirm_file(f: str, status: str, local, target, frm: str, to: str) -> bool:
    what = "is missing here" if status == "missing_local" else "changed upstream"
    for _ in range(10):
        a = _cso_ask(f"{f} {what} ({frm} -> {to}). [o]verwrite, [s]kip, show [d]iff? ").strip().lower()
        if a in ("o", "overwrite", "y", "yes"):
            return True
        if a in ("s", "skip", "n", "no"):
            return False
        if a in ("d", "diff"):
            _cso_show_diff(local, target, f, to)
    return False


def _cso_write_atomic(data: bytes, dest: Path) -> None:
    """A temporary file in the same folder, then a rename. Creates the
    folder when missing (a package file new upstream, in a new subfolder)."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.parent / f".{dest.name}.cso_tmp"
    tmp.write_bytes(data)
    os.replace(tmp, dest)


def _cso_manifest_update(path: Path, tag: str, sha: str, date: str, user: str,
                         hashes: Dict[str, str], fn: str = "cso_toolkit_pull") -> None:
    """Re-pin the manifest by editing its lines in place (mirror of R
    ``.cso_manifest_update()``; the same bytes). An existing ``files:``
    block is made to list exactly the files in ``hashes`` (every vendored
    file on disk); it raises, writing nothing, when the block would not."""
    s = path.read_bytes().decode("utf-8")
    eol = "\r\n" if "\r\n" in s else "\n"
    ends = s.endswith("\n")
    lines = re.split(r"\r?\n", s)
    if ends:
        lines = lines[:-1]

    def set_key(lines, key, value, after):
        new = f'{key}: "{value}"'
        for i, ln in enumerate(lines):
            if ln.startswith(f"{key}:"):
                rest = re.sub(rf"^{key}:[ \t]*", "", ln)
                cm = re.search(r"[ \t]+#.*$", rest)
                lines[i] = new + (cm.group(0) if cm else "")
                return lines, i
        at = after if after is not None else len(lines) - 1
        lines.insert(at + 1, new)
        return lines, at + 1

    src = next((i for i, ln in enumerate(lines) if ln.startswith("source:")), -1)
    lines, at = set_key(lines, "pulled_version", tag, src)
    lines, at = set_key(lines, "pulled_commit", sha, at)
    if any(ln.startswith("pulled_date:") for ln in lines):
        date_key = "pulled_date"
    elif any(ln.startswith("pulled_at:") for ln in lines):
        date_key = "pulled_at"
    else:
        date_key = "pulled_date"
    lines, at = set_key(lines, date_key, date, at)
    lines, at = set_key(lines, "pulled_by", user, at)

    # An existing ``files:`` block of per-file hashes: made to list exactly
    # the vendored files on disk (``hashes``), one line each. A manifest
    # without the block stays without one.
    fb = next((i for i, ln in enumerate(lines) if re.fullmatch(r"files:[ \t]*(#.*)?", ln)), None)
    if fb is not None:
        lines = _cso_files_block_set(lines, fb, hashes)
        got = _cso_files_block_read(lines, fb)
        if got != dict(hashes):
            miss = sorted(k for k in hashes if k not in got)
            extra = sorted(k for k in got if k not in hashes)
            wrong = sorted(k for k in hashes if k in got and got[k] != hashes[k])
            raise RuntimeError(
                f"[cso_toolkit.{fn}] The manifest's files: block would not match the "
                "vendored files after the update.\n"
                f"   no line: {', '.join(miss)}\n"
                f"   not vendored: {', '.join(extra)}\n"
                f"   wrong hash: {', '.join(wrong)}\n"
                "  Why: a line of the block could not be read as `file: \"sha256\"`, so "
                "the block cannot be made to list exactly the vendored files.\n"
                "  Fix: the vendored files are written but the manifest is not re-pinned: "
                "restore the folder with git checkout, write the files: block as one "
                "`file: \"sha256\"` line per vendored file, and run the update again."
            )
    out = eol.join(lines) + (eol if ends else "")
    _cso_write_atomic(out.encode("utf-8"), path)


# One line of a ``files:`` block: indent, key (quotes allowed), padding, colon.
_CSO_FILES_LINE = re.compile(r"^([ \t]+)([\"']?)([^\"':#][^\"':]*?)\2([ \t]*):([ \t]*)(.*)$")


def _cso_block_end(lines: List[str], fb: int) -> int:
    i = fb + 1
    while i < len(lines) and (re.match(r"[ \t]", lines[i]) or not lines[i].strip()):
        i += 1
    return i


def _cso_files_block_set(lines: List[str], fb: int, hashes: Dict[str, str]) -> List[str]:
    """Make a manifest's ``files:`` block list exactly the files in
    ``hashes`` (mirror of R ``.cso_files_block_set()``; the same bytes).

    A line for a file in ``hashes`` gets that sha256 (the first line for a
    file, when there are two; the rest go), a line for any other file is
    removed, and comments and blank lines stay. A file with no line gets
    one, after the block's last line, in the order of ``hashes`` and in the
    layout of the block's first line (indent, key padding, space after the
    colon; two spaces and ``file: "sha256"`` when the block is empty).
    """
    end = _cso_block_end(lines, fb)
    block = lines[fb + 1:end]
    first = None
    seen: List[str] = []
    kept: List[str] = []
    for ln in block:
        mt = None if (not ln.strip() or re.match(r"[ \t]*#", ln)) else _CSO_FILES_LINE.match(ln)
        if mt is None:
            kept.append(ln)
            continue
        if first is None:
            first = mt
        key = mt.group(3)
        if key not in hashes or key in seen:
            continue
        seen.append(key)
        h = hashes[key]
        if re.search(r"[0-9a-f]{64}", ln):
            kept.append(re.sub(r'"?[0-9a-f]{64}"?', f'"{h}"', ln, count=1))
        else:
            q = mt.group(2)
            kept.append(f'{mt.group(1)}{q}{key}{q}{mt.group(4)}:{mt.group(5) or " "}"{h}"')
    add = [k for k in hashes if k not in seen]
    if add:
        indent, width, sep = "  ", 0, " "
        if first is not None:
            indent = first.group(1)
            if first.group(4):
                width = len(first.group(2)) * 2 + len(first.group(3)) + len(first.group(4))
            if first.group(5):
                sep = first.group(5)
        new = [f'{indent}{k}{" " * max(width - len(k), 1) if width > 0 else ""}:{sep}"{hashes[k]}"'
               for k in add]
        last = [j for j, ln in enumerate(kept) if ln.strip()]
        at = last[-1] + 1 if last else 0
        kept[at:at] = new
    return lines[:fb + 1] + kept + lines[end:]


def _cso_files_block_read(lines: List[str], fb: int) -> Dict[str, Optional[str]]:
    """The entries of a manifest's ``files:`` block: file -> sha256."""
    out: Dict[str, Optional[str]] = {}
    for ln in lines[fb + 1:_cso_block_end(lines, fb)]:
        if re.match(r"[ \t]*#", ln):
            continue
        mt = _CSO_FILES_LINE.match(ln)
        if mt is None:
            continue
        h = re.search(r"[0-9a-f]{64}", mt.group(6))
        out[mt.group(3)] = h.group(0) if h else None
    return out


def _cso_news_between(text: str, frm: Optional[str], to: str) -> Dict[str, List[str]]:
    """The NEWS.md sections after ``frm`` up to and including ``to``; lines
    under a Breaking/Changed ``###`` heading, or saying BREAKING, get ``!! ``.
    Mirror of R ``.cso_news_between()``."""
    lines = re.split(r"\r?\n", text)
    if text.endswith("\n"):
        lines = lines[:-1]
    h = [i for i, ln in enumerate(lines) if re.match(r"^##[ \t]+v?[0-9]", ln)]
    t, f = _cso_version_norm(to), _cso_version_norm(frm)
    out: List[str] = []
    flagged: List[str] = []
    for k, start in enumerate(h):
        raw = re.sub(r"^##[ \t]+(v?[0-9][^ \t(]*).*$", r"\1", lines[start])
        ver = _cso_version_norm(raw)
        if ver is None or t is None:
            continue
        vs = ".".join(str(p) for p in ver)
        keep = _cso_version_cmp(ver, t) <= 0 and (
            _cso_version_cmp(ver, t) == 0 if f is None else _cso_version_cmp(ver, f) > 0)
        if not keep:
            continue
        end = h[k + 1] if k + 1 < len(h) else len(lines)
        sec = lines[start:end]
        while sec and not sec[-1].strip():
            sec.pop()
        flag = False
        for j, ln in enumerate(sec):
            if re.match(r"^#{1,3}[ \t]", ln) and not ln.startswith("###"):
                flag = False
            elif ln.startswith("###"):
                flag = bool(re.search(r"breaking|changed", ln, re.IGNORECASE))
                if flag:
                    flagged.append(f"v{vs}: {ln}")
            hit = flag or "BREAKING" in ln
            if not flag and "BREAKING" in ln:
                flagged.append(f"v{vs}: {ln.strip()[:70]}")
            sec[j] = "" if not ln.strip() else ("!! " if hit else "   ") + ln
        out += sec + [""]
    return {"lines": out, "flagged": flagged}


def _cso_dirty(d: Path) -> Optional[List[str]]:
    """None when ``d`` is not in a git work tree; else the porcelain lines."""
    if shutil.which("git") is None:
        return None
    if _cso_git_out(d, "rev-parse", "--is-inside-work-tree") != ["true"]:
        return None
    return _cso_git_out(d, "status", "--porcelain", "--", ".") or []


def _cso_require_manifest(fn: str) -> dict:
    m = _cso_load_manifest()
    if m is None:
        raise FileNotFoundError(
            f"[cso_toolkit.{fn}] No manifest; cannot refresh.\n"
            "  Why: the manifest names the upstream and the vendored files.\n"
            f"  Looked under: {_cso_manifest_path()}\n"
            "  Fix: create a .toolkit_manifest.yml next to the vendored "
            "helpers. See templates/.toolkit_manifest.yml in the toolkit "
            "repo for the schema."
        )
    if not m.get("source"):
        raise ValueError(
            f"[cso_toolkit.{fn}] Manifest has no `source:` key.\n"
            "  Why: the source names the repository to read the release from.\n"
            f"  Manifest path: {_cso_manifest_path()}\n"
            "  Fix: add `source: \"owner/repo\"` to the manifest."
        )
    return m


def cso_toolkit_check(quiet: bool = True,
                      target_version: Optional[str] = None) -> Optional[dict]:
    """Check whether the vendored toolkit is behind a target or upstream.

    Compares the manifest's ``pulled_version`` with two references:

    * **A target version** — the ``target_version`` argument, or else the
      manifest's optional ``target_version:`` key.  The comparison is
      offline, so it runs in **both** producer and reviewer mode.  When the
      vendored copy is behind the target the check is loud: it emits a
      ``[cso_toolkit.cso_toolkit_check]`` warning carrying the exact
      ``cso_toolkit_sync(target_version=...)`` command and, with
      ``quiet=False``, prints a boxed alert to stderr.  Reviewer mode
      only warns: it never polls GitHub or changes any file.
    * **The latest upstream tag** — producer mode only (gh CLI, the GitHub
      API, then ``git ls-remote --tags`` over HTTPS).  A newer tag is
      informational: with ``quiet=False`` it shows a note, but does
      not warn.

    Versions compare numerically (``0.10.0`` is newer than ``0.9.1``); a
    ``pulled_version`` of ``"inrepo"`` is never reported as behind.

    A repository can keep one folder per language (``00_functions/R/``,
    ``python/``, ``stata/``), each with its own manifest.  The check then also
    compares their pins, offline and in both modes, and warns when they are
    different releases: the languages behave the same only within one release.

    Returns ``None`` when the manifest is missing, and in reviewer mode when
    no target version is set.  Mirror of R ``cso_toolkit_check()``.

    With ``quiet=False``, a producer whose vendored copy is behind its
    target version, or behind the latest release, also gets the
    repository's calls to the names that release removes, as
    :func:`cso_toolkit_update` lists them. The list of removed names is read
    from the release (a shallow clone without file contents), so reviewer
    mode skips the scan, and so does ``quiet=True``.

    Parameters
    ----------
    quiet
        If ``True`` (default), log nothing.  Being behind a target version
        still emits a warning, so a required re-vendor is never silent.
    target_version
        Tag the vendored copy must be at or above (e.g. ``"v0.9.1"``).
        Overrides the manifest's ``target_version:`` key.

    Returns
    -------
    dict or None
        Keys: ``source``, ``pinned_version``, ``upstream_version``,
        ``updates_available``, ``target_version``, ``target_source``,
        ``behind_target``, ``updated_files``, ``removed_calls`` (``None``
        when the calls were not looked for; otherwise as in
        :func:`cso_toolkit_update`).

    Examples
    --------
    Outside a project with a vendor manifest there is nothing to check:

    >>> import os, tempfile
    >>> here = os.getcwd()
    >>> os.chdir(tempfile.mkdtemp())
    >>> cso_toolkit_check() is None
    True
    >>> os.chdir(here)

    In a vendored repository it compares the manifest's version with the
    newest upstream tag (network):

    >>> cso_toolkit_check(quiet=False, target_version="v0.15.0")   # doctest: +SKIP
    """
    reviewer = not _state._get("dw_apis_allowed")
    m = _cso_load_manifest()
    if m is None:
        return None

    pinned = m.get("pulled_version") or "0.0.0"
    _cso_warn_pins(_cso_manifest_path().parent, pinned)
    target = target_version if target_version is not None else m.get("target_version")
    target_source = ("argument" if target_version is not None
                     else "manifest" if m.get("target_version") is not None else None)
    behind_target = _cso_version_behind(pinned, target) if target is not None else None

    res = {
        "source": m.get("source"),
        "pinned_version": pinned,
        "upstream_version": None,
        "updates_available": None,
        "target_version": target,
        "target_source": target_source,
        "behind_target": behind_target,
        "updated_files": None,
        "removed_calls": None,
    }

    # --- Upstream poll (producer mode only) ---------------------------------
    source = m.get("source")
    if reviewer:
        if not quiet:
            _log.info("cso_toolkit_check: upstream poll skipped (reviewer mode forbids API calls)")
    elif not source:
        if not quiet:
            _log.info("cso_toolkit_check: manifest has no upstream source")
    else:
        upstream = _cso_upstream_latest_tag(source)
        if upstream is None:
            if not quiet:
                _log.info("cso_toolkit_check: upstream %r not reachable or has no tags.", source)
        else:
            res["upstream_version"] = upstream
            res["updates_available"] = bool(_cso_version_behind(pinned, upstream))

    # --- Target: loud when behind (both modes; offline) ---------------------
    if behind_target:
        tag = _cso_tag(target)
        where = ("target_version argument" if target_source == "argument"
                 else "manifest target_version")
        if not quiet:
            _cso_say_box([
                "cso-toolkit is BEHIND its target version",
                f"  vendored : {_cso_tag(pinned)}",
                f"  target   : {tag}  ({where})",
                (f"  latest   : {_cso_tag(res['upstream_version'])}  (upstream)"
                 if res["upstream_version"] else None),
                "",
                ("Producer mode is needed to update (reviewer mode only warns):"
                 if reviewer else "To update:"),
                f'  cso_toolkit_diff(target_version="{tag}")',
                f'  cso_toolkit_sync(target_version="{tag}")',
            ])
        _warn(
            "SYNC_BEHIND_TARGET", "cso_toolkit_check",
            f"The vendored cso-toolkit ({_cso_tag(pinned)}) is behind its target version {tag} (from the "
            f"{'target_version argument' if target_source == 'argument' else 'manifest target_version key'}).",
            why=("a reviewer's session makes no network call and changes nothing; ask the producer to "
                 "re-vendor." if reviewer else "pipelines run on the older helpers until the re-vendor."),
            fix=f'in producer mode, run cso_toolkit_sync(target_version="{tag}"): it prints the release '
                "notes, then updates the vendored copy and re-pins the manifest. "
                f"(Re-vendoring {tag} by hand also means updating pulled_version in .toolkit_manifest.yml.)",
        )
    elif res["updates_available"] and not quiet:
        tag = _cso_tag(res["upstream_version"])
        _warn(
            "SYNC_NEWER_RELEASE", "cso_toolkit_check",
            f"A newer cso-toolkit release is available: {source} has {tag}, and {_cso_tag(pinned)} is vendored here.",
            why="the vendored copy has no target version, or has reached it, so nothing here asks for "
                "the newer release.",
            fix=f'nothing, to stay. To see the changes and update: cso_toolkit_diff(target_version="{tag}"), '
                f'then cso_toolkit_sync(target_version="{tag}").',
        )
    elif not quiet and res["upstream_version"]:
        _log.info("[cso-toolkit] %s: vendored %s, latest upstream %s (up to date)",
                  source, _cso_tag(pinned), _cso_tag(res["upstream_version"]))

    # --- Calls to the names the release removes (quiet=False only) ----------
    scan_tag = (_cso_tag(target) if behind_target else
                _cso_tag(res["upstream_version"]) if res["updates_available"] else None)
    if not quiet and scan_tag is not None:
        if reviewer:
            _log.info("cso_toolkit_check: the scan for calls to removed names was skipped "
                      "(reviewer mode forbids network calls)")
        else:
            rows = _cso_removed_list_remote(source, scan_tag)
            if rows is False:
                _log.info("cso_toolkit_check: could not read the list of names %s removes "
                          "from %r.", scan_tag, source)
            elif rows is not None:
                sr = _cso_scan_root(_cso_manifest_path().parent, m)
                rc = _cso_removed_calls(sr["root"], rows, pinned, scan_tag, sr["exclude"])
                res["removed_calls"] = rc
                n = len(rc["calls"])
                _cso_say_box([f"{n} call(s) to names {scan_tag} removes" if n else
                              f"No calls to names {scan_tag} removes"]
                             + _cso_removed_lines(rc, "  "))
                if n:
                    _warn("SYNC_NAMES_REMOVED", "cso_toolkit_check",
                          f"{n} call(s) here use names that {scan_tag} removes.",
                          why="these calls stop once that release is vendored.",
                          fix="rename each call to its new name before updating; cso_toolkit_update() lists "
                              "them too, and does not rename them.")

    # Reviewer mode with no target, or producer mode with neither upstream nor
    # target: nothing could be checked (as before).
    if target is None and (reviewer or res["upstream_version"] is None):
        return None
    return res


def cso_toolkit_diff(target_version: Optional[str] = None, *,
                     toolkit_source: Optional[Union[str, Path]] = None,
                     verbose: bool = True, debug: bool = False):
    """Show per-file differences between the vendored copy and a release.

    Compares every file under ``vendored:`` in ``.toolkit_manifest.yml`` with
    the same file at a cso-toolkit release tag (``*.R`` from ``r/R/``,
    ``*.py`` from ``python/src/``; the folder entry ``cso_toolkit/`` stands
    for every file of ``python/src/``, the Python package copy) and prints a
    short summary.  Nothing is written.  Mirror of R ``cso_toolkit_diff()``.

    The tag is read from git history: from the local clone ``toolkit_source``
    (or ``CSO_TOOLKIT_ROOT``) without fetching or changing it; otherwise from
    a shallow clone of the tag from ``https://github.com/<source>.git`` into a
    temporary folder, deleted afterwards.

    Statuses: ``unchanged`` (line endings aside); ``changed`` (the pull
    updates it); ``local_edit`` (listed under ``local_edits:``, or differs
    from what ``pulled_version`` shipped; the pull skips it);
    ``missing_upstream`` (the pull keeps it and warns); ``missing_local``
    (the pull adds it).

    Reading from GitHub needs producer mode (``dw_apis_allowed``); with a
    local ``toolkit_source`` it runs in reviewer mode too (no network).

    Parameters
    ----------
    target_version
        Release tag (``"v0.10.0"``; ``"0.10.0"`` gets a ``v``).  ``None``:
        the latest release of the local clone, or of GitHub.
    toolkit_source
        A local git clone of cso-toolkit; ``None`` uses ``CSO_TOOLKIT_ROOT``,
        and GitHub when that is unset too.
    verbose, debug
        Print the summary / troubleshooting detail.

    Returns
    -------
    pandas.DataFrame or None
        Columns ``file``, ``status``, ``sha256_local``, ``sha256_target``;
        ``df.attrs`` holds ``source``, ``pulled_version``,
        ``target_version`` and ``target_commit``.  ``None`` without a
        manifest.

    Examples
    --------
    Compare the vendored files with a release (network), or with a local
    checkout of the toolkit (offline):

    >>> d = cso_toolkit_diff()                                     # doctest: +SKIP
    >>> d = cso_toolkit_diff(target_version="v0.15.0")             # doctest: +SKIP
    >>> d[d["status"] != "unchanged"]                              # doctest: +SKIP
    >>> cso_toolkit_diff(toolkit_source="C:/GitHub/cso-toolkit")   # doctest: +SKIP
    """
    fn = "cso_toolkit_diff"
    m = _cso_load_manifest()
    if m is None:
        return None
    local = _cso_local_source(toolkit_source)
    if local is None and not _state._get("dw_apis_allowed"):
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.{fn}] Forbidden in reviewer mode without a local clone.\n"
            "  Why: reading a release from GitHub is a network call, which the "
            "reviewer-mode contract forbids.\n"
            "  Fix: pass toolkit_source=\"<a local cso-toolkit clone>\" (read offline), "
            "or switch to producer mode:\n"
            "    from cso_toolkit import _state\n"
            "    _state.configure(dw_mode=\"producer\", dw_apis_allowed=True)"
        )
    m = _cso_require_manifest(fn)
    mdir = _cso_manifest_path().parent
    tag = _cso_target_tag(m, target_version, local, fn)
    if verbose:
        print(f"[cso_toolkit.{fn}] comparing {mdir} with {m['source']} {tag}")
    tree = _cso_upstream_tree(m["source"], tag, local, fn, base=m.get("pulled_version"),
                              base_commit=m.get("pulled_commit"), debug=debug)
    try:
        rows, _ = _cso_diff_core(m, mdir, tree, fn)
        _cso_diff_report(rows, m, tree, mdir, fn, verbose or debug)
        return _cso_frame(rows, m, tree)
    finally:
        tree.cleanup()


def cso_toolkit_pull(target_version: Optional[str] = None, confirm: bool = True,
                     dry_run: bool = False, *,
                     toolkit_source: Optional[Union[str, Path]] = None,
                     allow_downgrade: bool = False,
                     verbose: bool = True, debug: bool = False):
    """Refresh the vendored copies to a cso-toolkit release.

    Mirror of R ``cso_toolkit_pull()``.  In order: refuses in reviewer mode,
    without a manifest or ``source:``; refuses when the vendored folder has
    uncommitted changes (``git status --porcelain``; an update must be one
    reviewable commit; ``dry_run`` skips this); refuses a downgrade unless
    ``allow_downgrade=True`` (the same tag reports "already at" and warns if
    the tag moved from ``pulled_commit``); compares as
    :func:`cso_toolkit_diff`; skips ``local_edit`` files, keeps
    ``missing_upstream`` ones (warning), writes ``changed`` and
    ``missing_local`` ones atomically; with ``confirm=True`` asks per file
    (overwrite / skip / show diff) and, in a non-interactive session, stops
    before writing; re-pins the manifest in place (``pulled_version``,
    ``pulled_commit``, ``pulled_date`` or ``pulled_at``, ``pulled_by``, and
    an existing ``files:`` block, made to list exactly the vendored files on
    disk with the sha256 of their bytes: a line is added for a file the
    update adds and removed for a file no longer under ``vendored:``; it
    stops before re-pinning when the block would not match; ``vendored``,
    ``local_edits``, ``target_version`` untouched).

    Returns
    -------
    pandas.DataFrame
        The diff frame with an ``action`` column: ``updated``, ``added``,
        ``skipped``, ``skipped_local_edit``, ``kept``, ``none``,
        ``would_update``, ``would_add``.

    Examples
    --------
    >>> cso_toolkit_pull("v0.15.0", dry_run=True)     # doctest: +SKIP
    >>> cso_toolkit_pull("v0.15.0")                   # doctest: +SKIP
    >>> cso_toolkit_pull("v0.15.0", confirm=False)    # doctest: +SKIP
    """
    return _cso_pull_impl("cso_toolkit_pull", target_version, confirm, dry_run,
                          toolkit_source, allow_downgrade, verbose, debug, sync=False)


def cso_toolkit_sync(target_version: Optional[str] = None, confirm: bool = True,
                     dry_run: bool = False, *,
                     toolkit_source: Optional[Union[str, Path]] = None,
                     verbose: bool = True, debug: bool = False):
    """Update the vendored cso-toolkit in one call.

    Resolves the target (``target_version``, or the latest release); stops,
    saying so, when ``pulled_version`` is already there; prints the upstream
    ``NEWS.md`` sections (read from the target tag) for every version after
    ``pulled_version`` up to the target, marking with ``!!`` entries under
    Breaking or Changed headings; then compares and pulls as
    :func:`cso_toolkit_pull` does.  Mirror of R ``cso_toolkit_sync()``.

    Returns
    -------
    pandas.DataFrame or None
        ``None`` when up to date; otherwise the pull frame, with
        ``df.attrs["news"]`` (the printed release-note lines).

    Examples
    --------
    >>> cso_toolkit_sync(dry_run=True)   # doctest: +SKIP
    >>> cso_toolkit_sync()               # doctest: +SKIP
    """
    return _cso_pull_impl("cso_toolkit_sync", target_version, confirm, dry_run,
                          toolkit_source, False, verbose, debug, sync=True)


def _cso_pull_impl(fn: str, target_version, confirm, dry_run, toolkit_source,
                   allow_downgrade, verbose, debug, sync: bool, ctx: Optional[dict] = None):
    """Shared body of cso_toolkit_pull(), cso_toolkit_sync() and
    cso_toolkit_update(). ``ctx``, from cso_toolkit_update() only: ``tree``
    (the release, already read; not cleaned up here), ``m`` (the manifest as
    edited in memory), ``skip_dirty`` (the caller checked the repository)
    and ``drop`` (files the update drops, left out of the frame)."""
    verbose = verbose or debug
    if not _state._get("dw_apis_allowed"):
        raise _stop("WRITE_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.{fn}] Forbidden in reviewer mode.\n"
            "  Why: an update changes the vendored helpers and re-pins the manifest, "
            "a producer's decision (and reading a release from GitHub is a network "
            "call, which reviewer mode forbids).\n"
            "  Fix: switch the profile to producer mode:\n"
            "    from cso_toolkit import _state\n"
            "    _state.configure(dw_mode=\"producer\", dw_apis_allowed=True)\n"
            "  To inspect only, use cso_toolkit_diff(toolkit_source=\"<a local clone>\")."
        )
    m = ctx["m"] if ctx else _cso_require_manifest(fn)
    mpath = _cso_manifest_path()
    mdir = mpath.parent
    local = _cso_local_source(toolkit_source)
    if not sync and target_version is None:
        raise ValueError(
            f"[cso_toolkit.{fn}] `target_version` is required.\n"
            "  Why: a pull names the release it moves to.\n"
            "  Fix: pass a tag, e.g. cso_toolkit_pull(\"v0.10.0\"), or run "
            "cso_toolkit_sync() to update to the latest release."
        )
    tag = _cso_target_tag(m, target_version, local, fn)
    pinned = m.get("pulled_version")
    pinned_s = str(pinned) if pinned is not None else None
    same = pinned_s is not None and _cso_norm_tag(pinned_s) == tag
    _cso_dbg(fn, debug, f"manifest {mpath} | pulled_version={pinned} | target={tag} | "
             f"source={local or 'GitHub ' + m['source']} | confirm={confirm} | dry_run={dry_run}")

    if sync and (same or (_cso_version_behind(pinned_s, tag) is False and target_version is None)):
        if verbose:
            print(f"[cso_toolkit.{fn}] up to date: vendored {_cso_tag(pinned_s)}, "
                  f"{'latest release' if target_version is None else 'target'} {tag}")
        return None
    if _cso_version_behind(tag, pinned_s) and not allow_downgrade:
        raise ValueError(
            f"[cso_toolkit.{fn}] {tag} is older than the vendored {_cso_tag(pinned_s)} "
            "(pulled_version).\n"
            "  Why: moving back to an older release is a downgrade, which is refused "
            "unless asked for.\n"
            f"  Fix: pass a tag at or after {_cso_tag(pinned_s)}, or "
            f"cso_toolkit_pull(\"{tag}\", allow_downgrade=True) if you mean to go back."
        )
    if not dry_run and not (ctx and ctx.get("skip_dirty")):
        dirty = _cso_dirty(mdir)
        if dirty:
            raise RuntimeError(
                f"[cso_toolkit.{fn}] {mdir} has uncommitted changes:\n   "
                + "\n   ".join(dirty[:10]) + "\n"
                "  Why: an update must be one reviewable commit, so it starts from a "
                "clean folder.\n"
                "  Fix: commit or stash those changes first, then run it again (or use "
                "dry_run=True to look)."
            )
        if dirty is None:
            _cso_dbg(fn, debug, f"{mdir} is not in a git repository: no uncommitted-change check")

    own = not (ctx and ctx.get("tree") is not None)
    tree = (_cso_upstream_tree(m["source"], tag, local, fn, base=pinned_s,
                               base_commit=m.get("pulled_commit"), debug=debug)
            if own else ctx["tree"])
    try:
        news: List[str] = (_cso_news_show(fn, tree, pinned_s, tag, verbose)["lines"]
                           if sync else [])

        rows, target = _cso_diff_core(m, mdir, tree, fn)
        if ctx and ctx.get("drop"):
            rows = [r for r in rows if r["file"] not in ctx["drop"]]
        _cso_diff_report(rows, m, tree, mdir, fn, verbose)
        for r in rows:
            r["action"] = {"local_edit": "skipped_local_edit",
                           "missing_upstream": "kept"}.get(r["status"], "none")

        if same:
            pc = m.get("pulled_commit")
            if pc and pc != tree.sha:
                _warn(
                    "SYNC_TAG_MOVED", fn,
                    f"Tag {tag} now points to {tree.sha[:7]}, but the manifest records pulled_commit {str(pc)[:7]}.",
                    why="the tag was moved or re-created upstream after this repository vendored it.",
                    fix=f'compare with cso_toolkit_diff(target_version="{tag}") and ask the toolkit maintainers '
                        "which commit is the release.",
                )
            if verbose:
                print(f"[cso_toolkit.{fn}] already at {tag}: nothing written")
            return _cso_frame(rows, m, tree, action=True)

        todo = [r for r in rows if r["status"] in ("changed", "missing_local")]
        if todo and not dry_run and confirm and not _cso_interactive():
            raise RuntimeError(
                f"[cso_toolkit.{fn}] confirm=True needs an interactive session to ask per "
                "file, and this one is not.\n"
                f"  Why: {len(todo)} file(s) would be overwritten without anyone choosing.\n"
                "  Fix: run it again with confirm=False (after cso_toolkit_diff() or "
                "dry_run=True), or run it in an interactive Python session."
            )
        for r in todo:
            f, add = r["file"], r["status"] == "missing_local"
            if dry_run:
                r["action"] = "would_add" if add else "would_update"
                continue
            lp = mdir / f
            if confirm and not _cso_confirm_file(
                    f, r["status"], lp.read_bytes() if lp.is_file() else None,
                    target[f], _cso_tag(pinned_s), tag):
                r["action"] = "skipped"
                continue
            _cso_write_atomic(target[f], lp)
            r["action"] = "added" if add else "updated"

        kept = [r["file"] for r in rows if r["status"] == "missing_upstream"]
        if kept:
            _warn(
                "SYNC_FILES_REMOVED", fn,
                f"Not in cso-toolkit {tag}, kept as vendored: {', '.join(kept)}",
                why="the release no longer has these files (removed or renamed upstream).",
                fix=f"read NEWS.md for {tag}; delete them and their `vendored:` entries if nothing uses them.",
            )
        declined = [r["file"] for r in rows if r["action"] == "skipped"]

        if not dry_run:
            hashes = {r["file"]: _cso_sha256((mdir / r["file"]).read_bytes())
                      for r in rows if (mdir / r["file"]).is_file()}
            _cso_manifest_update(mpath, tag, tree.sha, _dt.date.today().isoformat(),
                                 _cso_user(), hashes, fn=fn)

        if verbose:
            def lst(*acts):
                fs = [r["file"] for r in rows if r["action"] in acts]
                return f"{len(fs)}" + (f" ({', '.join(fs)})" if fs else "")
            frm = _cso_tag(pinned_s)
            if dry_run:
                print(f"[cso_toolkit.{fn}] dry run {frm} -> {tag}: would update "
                      f"{lst('would_update')}, would add {lst('would_add')}; skip "
                      f"{lst('skipped_local_edit')} local edit(s); keep {lst('kept')} "
                      "missing upstream. Nothing written.")
            else:
                print(f"[cso_toolkit.{fn}] {frm} -> {tag} ({tree.sha[:7]}): updated "
                      f"{lst('updated')}, added {lst('added')}; skipped "
                      f"{lst('skipped_local_edit')} local edit(s)"
                      + (f", declined {lst('skipped')}" if declined else "")
                      + f"; kept {lst('kept')} missing upstream; manifest re-pinned.")
                if declined:
                    print(f"[cso_toolkit.{fn}] declined files now differ from {tag}: list "
                          "them under local_edits: in the manifest, or pull again.")
                if not ctx:
                    print(f"[cso_toolkit.{fn}] next: read NEWS, run tools/check.R and the tests, "
                          f"commit {mdir.name}/ in one commit naming old and new tags "
                          f"(\"Update cso-toolkit {frm} -> {tag}\"), or let "
                          "cso_toolkit_update() do all of it.")
        df = _cso_frame(rows, m, tree, action=True)
        if sync:
            df.attrs["news"] = news
        return df
    finally:
        if own:
            tree.cleanup()


# ---------------------------------------------------------------------------
# cso_toolkit_update(): the whole update of a consumer, up to the commit
# ---------------------------------------------------------------------------

def _cso_in_edits(f: str, local_edits: Any) -> bool:
    """Whether a vendored file is listed under ``local_edits:``: by name, by
    its last part, or as a path ending in it (mirror of R ``.cso_in_edits()``)."""
    return any(e == f or e.rsplit("/", 1)[-1] == f or e.endswith("/" + f)
               for e in (str(x) for x in (local_edits or [])))


def _cso_git_run(d: Union[str, Path], *args: str) -> subprocess.CompletedProcess:
    """Run git in a folder; stdout and stderr together, as text."""
    return subprocess.run(["git", "-C", str(d), *args], stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT)


def _cso_out_lines(res: subprocess.CompletedProcess) -> List[str]:
    return (res.stdout or b"").decode("utf-8", "replace").splitlines()


# One item of the manifest's ``vendored:`` list: indent, dash, space, file
# (quotes allowed), an optional comment.
_CSO_VENDORED_ITEM = re.compile(r"^([ \t]*)-([ \t]+)([\"']?)([^\"'# \t][^\"'#]*?)\3[ \t]*(#.*)?$")


def _cso_vendored_edit(lines: List[str], drop: List[str], add: List[str], fn: str) -> List[str]:
    """Drop and add entries of the ``vendored:`` list, line by line (mirror
    of R ``.cso_vendored_edit()``; the same bytes)."""
    ks = [i for i, ln in enumerate(lines) if re.fullmatch(r"vendored:[ \t]*(#.*)?", ln)]
    if len(ks) != 1:
        raise ValueError(
            f"[cso_toolkit.{fn}] The manifest's `vendored:` list cannot be edited line by line.\n"
            "  Why: the update adds and drops files in place, so it needs one `vendored:` line "
            "followed by one `  - file` line per file (a block list, not `vendored: [a.R, b.R]`).\n"
            "  Fix: write `vendored:` as a block list, commit, and run the update again."
        )
    k = ks[0]
    items, parts = [], []
    j = k + 1
    while j < len(lines):
        mt = _CSO_VENDORED_ITEM.match(lines[j])
        if mt:
            items.append(j)
            parts.append(mt)
        elif not re.fullmatch(r"[ \t]*(#.*)?", lines[j]):
            break
        j += 1
    gone = {i for i, mt in zip(items, parts) if mt.group(4) in drop}
    out = list(lines)
    if add:
        ind, sp, q = (parts[0].group(1), parts[0].group(2), parts[0].group(3)) if parts else ("  ", " ", "")
        at = (max(items) if items else k) + 1
        out[at:at] = [f"{ind}-{sp}{q}{a}{q}" for a in add]
    return [ln for i, ln in enumerate(out) if i not in gone]


def _cso_manifest_vendored(path: Path, old: List[str], drop: List[str], add: List[str],
                           fn: str) -> bytes:
    """The manifest's bytes with its ``vendored:`` list edited, checked to
    read back right. Writes nothing: the caller writes the bytes once the
    branch is made."""
    import yaml
    s = path.read_bytes().decode("utf-8")
    eol = "\r\n" if "\r\n" in s else "\n"
    ends = s.endswith("\n")
    lines = re.split(r"\r?\n", s)
    if ends:
        lines = lines[:-1]
    out = eol.join(_cso_vendored_edit(lines, drop, add, fn)) + (eol if ends else "")
    got = [str(x) for x in ((yaml.safe_load(out) or {}).get("vendored") or [])]
    want = [f for f in old if f not in drop] + list(add)
    if got != want:
        raise RuntimeError(
            f"[cso_toolkit.{fn}] The manifest's `vendored:` list would not read back as expected "
            "after the edit.\n"
            f"   expected: {', '.join(want)}\n"
            f"   read: {', '.join(got)}\n"
            "  Why: a line of the list could not be read as `  - file`.\n"
            "  Fix: nothing is written; write `vendored:` as one `  - file` line per file and run "
            "the update again."
        )
    return out.encode("utf-8")


def _cso_news_show(fn: str, tree: "_Tree", pinned: Optional[str], tag: str,
                   verbose: bool) -> Dict[str, List[str]]:
    """Print the release notes between two tags (NEWS.md at the target)."""
    nb = _cso_git_blob(tree.dir, tree.sha, "NEWS.md")
    if nb is None:
        if verbose:
            print(f"[cso_toolkit.{fn}] no NEWS.md at {tag}")
        return {"lines": [], "flagged": []}
    nw = _cso_news_between(nb.decode("utf-8", "replace"), pinned, tag)
    if verbose:
        head = (f"[cso_toolkit.{fn}] release notes {_cso_tag(pinned)} -> {tag} "
                f"(NEWS.md at {tag}; !! = Breaking or Changed: read before updating)")
        tail = (["flagged:"] + [f"   {x}" for x in nw["flagged"]]
                if nw["flagged"] else ["flagged: none"])
        print("\n".join([head, ""] + nw["lines"] + tail))
    return nw


def _cso_new_upstream(tree: "_Tree", files: List[str]) -> Optional[List[str]]:
    """Files the release has and ``pulled_version`` did not, beside the
    vendored ones (mirror of R ``.cso_new_upstream()``); ``None`` when the
    ``pulled_version`` tag cannot be read."""
    if tree.base_sha is None:
        return None
    flat = [f for f in files if "/" not in f]
    dirs = ([("r/R", r"\.[Rr]$")] if any(re.search(r"\.[Rr]$", f) for f in flat) else []) + \
        ([("python/src", r"\.py$")] if any(f.endswith(".py") for f in flat) else [])
    out: List[str] = []
    for dd, ext in dirs:
        def ls(sha):
            return {p.rsplit("/", 1)[-1] for p in (_cso_git_out(
                tree.dir, "-c", "core.quotepath=off", "ls-tree", "--name-only", sha, dd + "/") or [])}
        new = ls(tree.sha) - ls(tree.base_sha)
        out += [f for f in new if re.search(ext, f)]
    return sorted(f for f in set(out) if f not in files)


def _cso_run_tests(root: Path, cmd: List[str]) -> int:
    """Run the consumer's tests from the repository root; the exit status."""
    prog = shutil.which(cmd[0]) or str(root / cmd[0])
    try:
        return subprocess.run([prog, *cmd[1:]], cwd=str(root)).returncode
    except OSError:
        return 127


# ---------------------------------------------------------------------------
# Calls to removed names (#363). Before anything is vendored, an update or a
# check lists the consumer's calls to the names the target release removes:
# file, line, old name and new name. A name the consumer defines itself is
# its own: it is listed apart, and its calls are not flagged. The names come
# from the target release's conformance/removed_names.json. The scan reads R
# and Python code (.R, .py, and the r and python chunks of .Rmd and .qmd);
# Stata never had the removed names. The list is a report: renaming the
# calls stays a human edit.
# Mirror: r/R/cso_toolkit_sync.R (.cso_removed_*).
# ---------------------------------------------------------------------------

_CSO_REMOVED_LIST = "conformance/removed_names.json"

# Strings and comments, matched left to right, so that a # inside a string
# is not a comment and a quote inside a comment is not a string. R keeps
# backticked names as they are; Python's triple-quoted strings come first.
# R's .CSO_TOKENS holds the same patterns.
_CSO_TOKENS = {
    "r": (r"`[^`\n]*`"
          r'|"[^"\\]*(?:\\[\s\S][^"\\]*)*"'
          r"|'[^'\\]*(?:\\[\s\S][^'\\]*)*'"
          r"|#[^\n]*"),
    "python": (r"'''[^'\\]*(?:(?:\\[\s\S]|'(?!''))[^'\\]*)*'''"
               r'|"""[^"\\]*(?:(?:\\[\s\S]|"(?!""))[^"\\]*)*"""'
               r"|'[^'\\\n]*(?:\\[\s\S][^'\\\n]*)*'"
               r'|"[^"\\\n]*(?:\\[\s\S][^"\\\n]*)*"'
               r"|#[^\n]*"),
}


def _cso_removed_list(d: Union[str, Path], sha: str) -> Optional[List[dict]]:
    """A release's list of removed names (conformance/removed_names.json):
    the rows (name, replacement, removed_in, languages), or None when the
    release has no list (releases before v0.20.0) or it cannot be read."""
    b = _cso_git_blob(d, sha, _CSO_REMOVED_LIST)
    if b is None:
        return None
    try:
        rows = json.loads(b.decode("utf-8")).get("removed")
    except (ValueError, UnicodeDecodeError, AttributeError):
        return None
    if not isinstance(rows, list):
        return None
    return [r for r in rows if isinstance(r, dict) and isinstance(r.get("name"), str)
            and isinstance(r.get("replacement"), str) and isinstance(r.get("removed_in"), str)]


def _cso_removed_list_remote(source_repo: Optional[str], tag: str):
    """A release's list of removed names, read over the network: a shallow
    clone without file contents, then the one file. False when the tag
    cannot be read; otherwise as _cso_removed_list()."""
    if not shutil.which("git") or not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+",
                                                   source_repo or ""):
        return False
    d = tempfile.mkdtemp(prefix="cso_removed_")
    try:
        dest = os.path.join(d, "clone")
        res = _cso_git_net(["clone", "--quiet", "--depth", "1", "--filter=blob:none",
                            "--no-checkout", "--branch", tag, _cso_remote_url(source_repo), dest],
                           120)
        if res.returncode != 0:
            return False
        sha = _cso_git_out(dest, "rev-parse", "HEAD")
        if not sha:
            return False
        # Reading the file fetches its contents: no credential prompt.
        old = os.environ.get("GIT_TERMINAL_PROMPT")
        os.environ["GIT_TERMINAL_PROMPT"] = "0"
        try:
            return _cso_removed_list(dest, sha[0])
        finally:
            if old is None:
                os.environ.pop("GIT_TERMINAL_PROMPT", None)
            else:
                os.environ["GIT_TERMINAL_PROMPT"] = old
    finally:
        shutil.rmtree(d, ignore_errors=True)


def _cso_scan_root(mdir: Path, m: dict) -> Dict[str, Any]:
    """Where a scan reads: the git work tree that holds the manifest, or else
    the working folder; the vendored folder is left out (when the manifest
    is at the root, the files under ``vendored:`` are)."""
    top = _cso_git_out(mdir, "rev-parse", "--show-toplevel")
    if top:
        root = Path(top[0]).resolve()
        pre = (_cso_git_out(mdir, "rev-parse", "--show-prefix") or [""])
        rel = (pre[0] if pre else "").rstrip("/") or "."
    else:
        root = Path.cwd().resolve()
        md = Path(mdir).resolve()
        if md == root:
            rel = "."
        else:
            try:
                rel = md.relative_to(root).as_posix()
            except ValueError:
                rel = None
    if rel is None:
        exclude: List[str] = []
    elif rel == ".":
        exclude = [str(x) for x in (m.get("vendored") or [])]
    else:
        # One folder per language: the other languages' copies are vendored too.
        above = Path(rel).parent
        exclude = [rel] + [(above / s.name).as_posix() for s in _cso_sibling_dirs(mdir)]
    return {"root": root, "exclude": exclude}


def _cso_scan_files(root: Union[str, Path], exclude: Optional[List[str]] = None) -> List[str]:
    """The files a scan reads, relative to ``root`` and sorted: in a git work
    tree the tracked files and the untracked ones git does not ignore,
    elsewhere every file not hidden; less ``exclude`` (folders or files)."""
    root = Path(root)
    if shutil.which("git") and _cso_git_out(root, "rev-parse", "--show-toplevel") is not None:
        out = _cso_git_out(root, "-c", "core.quotepath=off", "ls-files", "--cached", "--others",
                           "--exclude-standard") or []
        files = list(dict.fromkeys(f for f in out if not f.startswith('"')))
    else:
        files = []
        for d, dirs, names in os.walk(root):
            dirs[:] = [x for x in dirs if not x.startswith(".")]
            for n in names:
                if not n.startswith("."):
                    files.append((Path(d) / n).relative_to(root).as_posix())
    files = [f.replace("\\", "/") for f in files]
    ex = [e.replace("\\", "/").rstrip("/") for e in (exclude or [])]
    ex = [e for e in ex if e and e != "."]
    files = [f for f in files if not any(f == e or f.startswith(e + "/") for e in ex)]
    return sorted(files)


def _cso_scan_kind(f: str) -> Optional[str]:
    """What a file holds: "r", "python", "chunks" (.Rmd, .qmd) or None."""
    mt = re.search(r"\.[^./]+$", f)
    if not mt:
        return None
    return {".r": "r", ".py": "python", ".rmd": "chunks", ".qmd": "chunks"}.get(mt.group(0).lower())


def _cso_chunk_lines(lines: List[str]) -> Dict[str, List[str]]:
    """The r and python chunks of a .Rmd or .qmd, each as the file's lines
    with every other line blank, so that line numbers stay the file's."""
    out = {"r": [""] * len(lines), "python": [""] * len(lines)}
    cur = None
    for i, ln in enumerate(lines):
        if cur is None:
            mt = re.match(r"[ \t]*```+[ \t]*\{[ \t]*([A-Za-z]+)", ln)
            if mt:
                lang = mt.group(1).lower()
                cur = lang if lang in ("r", "python") else "other"
        elif re.fullmatch(r"[ \t]*```+[ \t\r]*", ln):
            cur = None
        elif cur != "other":
            out[cur][i] = ln
    return out


def _cso_strip_code(text: str, lang: str) -> Dict[str, List[str]]:
    """Code without its comments, as lines: ``code`` with the strings
    emptied, ``keep`` with them as they are."""
    def code_rep(mt):
        t = mt.group(0)
        if t.startswith("#"):
            return ""
        if t.startswith("`"):
            return t
        return '"' + "\n" * t.count("\n") + '"'

    def keep_rep(mt):
        t = mt.group(0)
        return "" if t.startswith("#") else t

    pat = re.compile(_CSO_TOKENS[lang], re.ASCII)
    return {"code": pat.sub(code_rep, text).split("\n"),
            "keep": pat.sub(keep_rep, text).split("\n")}


def _cso_scan_text(code: List[str], keep: List[str], names: Dict[str, str],
                   lang: str) -> Dict[str, List[tuple]]:
    """The lines that call, and that define, each name (old -> new)."""
    calls: List[tuple] = []
    defs: List[tuple] = []
    pre = r"(?<![A-Za-z0-9._$@])" if lang == "r" else r"(?<![A-Za-z0-9_])"
    for old in names:
        e = re.escape(old)
        call = re.compile(pre + e + r"\s*\(", re.ASCII)
        for i, ln in enumerate(code, start=1):
            starts = [mt.start() for mt in call.finditer(ln)]
            if not starts:
                continue
            if lang == "r" or any(not re.search(r"(?:^|[^A-Za-z0-9_])(?:def|class)\s+$", ln[:s],
                                                re.ASCII) for s in starts):
                calls.append((i, old))
        if lang == "r":
            d1 = re.compile(pre + e + r"\s*(?:<<-|<-|=)\s*(?:function\b|\\\()", re.ASCII)
            d2 = re.compile(r"^\s*" + e + r"\s*(?:<<-|<-)", re.ASCII)
            d3 = re.compile(r"\bassign\s*\(\s*[\"']" + e + r"[\"']", re.ASCII)
            hits = [i for i, ln in enumerate(code, start=1)
                    if d1.search(ln) or d2.search(ln)
                    or (i <= len(keep) and d3.search(keep[i - 1]))]
        else:
            d = re.compile(r"^\s*(?:(?:async\s+)?def\s+" + e + r"\s*\(|class\s+" + e + r"\b|" + e
                           + r"\s*(?::[^=]*)?=(?!=))", re.ASCII)
            hits = [i for i, ln in enumerate(code, start=1) if d.search(ln)]
        defs += [(i, old) for i in hits]
    return {"calls": calls, "defs": defs}


def _cso_removed_calls(root: Union[str, Path], rows: List[dict], frm: Optional[str],
                       to: str, exclude: Optional[List[str]] = None) -> Dict[str, List[dict]]:
    """The consumer's calls to the names removed after ``frm`` (any, when
    ``frm`` is not a version), up to ``to``.

    Returns ``{"calls": [...], "own": [...]}``: each call a dict of
    ``file``, ``line``, ``language``, ``old`` and ``new``, one per line and
    name, in file and line order; each name the consumer defines itself a
    dict of ``name``, ``language``, ``file`` and ``line`` (its first
    definition). Calls to such a name are left out of ``calls``. Mirror of R
    ``.cso_removed_calls()``.
    """
    def in_range(ri):
        b = _cso_version_behind(frm, ri)
        return _cso_version_behind(to, ri) is False and (b is None or b)

    tab: Dict[str, Dict[str, str]] = {"r": {}, "python": {}}
    for r in rows:
        if not in_range(r["removed_in"]):
            continue
        for lg in r.get("languages") or []:
            if lg in tab:
                tab[lg][r["name"]] = r["replacement"]
    calls: List[dict] = []
    defs: List[dict] = []
    if tab["r"] or tab["python"]:
        root = Path(root)
        for f in _cso_scan_files(root, exclude):
            kind = _cso_scan_kind(f)
            p = root / f
            if kind is None or not p.is_file():
                continue
            b = p.read_bytes()
            if b"\x00" in b:
                continue
            text = b.decode("utf-8", "replace")
            if kind == "chunks":
                texts = {k: "\n".join(v) for k, v in _cso_chunk_lines(text.split("\n")).items()}
            else:
                texts = {kind: text}
            for lg, tx in texts.items():
                if not tab[lg] or not tx:
                    continue
                s = _cso_strip_code(tx, lg)
                h = _cso_scan_text(s["code"], s["keep"], tab[lg], lg)
                calls += [{"file": f, "line": i, "language": lg, "old": o, "new": tab[lg][o]}
                          for i, o in h["calls"]]
                defs += [{"name": o, "language": lg, "file": f, "line": i} for i, o in h["defs"]]
    defs.sort(key=lambda x: (x["file"], x["line"], x["name"]))
    own: List[dict] = []
    seen = set()
    for x in defs:
        if (x["language"], x["name"]) not in seen:
            seen.add((x["language"], x["name"]))
            own.append(x)
    own.sort(key=lambda x: (x["name"], x["language"]))
    calls = [c for c in calls if (c["language"], c["old"]) not in seen]
    calls.sort(key=lambda x: (x["file"], x["line"], x["old"]))
    return {"calls": calls, "own": own}


def _cso_removed_scan(mdir: Path, m: dict, d: Union[str, Path], sha: str, frm: Optional[str],
                      to: str) -> Optional[Dict[str, List[dict]]]:
    """The scan an update or a check runs: None when the release has no list."""
    rows = _cso_removed_list(d, sha)
    if rows is None:
        return None
    sr = _cso_scan_root(mdir, m)
    return _cso_removed_calls(sr["root"], rows, frm, to, sr["exclude"])


def _cso_removed_lines(rc: Dict[str, List[dict]], indent: str, mx: int = 20) -> List[str]:
    """The calls as console lines: at most ``mx``, then how many more."""
    n = len(rc["calls"])
    out = [f"{indent}{c['file']}:{c['line']}  {c['old']}() -> {c['new']}()" for c in rc["calls"][:mx]]
    if n > mx:
        out.append(f"{indent}... and {n - mx} more (the result's removed_calls lists them all)")
    if rc["own"]:
        out.append(f"{indent}defined in this repository, not flagged: "
                   + ", ".join(dict.fromkeys(x["name"] for x in rc["own"])))
    return out


def _cso_removed_body(rc: Optional[Dict[str, List[dict]]], tag: str) -> List[str]:
    """The scan in the pull-request body of an update (the same bytes as R
    ``.cso_removed_body()``); nothing when the release has no list."""
    if rc is None:
        return []
    if rc["calls"]:
        out = [f"Calls to names {tag} removes (rename each; the update does not):"]
        out += [f"- `{c['file']}:{c['line']}`: `{c['old']}()` -> `{c['new']}()`" for c in rc["calls"]]
    else:
        out = [f"Calls to names {tag} removes: none."]
    if rc["own"]:
        out.append("Names this repository defines itself, not flagged: "
                   + ", ".join(f"`{x['name']}` (`{x['file']}:{x['line']}`)" for x in rc["own"]) + ".")
    return [""] + out


def _cso_update_text(frm: str, tag: str, sha: str, source: str, lst: Dict[str, Any],
                     verified: str, tests: str, flagged: List[str],
                     removed: Optional[Dict[str, List[dict]]] = None) -> Dict[str, str]:
    """The commit message and pull-request body of an update (the same
    bytes as R ``.cso_update_text()``)."""
    def j(x):
        return ", ".join(x) if x else "none"
    nt = lst["not_taken"]
    rows = [
        f"Updated: {j(lst['updated'])}",
        f"Added: {j(lst['added'])}",
        f"Dropped: {j(lst['dropped'])}",
        f"Skipped, local edits: {j(lst['skipped'])}",
        f"Kept, not in {tag} (edited here, or not from {frm}): {j(lst['kept'])}",
        f"New in {tag}, not taken: "
        + ("cannot tell (the pulled_version tag is not readable)" if nt is None else j(nt)),
        f"Verified: {verified}",
        f"Tests: {tests}",
    ]
    title = f"Update cso-toolkit {frm} -> {tag}"
    msg = [title, "", f"Release: {source} {tag} ({sha[:7]})"] + rows
    body = [f"Updates the vendored cso-toolkit from {frm} to {tag} ({source}, commit "
            f"`{sha[:7]}`), made with `cso_toolkit_update()`.", ""] + [f"- {r}" for r in rows] + [""]
    body += (["Release notes flagged Breaking or Changed (read them before merging):"]
             + [f"- {x}" for x in flagged]) if flagged else \
        ["Release notes flagged Breaking or Changed: none."]
    body += _cso_removed_body(removed, tag)
    return {"title": title, "message": "\n".join(msg) + "\n", "body": "\n".join(body) + "\n"}


def cso_toolkit_update(target_version: Optional[str] = None, add: Optional[List[str]] = None, *,
                       branch: Optional[str] = None,
                       test_command: Union[None, bool, str, List[str]] = None,
                       dry_run: bool = False,
                       toolkit_source: Optional[Union[str, Path]] = None,
                       verbose: bool = True, debug: bool = False) -> Optional[dict]:
    """Update a consumer's vendored cso-toolkit, up to the commit.

    Mirror of R ``cso_toolkit_update()``: the whole update of a repository
    that vendors cso-toolkit, in one call started by hand. It never pushes.
    In order: refuses in reviewer mode, without a manifest or ``source:``,
    for a downgrade, outside a git repository, on a detached ``HEAD``, when
    the branch exists, with uncommitted changes (tracked files anywhere, or
    anything in the vendored folder), when an ``add`` file is already
    vendored, not in the release or already in the vendored folder, when
    the manifest could not be rewritten for the update (a ``README.md``
    whose folder cannot be told, a ``files:`` block line that cannot be
    read), and when the test program cannot be found (``None`` when
    ``pulled_version`` is already the target); prints the release notes and
    the plan; makes the branch (``chore/vendor-cso-toolkit-<tag>`` unless
    ``branch`` is given) from the current one; deletes each file the release
    drops that ``pulled_version`` shipped and that is unchanged since, and
    removes its ``vendored:`` line (a file under ``local_edits:``, edited
    here, or not shipped by ``pulled_version``, or when that tag cannot be
    read, is kept and listed); adds the ``add`` files to ``vendored:`` (a file new in the
    release is taken only when named there; the others are listed as not
    taken); pulls as :func:`cso_toolkit_pull` with ``confirm=False``;
    verifies every vendored file against the tag (line endings aside; local
    edits excepted) and the ``files:`` block against the files on disk;
    stages the vendored folder and runs the tests (``test_command``, or
    ``sh tools/check`` when the repository has ``tools/check``; none
    otherwise; ``False`` turns them off), stopping on a failure; commits
    ``Update cso-toolkit <from> -> <to>``; prints, without running them,
    the ``git push`` and ``gh pr create`` commands (after ``sh tools/check
    --record`` when the repository keeps check records in ``.checks/``) and
    writes the pull-request body to ``CSO_TOOLKIT_UPDATE_PR.md`` in the
    repository's git folder.  With ``dry_run=True`` it prints the notes, the plan and the
    diff and lists what would stop a real run; it writes nothing.

    **Calls to removed names.** When the release lists the names it removes
    (``conformance/removed_names.json``, from v0.20.0), the update reads the
    repository's R and Python code before anything is vendored: ``.R`` and
    ``.py`` files and the r and python chunks of ``.Rmd`` and ``.qmd`` files
    that git tracks or does not ignore, the vendored folder left out. It
    lists each call to a name removed after ``pulled_version``: file, line,
    old name and new name. Comments and strings are not read as code. A name
    the repository defines itself is listed as its own, and its calls are
    not flagged. The list is in the plan, in the result (``removed_calls``)
    and in the pull-request body; renaming the calls stays a human edit.

    Returns
    -------
    dict or None
        ``from``, ``to``, ``branch``, ``base``, ``commit``, ``files`` (the
        pull frame), ``updated``, ``added``, ``dropped``, ``skipped``,
        ``kept``, ``not_taken``, ``verified``, ``tests``, ``message``,
        ``pr_body``, ``pr_body_file``, ``commands``, ``news``,
        ``removed_calls`` (``None`` when the release lists no removed names;
        otherwise ``{"calls": [...], "own": [...]}``: each call a dict of
        ``file``, ``line``, ``language``, ``old`` and ``new``, each name the
        repository defines itself a dict of ``name``, ``language``, ``file``
        and ``line``); a dry run returns ``problems`` and no ``message``.

    Examples
    --------
    >>> cso_toolkit_update("v0.16.0", dry_run=True)                       # doctest: +SKIP
    >>> cso_toolkit_update("v0.16.0")                                     # doctest: +SKIP
    >>> cso_toolkit_update("v0.16.0", add=["dw_new.py"])                  # doctest: +SKIP
    >>> cso_toolkit_update("v0.16.0", test_command=["pytest", "tests"])   # doctest: +SKIP
    """
    fn = "cso_toolkit_update"
    verbose = verbose or debug
    if not _state._get("dw_apis_allowed"):
        raise _stop("WRITE_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.{fn}] Forbidden in reviewer mode.\n"
            "  Why: an update changes the vendored helpers, makes a branch and commits, a "
            "producer's decision.\n"
            "  Fix: switch the profile to producer mode:\n"
            "    from cso_toolkit import _state\n"
            "    _state.configure(dw_mode=\"producer\", dw_apis_allowed=True)\n"
            "  To inspect only, use cso_toolkit_diff(toolkit_source=\"<a local clone>\")."
        )
    if target_version is None:
        raise ValueError(
            f"[cso_toolkit.{fn}] `target_version` is required.\n"
            "  Why: an update names the release it moves to, chosen after reading its notes.\n"
            "  Fix: pass a tag, e.g. cso_toolkit_update(\"v0.16.0\"); "
            "cso_toolkit_check(quiet=False) shows the latest."
        )
    if isinstance(add, str):
        add = [add]
    if add is not None and not (isinstance(add, (list, tuple))
                                and all(isinstance(a, str) and a and not a.endswith("/") for a in add)):
        raise ValueError(
            f"[cso_toolkit.{fn}] `add` must name files, e.g. add=[\"dw_new.R\"].\n"
            "  Fix: pass the vendored names of the files to start vendoring (no folders, no None)."
        )
    add = list(dict.fromkeys(add or []))
    tc = [test_command] if isinstance(test_command, str) else test_command
    if not (tc is None or tc is False or (isinstance(tc, (list, tuple)) and len(tc) >= 1
                                          and all(isinstance(x, str) and x for x in tc))):
        raise ValueError(
            f"[cso_toolkit.{fn}] `test_command` must be a program and its arguments, False or None.\n"
            "  Fix: e.g. test_command=[\"sh\", \"tools/check\"]; False runs no tests; None runs "
            "tools/check when the repository has it."
        )
    m = _cso_require_manifest(fn)
    mpath = _cso_manifest_path()
    mdir = mpath.parent
    local = _cso_local_source(toolkit_source)
    tag = _cso_target_tag(m, target_version, local, fn)
    pinned = m.get("pulled_version")
    pinned_s = str(pinned) if pinned is not None else None
    # pulled_version that is not a version (e.g. inrepo) is shown as it is.
    frm = ("v?" if pinned_s is None else
           _cso_tag(pinned_s) if re.match(r"v?[0-9]", pinned_s) else pinned_s)
    if pinned_s is not None and _cso_norm_tag(pinned_s) == tag:
        if verbose:
            print(f"[cso_toolkit.{fn}] already at {tag}: nothing to update")
        return None
    if _cso_version_behind(tag, pinned_s):
        raise ValueError(
            f"[cso_toolkit.{fn}] {tag} is older than the vendored {frm} (pulled_version).\n"
            "  Why: the update command only moves forward.\n"
            f"  Fix: pass a tag after {frm}; to go back, use cso_toolkit_pull(\"{tag}\", "
            "allow_downgrade=True) and commit by hand."
        )

    # --- the repository: root, branch, cleanliness, tests ----------------------------
    if shutil.which("git") is None:
        raise RuntimeError(
            f"[cso_toolkit.{fn}] The update makes a branch and a commit, but git is not on the "
            "PATH.\n  Fix: install git, or use cso_toolkit_sync() and commit by hand."
        )
    top = _cso_git_out(mdir, "rev-parse", "--show-toplevel")
    if not top:
        raise RuntimeError(
            f"[cso_toolkit.{fn}] {mdir} is not in a git repository.\n"
            "  Why: the update ends in a commit on a new branch.\n"
            "  Fix: run it in the consumer's clone, or use cso_toolkit_sync() where there is no git."
        )
    root = Path(top[0]).resolve()
    root_s = top[0]
    rel = ((_cso_git_out(mdir, "rev-parse", "--show-prefix") or [""]) + [""])[0].rstrip("/") or "."
    br = branch if branch is not None else f"chore/vendor-cso-toolkit-{tag}"
    if not (isinstance(br, str) and br
            and _cso_git_run(root, "check-ref-format", "--branch", br).returncode == 0):
        raise ValueError(
            f"[cso_toolkit.{fn}] `branch` must be one valid branch name.\n"
            f"  Fix: pass e.g. branch=\"chore/vendor-cso-toolkit-{tag}\", or leave it None."
        )
    problems: List[str] = []

    def refuse(text: str) -> None:
        if dry_run:
            problems.append(re.sub(r"^\[[^]]*\] ", "", text.split("\n", 1)[0]))
        else:
            raise RuntimeError(text)

    b = _cso_git_out(root, "symbolic-ref", "--quiet", "--short", "HEAD")
    base = b[0] if b else None
    if base is None:
        refuse(f"[cso_toolkit.{fn}] HEAD is detached in {root_s}.\n"
               "  Why: the update branches from the branch its pull request will go into.\n"
               "  Fix: switch to that branch (e.g. git switch main) and run it again.")
    if _cso_git_out(root, "rev-parse", "--verify", "--quiet", f"refs/heads/{br}") is not None:
        refuse(f"[cso_toolkit.{fn}] Branch {br} already exists.\n"
               "  Why: the update makes its own branch, so an earlier attempt is never mixed in.\n"
               f"  Fix: delete or rename that branch if it is an abandoned attempt (git branch -D "
               f"{br}), or pass another `branch`.")
    dirty = list(dict.fromkeys(
        (_cso_git_out(root, "status", "--porcelain", "--untracked-files=no") or [])
        + (_cso_git_out(mdir, "status", "--porcelain", "--untracked-files=all", "--", ".") or [])))
    if dirty:
        refuse(f"[cso_toolkit.{fn}] {root_s} has uncommitted changes:\n   "
               + "\n   ".join(dirty[:10]) + "\n"
               "  Why: the update is one reviewable commit on a new branch, and the tests run on "
               f"the working tree, so it starts from a clean one (tracked files, and everything in "
               f"{rel}/).\n"
               "  Fix: commit or stash those changes, then run it again (dry_run=True to look first).")
    if tc is False:
        tests: Dict[str, Any] = {"cmd": None, "text": "turned off"}
    elif tc is None:
        tests = ({"cmd": ["sh", "tools/check"], "text": ""} if (root / "tools" / "check").is_file()
                 else {"cmd": None, "text": "none found (no tools/check in the repository)"})
    else:
        tests = {"cmd": list(tc), "text": ""}
    if tests["cmd"] and shutil.which(tests["cmd"][0]) is None \
            and not (root / tests["cmd"][0]).is_file():
        refuse(f"[cso_toolkit.{fn}] The test command's program, {tests['cmd'][0]}, is not on the "
               "PATH.\n"
               "  Why: the update runs the tests before it commits.\n"
               "  Fix: put it on the PATH (sh comes with Git for Windows), pass "
               "test_command=[\"<program>\", ...], or test_command=False to commit without tests.")

    # --- the release, its notes and the plan -------------------------------------------
    tree = _cso_upstream_tree(m["source"], tag, local, fn, base=pinned_s,
                              base_commit=m.get("pulled_commit"), debug=debug)
    try:
        nw = _cso_news_show(fn, tree, pinned_s, tag, verbose)
        # Calls to the names the release removes, read before anything is vendored.
        rc = _cso_removed_scan(mdir, m, tree.dir, tree.sha, pinned_s, tag)
        pre, _ = _cso_diff_core(m, mdir, tree, fn)
        pre_files = [r["file"] for r in pre]
        # A file not in the release is deleted only when pulled_version shipped
        # it and it is unchanged since: a file the release never had (the
        # consumer's own, or ignored by git) or one edited here is kept and listed.
        gone = [r["file"] for r in pre if r["status"] == "missing_upstream"]

        def keep_gone(f: str) -> bool:
            if _cso_in_edits(f, m.get("local_edits")) or tree.base_sha is None:
                return True
            was = _cso_git_blob(tree.dir, tree.base_sha, _cso_upstream_path(f, fn, pre_files))
            lp = mdir / f
            return was is None or (lp.is_file() and not _cso_same(lp.read_bytes(), was))

        kept = [f for f in gone if keep_gone(f)]
        drop = [f for f in gone if f not in kept]
        listed = [str(x) for x in (m.get("vendored") or [])]
        drop_listed = [f for f in listed if f in drop]
        for a in add:
            if a in pre_files and a not in drop:
                raise ValueError(
                    f"[cso_toolkit.{fn}] {a} is already vendored.\n"
                    "  Fix: leave it out of `add`; the update refreshes it anyway."
                )
            try:
                up = _cso_upstream_path(a, fn, [f for f in listed if f not in drop_listed] + add)
            except ValueError:
                up = None
            if up is None or _cso_git_blob(tree.dir, tree.sha, up) is None:
                where = f" (looked for {up})" if up else ""
                raise ValueError(
                    f"[cso_toolkit.{fn}] {a} is not a file of cso-toolkit {tag}{where}.\n"
                    "  Why: `add` takes files of the release (*.R from r/R/, *.py from python/src/).\n"
                    "  Fix: check the name against the release notes; "
                    f"cso_toolkit_diff(\"{tag}\") lists what the release has for the files you vendor."
                )
            if (mdir / a).exists():
                raise ValueError(
                    f"[cso_toolkit.{fn}] {a} is already in {mdir}, but not vendored.\n"
                    "  Why: the pull would overwrite it with the release's copy.\n"
                    "  Fix: move or rename that file first, or list it under `vendored:` by hand "
                    "if it is the release's file."
                )
        not_taken = _cso_new_upstream(tree, pre_files + add)
        m2 = dict(m)
        m2["vendored"] = [f for f in listed if f not in drop_listed] + add
        mbytes = (_cso_manifest_vendored(mpath, listed, drop_listed, add, fn)
                  if (drop_listed or add) else None)
        # What the pull will need from the manifest, checked before the branch:
        # every file maps to the release, and the files: block can be rewritten.
        files2 = [f for f in _cso_vendored_files(m2, mdir, tree, fn) if f not in drop]
        for f in files2:
            _cso_upstream_path(f, fn, files2)
        s2 = (mbytes if mbytes is not None else mpath.read_bytes()).decode("utf-8")
        mlines = re.split(r"\r?\n", s2)
        if s2.endswith("\n"):
            mlines = mlines[:-1]
        fb2 = next((i for i, ln in enumerate(mlines) if re.fullmatch(r"files:[ \t]*(#.*)?", ln)), None)
        if fb2 is not None:
            dummy = {f: "0" * 64 for f in files2}
            if _cso_files_block_read(_cso_files_block_set(mlines, fb2, dummy), fb2) != dummy:
                raise RuntimeError(
                    f"[cso_toolkit.{fn}] The manifest's files: block cannot be rewritten for the "
                    "update.\n"
                    "  Why: a line of the block cannot be read as `file: \"sha256\"`, so after the "
                    "pull it would not list exactly the vendored files.\n"
                    "  Fix: write the block as one `file: \"sha256\"` line per vendored file (or "
                    "remove it), commit, and run the update again. Nothing was changed."
                )
        tests_s = " ".join(tests["cmd"]) if tests["cmd"] else tests["text"]
        if verbose:
            def j(x):
                return ", ".join(x) if x else "none"
            nts = ("cannot tell (the pulled_version tag is not readable)" if not_taken is None else
                   j(not_taken) + (" (pass add= to take them)" if not_taken else ""))
            print("\n".join([
                f"[cso_toolkit.{fn}] plan {frm} -> {tag} in {root_s}, on a new branch {br} from "
                f"{base or '<detached HEAD>'}:",
                f"   drop (not in {tag}): {j(drop)}",
                f"   keep (not in {tag}; edited here, or not from {frm}): {j(kept)}",
                f"   add (add=): {j(add)}",
                f"   new in {tag}, not taken: {nts}",
                f"   tests: {tests_s}"]
                + ([f"   calls to names {tag} removes: "
                    + (f"{len(rc['calls'])} (rename them; the update does not)" if rc["calls"]
                       else "none")] + _cso_removed_lines(rc, "      ") if rc is not None else [])))
        ctx = {"tree": tree, "m": m2, "skip_dirty": True, "drop": drop}

        if dry_run:
            df = _cso_pull_impl(fn, tag, False, True, toolkit_source, False, verbose, debug,
                                sync=False, ctx=ctx)
            if verbose:
                print(f"[cso_toolkit.{fn}] dry run: "
                      + ("a real run would stop: " + "; ".join(problems) if problems else
                         "a real run would go ahead. Nothing written, no branch made."))
            return {"from": frm, "to": tag, "branch": br, "base": base, "commit": None,
                    "files": df, "dropped": drop, "kept": kept, "added": add,
                    "not_taken": not_taken, "tests": tests_s, "news": nw["lines"],
                    "problems": problems, "removed_calls": rc}

        # --- branch, drops and adds, pull --------------------------------------------
        r = _cso_git_run(root, "checkout", "--quiet", "-b", br)
        if r.returncode != 0:
            raise RuntimeError(
                f"[cso_toolkit.{fn}] git could not make the branch {br}:\n   "
                + "\n   ".join(_cso_out_lines(r)[-3:]) + "\n"
                "  Fix: resolve what git reports and run it again; nothing was changed."
            )
        back = (f"nothing is committed. Inspect with git status on {br}; to abandon, run git "
                f"checkout -f {base or '<your branch>'}, then git branch -D {br}, and delete any "
                "file the update added (git status lists them)")
        if mbytes is not None:
            _cso_write_atomic(mbytes, mpath)
        for f in drop:
            (mdir / f).unlink(missing_ok=True)
        df = _cso_pull_impl(fn, tag, False, False, toolkit_source, False, verbose, debug,
                            sync=False, ctx=ctx)

        # --- verify ------------------------------------------------------------------
        m3 = _cso_load_manifest() or {}
        files = _cso_vendored_files(m3, mdir, tree, fn)
        acts = dict(zip(df["file"], df["action"]))
        check = [f for f in df["file"] if acts[f] not in ("skipped_local_edit", "kept")]
        bad = []
        for f in check:
            lp = mdir / f
            tgt = _cso_git_blob(tree.dir, tree.sha, _cso_upstream_path(f, fn, files))
            if not lp.is_file() or tgt is None or not _cso_same(lp.read_bytes(), tgt):
                bad.append(f)
        bad += [f for f in files if f not in acts]
        s = mpath.read_bytes().decode("utf-8")
        lines = re.split(r"\r?\n", s)
        if s.endswith("\n"):
            lines = lines[:-1]
        fb = next((i for i, ln in enumerate(lines) if re.fullmatch(r"files:[ \t]*(#.*)?", ln)), None)
        block = "no files: block"
        if fb is not None:
            want = {f: _cso_sha256((mdir / f).read_bytes()) for f in files if (mdir / f).is_file()}
            ok = _cso_files_block_read(lines, fb) == want
            block = ("the files: block matches the files on disk" if ok else
                     "the files: block does NOT match the files on disk")
        if bad or "NOT" in block:
            raise RuntimeError(
                f"[cso_toolkit.{fn}] The update did not verify.\n"
                f"   files that differ from {tag}: {', '.join(bad) if bad else 'none'}\n"
                f"   {block}\n"
                "  Why: after the pull every vendored file (local edits aside) should be the tag's "
                "bytes, and the files: block should list the files on disk.\n"
                f"  Fix: {back}."
            )
        verified = f"{len(check)} vendored file(s) match {tag}, line endings aside; {block}"

        # --- stage, test, commit -----------------------------------------------------
        r = _cso_git_run(root, "add", "-A", "--", rel)
        if r.returncode != 0:
            raise RuntimeError(
                f"[cso_toolkit.{fn}] git add failed:\n   "
                + "\n   ".join(_cso_out_lines(r)[-3:]) + f"\n  Fix: {back}."
            )
        if tests["cmd"]:
            if verbose:
                print(f"[cso_toolkit.{fn}] running the tests: {tests_s}")
            st = _cso_run_tests(root, tests["cmd"])
            if st != 0:
                raise RuntimeError(
                    f"[cso_toolkit.{fn}] The tests failed ({tests_s} exited with {st}).\n"
                    "  Why: the update commits only after the consumer's tests pass on it.\n"
                    f"  Fix: the update is staged on {br}; fix the failure there and commit by "
                    f"hand, or {back[len('nothing is committed. '):]}."
                )
            tests["text"] = f"passed: {tests_s}"
        lst = {"updated": [f for f in df["file"] if acts[f] == "updated"],
               "added": [f for f in df["file"] if acts[f] == "added"],
               "dropped": drop,
               "skipped": [f for f in df["file"] if acts[f] == "skipped_local_edit"],
               "kept": kept, "not_taken": not_taken}
        txt = _cso_update_text(frm, tag, tree.sha, m["source"], lst, verified, tests["text"],
                               nw["flagged"], rc)
        fd_, mfile = tempfile.mkstemp(prefix="cso_update_msg_")
        try:
            with os.fdopen(fd_, "wb") as fh:
                fh.write(txt["message"].encode("utf-8"))
            r = _cso_git_run(root, "commit", "--quiet", "-F", mfile)
        finally:
            os.unlink(mfile)
        if r.returncode != 0:
            raise RuntimeError(
                f"[cso_toolkit.{fn}] git did not commit (a hook may have refused):\n   "
                + "\n   ".join(_cso_out_lines(r)[-5:]) + "\n"
                f"  Fix: the update is staged on {br}; resolve what git reports and commit by "
                f"hand, or {back[len('nothing is committed. '):]}."
            )
        sha = (_cso_git_out(root, "rev-parse", "HEAD") or [""])[0]

        # --- the next steps: printed, not run ----------------------------------------
        gitdir = (_cso_git_out(root, "rev-parse", "--absolute-git-dir") or [f"{root_s}/.git"])[0]
        body_file = f"{gitdir}/CSO_TOOLKIT_UPDATE_PR.md"
        Path(body_file).write_bytes(txt["body"].encode("utf-8"))
        remotes = _cso_git_out(root, "remote") or []
        rem = "origin" if "origin" in remotes else (remotes[0] if remotes else "<remote>")
        # A repository that keeps check records (.checks/) refuses a push without one.
        cmds = (["sh tools/check --record"] if (root / ".checks").is_dir() else []) + [
                f"git push -u {rem} {br}",
                f"gh pr create --base {base} --head {br} --title \"{txt['title']}\" "
                f"--body-file \"{body_file}\""]
        if verbose:
            print("\n".join(
                [f"[cso_toolkit.{fn}] committed {sha[:7]} on {br}: \"{txt['title']}\". Nothing "
                 "pushed.",
                 "Read the change (git show --stat), then push and open the pull request:"]
                + [f"   {c}" for c in cmds]
                + ["", f"pull-request body ({body_file}):", "", txt["body"]]))
        return {"from": frm, "to": tag, "branch": br, "base": base, "commit": sha, "files": df,
                "updated": lst["updated"], "added": lst["added"], "dropped": drop,
                "skipped": lst["skipped"], "kept": kept, "not_taken": not_taken,
                "verified": verified, "tests": tests["text"], "message": txt["message"],
                "pr_body": txt["body"], "pr_body_file": body_file, "commands": cmds,
                "news": nw["lines"], "removed_calls": rc}
    finally:
        tree.cleanup()
