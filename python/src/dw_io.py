"""Uniform read/write helpers for DW-Production Python pipelines.

Toolkit version: 0.25.0

Python port of ``r/R/dw_io.R``.  Auto-dispatch by file extension; same
mode contract (reviewer sessions cannot write to canonical without an
explicit override); same Z: drive + Teams mirror semantics; same
``.provenance.json`` sidecar emission.

v0.4.0 mode-contract tightening (issue #14):

* **Producer writes are redundant**: every primary write is mirrored
  to BOTH the Z: drive AND the Teams canonical deposit.  At least one
  must be available or :func:`dw_save` hard-stops.
* **Reviewer writes are forbidden** under canonical OR Z: drive paths
  (was canonical-only).
* **Reviewer reads are network-first**: Teams → Z: → repo-local
  fallback (emits ``provenance`` warning) → hard-stop.  Producer reads
  remain local-first (v0.3.0 preserved).
* **`overwrite` default flipped** ``True → False`` for :func:`dw_save`
  — protects against silent re-write of frozen deposits.  Breaking
  change; see ``NEWS.md`` migration notes.  Since step 4 (decision 1)
  the default is ``None``: ``True`` for a reviewer's sandbox target,
  ``False`` otherwise, as in R.

Mode is a SESSION property only — set by ``dw_mode`` in
``~/.config/user_config.yml`` and read by ``profile_DW-Production.py``
into :mod:`cso_toolkit._state`.  It is NOT a per-call argument on
:func:`dw_save` / :func:`dw_use`.  Path globals
(``teamsWrkData``, ``teamsRawData``, ``dwMetaData``) are already
mode-aware in the profile; helpers below resolve through them.

Public entry points:

* :func:`dw_save` — uniform write with auto-dispatch + Teams + Z: mirror
* :func:`dw_use` — uniform read with auto-dispatch + Z: integrity check
* :func:`dw_compare` — added / removed / changed comparison
* :func:`dw_merge` — Stata-style merge with cardinality assert
* :func:`dw_resolve_path` — logical → filesystem path resolution
* :func:`dw_is_canonical` — canonical-root test
* :func:`dw_verify_z` — Teams vs Z: integrity check
* :func:`dw_stage` — reviewer copy of a canonical input, hash-guarded
* :func:`dw_isid` — Stata-style uniqueness check
* :func:`dw_toolkit_version` — return the version stamp ("0.25.0")
"""

from __future__ import annotations

import contextlib
import datetime as _dt
import getpass
import gzip
import io
import json
import logging
import math
import os
import platform
import re
import shutil
import sys
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, Iterator, List, Mapping, Optional, Sequence, Union

import numpy as np
import pandas as pd

from . import _state
from .dw_project import (_collab_preflight, _current_user, _iso, _now_iso, _parse_iso,
                         _report_header, _sha256_eol_variants, _sha256_file, _str1)
from .dw_warnings import (_LOG, DwDeprecationWarning, DwError, _expecting, _made_by_read, _quiet, _record_of, _stop,
                          _warn)

_log = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Constants and small helpers
# ---------------------------------------------------------------------------

#: Valid kinds for :func:`dw_resolve_path`.  Mirrors the R helper.
_KINDS = ("wrk", "raw", "meta")

#: Tabular formats — :func:`dw_use` coerces these to the requested ``as_``
#: return type.
_TABULAR = ("csv", "tsv", "txt", "xlsx", "xlsm", "dta", "parquet")


#: Paths ignore letter case on Windows.
_FOLD_CASE = os.name == "nt"


def _normalize(p: Union[str, Path]) -> str:
    """Forward-slash, absolute path comparison form.  Equivalent to R's
    ``normalizePath(p, winslash = "/", mustWork = FALSE)``."""
    return str(Path(p).resolve(strict=False)).replace("\\", "/")


def _join_under(root_n: str, rel: str) -> str:
    """Join a normalised root and a relative path with one ``/``.

    Keeps the root as it is: a UNC root (``//server/share``, which
    :func:`_normalize` gives for a mapped network drive on Windows) must
    keep its leading ``//``.  Collapsing every ``//`` turned
    ``//server/share/x`` into ``/server/share/x``, a folder on the
    current drive (#225).
    """
    stem = root_n.rstrip("/")
    rel = rel.lstrip("/")
    if rel:
        return f"{stem}/{rel}"
    # The root of a drive (Z:/) or of the file system keeps its slash.
    return stem if stem and not stem.endswith(":") else stem + "/"


def _rel_under(path: Union[str, Path], root: Union[str, Path]) -> Optional[str]:
    """Where a path is below a folder: the part of ``path`` below ``root``.

    The one rule for "is this path inside that folder", used wherever a path
    is moved from one root to another (the sandbox, the deposit, Z:).  Whole
    folder names must match, so ``.../deposit-old`` is not inside
    ``.../deposit``.  On Windows, where paths ignore letter case, so does the
    comparison.  Neither path has to exist.

    Returns ``""`` when ``path`` is ``root``, and ``None`` when it is not
    inside it.  The R sibling is ``.dw_rel_under`` in ``dw_io.R``.
    """
    return _rel_form(_normalize(path), _normalize(root))


def _rel_form(path_n: str, root_n: str) -> Optional[str]:
    """:func:`_rel_under` for two paths :func:`_normalize` already gave."""
    p = path_n.rstrip("/").split("/")
    r = root_n.rstrip("/").split("/")
    head = p[:len(r)]
    if _FOLD_CASE:
        head, r = [x.lower() for x in head], [x.lower() for x in r]
    return "/".join(p[len(r):]) if head == r else None


def _swap_root(path: Union[str, Path], from_root: Optional[Union[str, Path]],
               to_root: Optional[Union[str, Path]]) -> Optional[str]:
    """The same place below another root, or ``None`` when ``path`` is not
    inside ``from_root`` or a root is not set."""
    if not from_root or not to_root:
        return None
    rel = _rel_under(path, from_root)
    return None if rel is None else _join_under(_normalize(to_root), rel)


def _content_sha256(path: Union[str, Path]) -> Optional[str]:
    """SHA-256 of what an Excel workbook says, without its packaging (issue 679).

    SharePoint rewrites a workbook that is uploaded: it adds properties of the
    library and changes the lists of parts, so the file's SHA-256 changes and
    its sheets do not.  This checksum is taken over the parts under ``xl/``
    (sheets, shared texts, styles, the workbook) without the ``.rels`` files,
    in the order of their names: for each, its name, its length and its bytes.
    R (``.dw_content_sha256``) and Stata (``_dw_content_sha256``) agree.
    ``None`` for a file that is not a workbook, is damaged, or has a part
    whose name :func:`dw_unzip` would refuse.
    """
    import hashlib
    import zipfile
    import zlib

    from .dw_download import _unzip_names
    h = hashlib.sha256()
    try:
        with zipfile.ZipFile(path) as z:
            if _unzip_names([n.replace("\\", "/").removesuffix("/") for n in z.namelist()]):
                return None
            parts = sorted((n for n in z.namelist() if n.startswith("xl/") and not n.endswith((".rels", "/"))),
                           key=lambda n: n.encode("utf-8"))
            if "xl/workbook.xml" not in parts:
                return None
            for n in parts:
                b = z.read(n)
                h.update(f"{n}\n{len(b)}\n".encode("utf-8"))
                h.update(b)
    except (OSError, EOFError, zipfile.BadZipFile, zlib.error, RuntimeError, NotImplementedError):
        return None
    return h.hexdigest()


def _same_record(a: Union[str, Path], b: Union[str, Path]) -> bool:
    """Whether two files with different bytes say the same.

    Two records (``.provenance.json``) do when they differ only by ``z_copy``,
    the mark of a copy that a review adds to Z:, or by ``places``, where the
    original and the copies are: a place that was not connected cannot say so
    itself.  Records that differ in anything else, or with neither block and
    different bytes, are different.  Two Excel workbooks do when their
    contents are the same (:func:`_content_sha256`): SharePoint changes the
    rest on upload.  ``False`` for any other kind of file.
    """
    if _is_workbook(a) and _is_workbook(b):
        x = _content_sha256(a)
        return x is not None and x == _content_sha256(b)
    if not all(str(f).lower().endswith(".provenance.json") for f in (a, b)):
        return False
    try:
        ra, rb = (json.loads(Path(f).read_text(encoding="utf-8")) for f in (a, b))
    except (OSError, ValueError):
        return False
    marks = ("z_copy", "places")
    if not (isinstance(ra, dict) and isinstance(rb, dict)) or not any(k in ra or k in rb for k in marks):
        return False
    for k in marks:
        ra.pop(k, None)
        rb.pop(k, None)
    return ra == rb


def _is_workbook(path: Union[str, Path]) -> bool:
    return str(path).lower().endswith((".xlsx", ".xlsm"))


def _fits_record(path: Union[str, Path], rec: Any, sha: Optional[str]) -> str:
    """Whether a file is the one its record describes.

    ``"yes"``, ``"same content"`` (an Excel file whose packaging changed),
    ``"no"``, or ``"not known"`` when one side has no checksum.  ``sha`` is
    the file's SHA-256.
    """
    said = _str1(rec.get("sha256")) if isinstance(rec, dict) else None
    if sha is None or said is None:
        return "not known"
    if said.lower() == sha.lower():
        return "yes"
    content = _str1(rec.get("content_sha256")) if _is_workbook(path) else None
    return "same content" if content is not None and _content_sha256(path) == content.lower() else "no"


def _two_places(path: str) -> Dict[str, Any]:
    """A file's place in the deposit and on Z:, and its folder in the records.

    ``teams`` and ``z`` (paths, or ``None``), ``folder`` (the first folder
    under the working or the raw data, or ``"_root"``), ``key`` (the path
    under it), ``wrk`` (whether it is of the working data), ``deposit``
    (whether the deposit's folder is on this machine) and ``z_state``
    (``"none"`` when the session names no Z:, ``"unreachable"`` or
    ``"here"``).
    """
    def root(name: str) -> Optional[str]:
        x = _state._get(name)
        return str(x) if x not in (None, "") else None

    z_root, teams_root = root("dwZDrive"), root("teamsFolderCanonical")
    home = _in_repo(path)
    if home is not None and home["teams"] is not None:
        path = str(home["teams"])
    teams = _swap_root(path, z_root, teams_root) if z_root and teams_root else None
    if teams is None:
        teams = _normalize(path) if dw_is_canonical(path) else _dw_remote_mirrors(path)["teams"]
        teams = None if teams is None else str(teams)
    z = _swap_root(teams, teams_root, z_root) if teams and z_root and teams_root else None
    named = z_root is not None or _state._get("dw_z_available") is not None
    at: Dict[str, Any] = {
        "teams": teams, "z": z, "folder": "_root", "key": os.path.basename(path), "wrk": False, "deposit": False,
        "z_state": ("none" if not named else
                    "here" if z_root and _state._get("dw_z_available") is True and os.path.isdir(z_root) else "unreachable")}
    if teams is None:
        return at
    for name in ("teamsWrkDataCanonical", "teamsRawDataCanonical", "teamsFolderCanonical"):
        canon = root(name)
        rel = _rel_under(teams, canon) if canon else None
        if not canon or not rel:
            continue
        first, _, rest = rel.partition("/")
        at["folder"], at["key"] = (first, rest) if rest else ("_root", rel)
        at["wrk"], at["deposit"] = name == "teamsWrkDataCanonical", os.path.isdir(canon)
        break
    return at


def _json_add(txt: str, name: str, value: Mapping[str, Any]) -> Optional[str]:
    """Add a member to a JSON object's text, and leave every other byte as it
    was.  ``None`` when ``txt`` is not an object, has the member already, or
    would not read the same afterwards."""
    try:
        parsed = json.loads(txt)
    except ValueError:
        return None
    if not isinstance(parsed, dict) or name in parsed:
        return None
    pos = txt.rfind("}")
    nl = "\r\n" if "\r\n" in txt else "\n"
    members = f",{nl}".join(f'    "{k}": {json.dumps(v, ensure_ascii=False)}' for k, v in value.items())
    before = txt[:pos].rstrip()
    out = (before + (nl if before.endswith("{") else "," + nl) + f'  "{name}": {{{nl}{members}{nl}  }}{nl}' + txt[pos:])
    try:
        chk = json.loads(out)
    except ValueError:
        return None
    return out if {k: chk.get(k) for k in parsed} == parsed else None


def _fill_z(fn: str, value: Optional[str] = None) -> str:
    """What a reviewer's run does with a file that Z: lacks: the argument
    ``fill_z``, else the session's ``dw_fill_z``, else ``"reproduced"``.
    Another word than ``reproduced``, ``all`` or ``none`` stops."""
    x = _state._get("dw_fill_z") if value is None else value
    if x is None:
        return "reproduced"
    if x in ("reproduced", "all", "none"):
        return str(x)
    raise ValueError(
        f'[cso_toolkit.{fn}] Unknown {"dw_fill_z" if value is None else "fill_z"} "{x}".\n'
        "  Why: it says which files a reviewer's run may add to Z:, so another word is not guessed at.\n"
        "  Fix: use reproduced (the default), all or none.")


def _dw_root_for(kind: str) -> Optional[str]:
    """Return the profile-defined root for a kind (``"wrk"`` | ``"raw"`` | ``"meta"``)."""
    if kind == "wrk":
        return _state._get("teamsWrkData")
    if kind == "raw":
        return _state._get("teamsRawData")
    if kind == "meta":
        return _state._get("dwMetaData")
    raise ValueError(
        f"[cso_toolkit.dw_io] Unknown kind: {kind!r}.\n"
        f"  Expected one of {_KINDS}.\n"
        f"  Fix: pass kind=\"wrk\" (working data), \"raw\" (raw inputs), "
        "or \"meta\" (metadata)."
    )


#: IO-contract version string — names the *behaviour-contract release*
#: that this `dw_io` exposes.  This is the version vendored consumers
#: should pin against; it is set independently of the package-build
#: versions (``r/DESCRIPTION`` Version + ``python/pyproject.toml``
#: version), which roll along the development line (e.g. R
#: ``0.3.0.9000`` and Python ``0.4.0.dev0`` until the release PR bumps
#: both to ``0.4.0``).  Exposed publicly via :func:`dw_toolkit_version`
#: so callers can stamp logs / provenance and assert minimum-contract
#: requirements in profile scripts.
_TOOLKIT_VERSION = "0.25.0"


def dw_toolkit_version() -> str:
    """Return the cso-toolkit semver in sync with R and Python sides.

    Returns
    -------
    str
        Semver string (``"0.25.0"``).

    Examples
    --------
    >>> from cso_toolkit import dw_toolkit_version
    >>> dw_toolkit_version()
    '0.25.0'
    """
    return _TOOLKIT_VERSION


def _written_with() -> dict:
    """What wrote a file: the ``written_with`` field of every sidecar (#600)."""
    return {"language": "Python", "version": platform.python_version(), "toolkit": _TOOLKIT_VERSION}


def dw_verbosity(verbose: Optional[bool] = None, debug: Optional[bool] = None) -> dict:
    """Set the toolkit's progress and troubleshooting messages for the session.

    Mirrors R's ``dw_verbosity()``.  The settings live in
    :mod:`cso_toolkit._state` (``dw_verbose``, ``dw_debug``); a helper whose
    ``verbose`` or ``debug`` argument is left at ``None`` follows them.  The
    call also sets the level of the ``cso_toolkit`` logger, which the IO,
    project, API and sync modules log through: ``DEBUG`` when debug is on,
    ``INFO`` when only verbose is on, ``WARNING`` when both are off.  The
    package adds no handler, so records below ``WARNING`` appear only once
    the script configures logging (``logging.basicConfig()``).

    Parameters
    ----------
    verbose
        ``True`` or ``False``: show progress and results.  ``None`` leaves
        the setting unchanged (unset means on).
    debug
        ``True`` or ``False``: show troubleshooting detail; implies verbose.
        ``None`` leaves the setting unchanged (unset means off).

    Returns
    -------
    dict
        The settings in effect after the call, ``{"verbose": bool, "debug":
        bool}``.  Because debug implies verbose, ``verbose`` is ``True``
        whenever ``debug`` is, even after ``verbose=False``.

    Examples
    --------
    >>> from cso_toolkit import dw_verbosity
    >>> old = dw_verbosity()                    # read without changing
    [cso_toolkit.dw_verbosity] verbose=True | debug=False
    >>> dw_verbosity(verbose=False)             # quiet for the session
    [cso_toolkit.dw_verbosity] verbose=False | debug=False
    {'verbose': False, 'debug': False}
    >>> dw_verbosity(debug=True)                # detail; debug implies verbose
    [cso_toolkit.dw_verbosity] verbose=True | debug=True
    {'verbose': True, 'debug': True}
    >>> _ = dw_verbosity(**old)                 # put the session back
    [cso_toolkit.dw_verbosity] verbose=True | debug=False
    """
    if verbose is not None:
        _state.dw_verbose = bool(verbose)
    if debug is not None:
        _state.dw_debug = bool(debug)
    v, d = _state._vd()
    logging.getLogger("cso_toolkit").setLevel(
        logging.DEBUG if d else logging.INFO if v else logging.WARNING)
    print(f"[cso_toolkit.dw_verbosity] verbose={v} | debug={d}")
    return {"verbose": v, "debug": d}


def dw_root(kind: str = "wrk") -> Optional[str]:
    """Return the profile-defined root for a logical ``kind``.

    Mirrors the R ``dw_root()``: a thin public wrapper over the mode-aware
    root resolver. ``kind`` is one of ``"wrk"`` (working data), ``"raw"``
    (raw inputs), or ``"meta"`` (metadata). Returns the root string, or
    ``None`` when the profile has not set it (matching R's ``NULL``); raises
    ``ValueError`` for an unknown kind.

    Examples
    --------
    >>> from cso_toolkit import _state, dw_root
    >>> _state.configure(teamsWrkData="/tmp/wrk")
    >>> dw_root("wrk")
    '/tmp/wrk'
    """
    return _dw_root_for(kind)


def dw_default_unicef_allowlist() -> tuple:
    """Return the default UNICEF remote-URL freeze allowlist patterns.

    Mirrors the R ``dw_default_unicef_allowlist()``: the two PCRE patterns
    matching ``unicef-drp`` GitHub raw + repo URLs. Pass to
    ``_state.configure(dw_url_allowlist=dw_default_unicef_allowlist())`` (or
    extend it) so ``dw_use`` accepts those URLs under the remote-URL freeze.

    Returns
    -------
    tuple of str
        Two anchored regular expressions.

    Examples
    --------
    The patterns a remote URL must match before ``dw_use`` freezes it:

    >>> dw_default_unicef_allowlist()
    ('^https://raw\\\\.githubusercontent\\\\.com/unicef-drp/', '^https://github\\\\.com/unicef-drp/')

    Add project-specific ones in the profile:

    >>> from cso_toolkit import _state
    >>> _state.configure(dw_url_allowlist=[*dw_default_unicef_allowlist(),
    ...                                    r"^https://yourorg\\.github\\.io/"])
    """
    return (
        r"^https://raw\.githubusercontent\.com/unicef-drp/",
        r"^https://github\.com/unicef-drp/",
    )


# ---------------------------------------------------------------------------
# Path resolution
# ---------------------------------------------------------------------------

def dw_resolve_path(
    path: Optional[Union[str, Path]] = None,
    name: Optional[str] = None,
    sector: Optional[str] = None,
    kind: str = "wrk",
    vintage: Optional[str] = None,
) -> str:
    """Resolve a logical DW path to a filesystem path.

    Two call styles are supported:

    * Path-string — ``dw_resolve_path(path="ed/dw_ed_edu.csv", kind="wrk")``
    * Structured  — ``dw_resolve_path(name="dw_ed_edu.csv", sector="ed", kind="wrk")``

    Parameters
    ----------
    path
        Literal subpath to append to the kind's root.  Mutually exclusive
        with ``name`` / ``sector`` / ``vintage``.
    name
        File basename.  Used together with ``sector`` and optionally
        ``vintage`` to build the subpath.
    sector
        Sector folder name (e.g. ``"ed"``, ``"nt"``).  Only used when
        ``name`` is supplied.
    kind
        One of ``"wrk"``, ``"raw"``, ``"meta"``.
    vintage
        Optional subfolder (e.g. ``"2026-05"``) inserted between
        ``sector`` and ``name``.

    Returns
    -------
    str
        Absolute filesystem path.

    Raises
    ------
    ValueError
        If ``kind`` is not one of ``"wrk"`` / ``"raw"`` / ``"meta"``,
        if the kind's root is not configured (profile not loaded), or
        if neither ``path`` nor ``name`` is supplied.

    Examples
    --------
    >>> from cso_toolkit import _state, dw_resolve_path
    >>> _state.configure(teamsWrkData="/tmp/wrk")
    >>> dw_resolve_path(name="ind.csv", sector="ed", kind="wrk")
    '/tmp/wrk/ed/ind.csv'
    """
    if kind not in _KINDS:
        raise ValueError(
            f"[cso_toolkit.dw_resolve_path] kind must be one of {_KINDS}, "
            f"got {kind!r}.\n"
            f"  Fix: pass kind=\"wrk\" | \"raw\" | \"meta\"."
        )

    root = _dw_root_for(kind)
    if not root:
        global_name = {"wrk": "teamsWrkData",
                       "raw": "teamsRawData",
                       "meta": "dwMetaData"}[kind]
        raise ValueError(
            f"[cso_toolkit.dw_resolve_path] _state.{global_name} is not set.\n"
            f"  This usually means the profile script "
            f"(profile_<repo>.py) has not been imported yet, "
            f"or it didn't call cso_toolkit._state.configure({global_name}=...).\n"
            f"  Fix: import the profile first, or set the global directly:\n"
            f"    from cso_toolkit import _state\n"
            f"    _state.configure({global_name}=\"/path/to/{kind}\")"
        )

    if name is not None:
        parts = [sector or "", vintage or "", name]
        subpath = "/".join(p for p in parts if p)
    elif path is not None:
        subpath = str(path).replace("\\", "/")
    else:
        raise ValueError(
            "[cso_toolkit.dw_resolve_path] Neither `path` nor `name` supplied.\n"
            "  At least one is required to build a filesystem path.\n"
            "  Fix: pass path=\"sector/file.csv\" OR name=\"file.csv\" + sector=\"...\"."
        )

    # Collapse repeated slashes and strip leading slash
    while "//" in subpath:
        subpath = subpath.replace("//", "/")
    subpath = subpath.lstrip("/")
    return str(Path(root) / subpath).replace("\\", "/")


def dw_is_canonical(path: Union[str, Path]) -> bool:
    """Test whether a path lives under a canonical deposit root.

    Checks whether ``path`` is a descendant of any of
    ``teamsWrkDataCanonical``, ``teamsRawDataCanonical``,
    ``teamsFolderCanonical`` or ``dwZDrive`` (the Z: copy of the deposit),
    or lies in the OneDrive-synced Teams library
    (``.../UNICEF/<team> - Documents/060.DW-MASTER/...``).  The same rules
    as R's ``dw_is_canonical()``.

    Parameters
    ----------
    path
        Filesystem path to test (need not exist).

    Returns
    -------
    bool
        ``True`` if ``path`` lies under a canonical root.

    Examples
    --------
    >>> import tempfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state
    >>> root = Path(tempfile.mkdtemp())
    >>> _state.configure(teamsWrkDataCanonical=str(root))

    A file under a canonical root, and one outside every root:

    >>> dw_is_canonical(root / "ed" / "dw_ed_edu.csv")
    True
    >>> dw_is_canonical(Path(tempfile.mkdtemp()) / "scratch.csv")
    False
    """
    path_n = _normalize(path)

    # The OneDrive-synced Teams library (<user>/UNICEF/<team> - Documents/
    # 060.DW-MASTER/...), which a profile may not name as a canonical root
    # (#54: reviewer runs overwrote canonical files through that path).
    # Same rule as R's dw_is_canonical(); checked before the roots, so it
    # holds even when none is set.
    if re.search(r"/UNICEF/[^/]+ - Documents/060\.DW-MASTER/", path_n.replace("\\", "/")):
        return True

    # The Z: drive is an exact copy of the Teams canonical deposit, so a path
    # under dwZDrive is canonical too, as in R: dw_use reads an explicit Z:
    # path in place (no repo-local fallback) and the reviewer write guard
    # covers it. This is classification only: dw_verify_z compares a Teams
    # path with its Z: copy, so for a Z: path it returns "no_z_mirror".
    roots = [
        _state._get("teamsWrkDataCanonical"),
        _state._get("teamsRawDataCanonical"),
        _state._get("teamsFolderCanonical"),
        _state._get("dwZDrive"),
    ]
    roots = [r for r in roots if r]
    if not roots:
        return False
    # Whole folder names only: `/data/wrk-canary` is not under `/data/wrk-can`.
    return any(_rel_form(path_n, _normalize(r)) is not None for r in roots)


# ---------------------------------------------------------------------------
# Z: drive mirror
# ---------------------------------------------------------------------------

def _dw_is_only_on_z(path: Union[str, Path]) -> bool:
    """Whether ``path`` is on Z: and in no root of the deposit.

    The deposit itself can be on a network drive.  Then a path under
    ``dwZDrive`` is also under one of the ``*Canonical`` roots, and a
    producer saves there.
    """
    if not _dw_path_is_under_z(path):
        return False
    pn = _normalize(path)
    roots = (_state._get(g) for g in ("teamsWrkDataCanonical", "teamsRawDataCanonical", "teamsFolderCanonical"))
    return not any(r and _rel_form(pn, _normalize(r)) is not None for r in roots)


def _dw_z_mirror_path(path: Union[str, Path]) -> Optional[str]:
    """Translate a Teams-canonical path to its Z: drive equivalent.

    Returns ``None`` when Z: is not available or ``path`` does not lie
    under canonical.
    """
    if not _state._get("dw_z_available"):
        return None
    teams_canon = _state._get("teamsFolderCanonical")
    z_root = _state._get("dwZDrive")
    if not teams_canon or not z_root:
        return None
    return _swap_root(path, teams_canon, z_root)


def _dw_mirror_to_z(primary_path: Union[str, Path], verbose: bool = True) -> Optional[str]:
    """Carbon-copy a canonical write to the Z: drive (non-blocking)."""
    z_path = _dw_z_mirror_path(primary_path)
    if z_path is None:
        return None
    try:
        Path(z_path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(primary_path, z_path)
        if verbose:
            _log.info("[dw_save] Z: mirror -> %s", z_path)
        return z_path
    except OSError as exc:
        _warn("SAVE_MIRROR_FAILED", "dw_save", path=str(primary_path),
            message=f"Z: mirror FAILED for: {z_path} ({exc!s}). The file in the deposit was written.",
            why="Z: now has an earlier version of the file, or none: the drive is not mapped, or the folder "
                "cannot be written to.",
            fix="check that Z: can be reached, then save again with overwrite=True.")
        return None


# ---------------------------------------------------------------------------
# v0.4.0 mirror helpers (Teams + Z: redundant writes; reviewer-mode guards)
# ---------------------------------------------------------------------------

def _dw_path_is_under_z(path: Union[str, Path]) -> bool:
    """Test whether ``path`` lies under the configured Z: drive root.

    Used by the v0.4.0 reviewer-mode write guard, which forbids reviewer
    sessions from writing under the canonical Teams deposit OR the Z:
    drive mirror (was canonical-only in v0.3.0).
    """
    z_root = _state._get("dwZDrive")
    if not z_root:
        return False
    return _rel_under(path, z_root) is not None


def _dw_teams_mirror_path(primary_path: Union[str, Path]) -> Optional[str]:
    """Translate a repo-local primary path to its Teams-canonical equivalent.

    Walks the ``teamsWrkData -> teamsWrkDataCanonical`` and
    ``teamsRawData -> teamsRawDataCanonical`` prefix maps.  Returns
    ``None`` when none of the configured roots match (e.g. the primary
    path already lies under canonical, or it lies entirely outside any
    configured Teams root — typical of an ad-hoc / sandbox write).

    The R sibling helper is ``.dw_teams_mirror_path`` in ``dw_io.R``.
    """
    pn = _normalize(primary_path)
    pairs = [
        (_state._get("teamsWrkData"), _state._get("teamsWrkDataCanonical")),
        (_state._get("teamsRawData"), _state._get("teamsRawDataCanonical")),
    ]
    for src, dst in pairs:
        if not (src and dst):
            continue
        if _rel_under(src, dst) == "":
            continue
        out = _swap_root(pn, src, dst)
        if out is not None:
            return out
    return None


def _dw_canonical_to_sandbox(path: Union[str, Path]) -> str:
    """Map a canonical-rooted path back to its sandbox equivalent.

    The inverse of :func:`_dw_remote_mirrors`.  If ``path`` lies under a
    ``*Canonical`` root (``teamsRawDataCanonical`` /
    ``teamsWrkDataCanonical`` / ``teamsFolderCanonical``), returns the
    same relative path under the matching local root (``teamsRawData`` /
    ``teamsWrkData`` / ``teamsFolder``), which in reviewer mode is the
    sandbox.  Otherwise returns the normalised input unchanged.

    Needed by :func:`dw_stage`: a sector conductor may legitimately pass
    a canonical-rooted input; without this mapping the sidecar would land
    next to the Teams source.  Mirrors R's ``.dw_canonical_to_sandbox``.
    """
    pn = _normalize(path)
    pairs = [
        (_state._get("teamsRawDataCanonical"), _state._get("teamsRawData")),
        (_state._get("teamsWrkDataCanonical"), _state._get("teamsWrkData")),
        (_state._get("teamsFolderCanonical"), _state._get("teamsFolder")),
    ]
    for canon, local in pairs:
        if not (canon and local):
            continue
        if _rel_under(canon, local) == "":
            continue  # not redirected (e.g. producer mode); nothing to map
        out = _swap_root(pn, canon, local)
        if out is not None:
            return out
    return pn


def _dw_remote_mirrors(primary_path: Union[str, Path]) -> dict:
    """Derive the Teams-canonical and Z: drive paths for a primary write.

    Returns
    -------
    dict
        Keys ``"teams"`` and ``"z"``.  Each is a ``str`` filesystem path
        or ``None`` when the corresponding mirror is not available /
        configured.  In the canonical case (``primary_path`` is already
        under canonical), ``"teams"`` is the primary itself so the
        producer logic still writes Z: from it.
    """
    pn = _normalize(primary_path)
    if dw_is_canonical(pn):
        # primary IS canonical — Z: derived from primary, Teams = primary
        z = _dw_z_mirror_path(pn) if _state._get("dw_z_available") else None
        return {"teams": pn, "z": z}
    teams = _dw_teams_mirror_path(pn)
    z = None
    if teams is not None and _state._get("dw_z_available"):
        z = _dw_z_mirror_path(teams)
    return {"teams": teams, "z": z}


def _dw_mirror_to_teams(primary_path: Union[str, Path],
                        teams_path: str,
                        verbose: bool = True) -> Optional[str]:
    """Carbon-copy a producer write from its primary path to Teams canonical.

    Non-blocking: emits an envelope-shaped warning on failure but does
    NOT abort the calling :func:`dw_save`.  Mirrors the R helper
    ``.dw_mirror_to_teams``.
    """
    if teams_path == _normalize(primary_path):
        # primary already IS the Teams write — nothing to mirror
        return teams_path
    try:
        Path(teams_path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(primary_path, teams_path)
        if verbose:
            _log.info("[dw_save] Teams mirror -> %s", teams_path)
        return teams_path
    except OSError as exc:
        _warn("SAVE_MIRROR_FAILED", "dw_save", path=str(primary_path),
            message=f"Teams mirror FAILED for: {teams_path} ({exc!s}). The file itself was written.",
            why="the deposit now has an earlier version of the file, or none: the folder cannot be written to, "
                "or Teams is not in sync.",
            fix="check that the Teams folder can be reached, then save again with overwrite=True.")
        return None


def dw_verify_z(path: Union[str, Path], compare: str = "size") -> dict:
    """Verify a canonical Teams file matches its Z: drive mirror.

    Non-blocking: callers act on the returned ``status`` rather than
    seeing an immediate exception.

    Parameters
    ----------
    path
        Path to a file under ``teamsFolderCanonical``.
    compare
        ``"size"`` (default, fast) or ``"sha256"`` (deep).

    Returns
    -------
    dict
        Keys ``status`` plus supporting fields.  ``status`` is one of:
        ``"no_z_mirror"``, ``"z_missing"``, ``"match_size"``,
        ``"size_mismatch"``, ``"match_sha256"``, ``"sha256_mismatch"``,
        ``"verify_unavailable"``.  A provenance record
        (``.provenance.json``) that differs only by the block ``z_copy``, the
        mark of a copy that a review added to Z:, matches, and so does an
        Excel workbook with the same content.

    Raises
    ------
    ValueError
        If ``compare`` is not ``"size"`` or ``"sha256"``.

    Examples
    --------
    A Teams file and its Z: copy, both made here in a temporary folder:

    >>> import tempfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state
    >>> root = Path(tempfile.mkdtemp())
    >>> for side in ("teams", "z"):
    ...     _ = (root / side).mkdir()
    ...     _ = (root / side / "dw_ed_edu.csv").write_text("REF_AREA,OBS_VALUE\\nAAA,1\\n")
    >>> _state.configure(teamsFolderCanonical=str(root / "teams"), dwZDrive=str(root / "z"),
    ...                  dw_z_available=True)
    >>> dw_verify_z(root / "teams" / "dw_ed_edu.csv")["status"]
    'match_size'
    >>> dw_verify_z(root / "teams" / "dw_ed_edu.csv", compare="sha256")["status"]
    'match_sha256'
    """
    if compare not in ("size", "sha256"):
        raise ValueError(
            f"[cso_toolkit.dw_verify_z] compare must be 'size' or 'sha256', "
            f"got {compare!r}.\n"
            "  Fix: pass compare=\"size\" (fast, default) or "
            "compare=\"sha256\" (deep, requires the file to be read)."
        )

    z_path = _dw_z_mirror_path(path)
    if z_path is None:
        return {"status": "no_z_mirror", "path": str(path), "z_path": None}
    if not Path(z_path).exists():
        return {"status": "z_missing", "path": str(path), "z_path": z_path}

    if compare == "size":
        ps = Path(path).stat().st_size
        zs = Path(z_path).stat().st_size
        return {
            "status": "match_size" if ps == zs or _same_record(path, z_path) else "size_mismatch",
            "path": str(path), "z_path": z_path,
            "primary_size": ps, "z_size": zs,
        }
    # sha256
    psha = _sha256_file(path)
    zsha = _sha256_file(z_path)
    return {
        "status": "match_sha256" if psha == zsha or _same_record(path, z_path) else "sha256_mismatch",
        "path": str(path), "z_path": z_path,
        "primary_sha": psha, "z_sha": zsha,
    }


# ---------------------------------------------------------------------------
# isid uniqueness check
# ---------------------------------------------------------------------------

def dw_isid(
    df: pd.DataFrame,
    keys: Sequence[str],
    where: str = "<unknown>",
) -> bool:
    """Stata-style uniqueness check on a key tuple.

    Raises ``ValueError`` if ``df`` has duplicate rows on the supplied
    key columns.  Inspired by Stata's ``isid`` and World Bank's
    ``edukit_save``.

    Parameters
    ----------
    df
        Data frame to check.
    keys
        Column names that should uniquely identify rows.
    where
        Context label included in the error message (typically the
        resolved output path).

    Returns
    -------
    bool
        ``True`` when the check passes.  Raises on duplicates.

    Raises
    ------
    ValueError
        When one or more ``keys`` are missing from ``df.columns``, or when
        any ``(keys)`` tuple appears more than once.  The error message
        includes a sample of up to five duplicate rows.

    Examples
    --------
    >>> import pandas as pd
    >>> from cso_toolkit import dw_isid
    >>> df = pd.DataFrame({"REF_AREA": ["AGO", "BFA"], "value": [1, 2]})
    >>> dw_isid(df, keys=["REF_AREA"])
    True
    """
    missing = [k for k in keys if k not in df.columns]
    if missing:
        present = ", ".join(df.columns[:10]) + ("..." if len(df.columns) > 10 else "")
        raise ValueError(
            f"[cso_toolkit.dw_isid] ({where}) keys not in data: "
            f"{', '.join(missing)}.\n"
            f"  Data columns are: {present}\n"
            "  Fix: check spelling / casing on the key columns, or drop "
            "non-existent keys from your isid= argument."
        )
    if len(df) == 0:
        return True
    dups = df[df.duplicated(subset=list(keys), keep=False)]
    if len(dups) > 0:
        sample = dups.sort_values(list(keys)).head(5).to_string()
        raise _stop("KEYS_NOT_UNIQUE", ValueError,
            f"[cso_toolkit.dw_isid] ({where}) {len(dups)} duplicate row(s) "
            f"on key ({', '.join(keys)}).\n"
            f"  First duplicates:\n{sample}\n"
            "  Fix: deduplicate before saving "
            "(`df = df.drop_duplicates(subset=keys)`) "
            "or extend the key set so the rows become unique."
        )
    return True


# ---------------------------------------------------------------------------
# dw_save — uniform write
# ---------------------------------------------------------------------------

def _csv_number(v: float) -> str:
    """A number as the text a CSV holds.

    One rule in Python, R (``.dw_csv_numbers()``) and Stata
    (``_dw_csv_write``), so the same data gives the same bytes: up to 15
    significant digits, no decimal point after a whole number, and an exponent
    only from 1e15 up and below 0.00001. pandas alone writes 2 as ``2.0``.
    """
    if 1e-5 <= abs(v) < 1e-4:
        return f"{v:.19f}".rstrip("0")
    return f"{v + 0.0:.15g}"                # + 0.0: no minus before a zero


def _write_csv(x: pd.DataFrame, path: str, sep: str = ",",
               na: str = "", compress: bool = False, **kwargs: Any) -> None:
    """CSV/TSV/TXT writer (pandas wrapper).  Defaults match the R helper.

    Lines end with LF on every system, so the same data gives the same bytes,
    and the same sha256, on Windows, macOS and Linux (pandas' own default is
    ``os.linesep``, CR LF on Windows). A caller's ``lineterminator`` wins.

    Gzipped output is written through ``gzip.GzipFile`` with ``mtime=0`` and
    no file name, so its header holds neither the save time nor the name of
    the temporary file, and two saves of the same table give the same .gz
    bytes and the same sha256, as R's ``fwrite`` does. (pandas'
    ``compression="gzip"`` records both.)
    """
    kwargs.setdefault("lineterminator", "\n")
    # A caller's own settings for numbers or quotes go to pandas as they are.
    if not {"float_format", "quoting", "decimal"} & set(kwargs):
        kwargs["float_format"] = _csv_number
        short = [i for i, t in enumerate(x.dtypes) if str(t).lower() == "float32"]
        if short:                           # 2.1 in 7 digits, not 2.09999990463257
            x = x.copy()
            for i in short:
                x.isetitem(i, x.iloc[:, i].astype(object).map(
                    lambda v: float(f"{v:.7g}"), na_action="ignore").astype("float64"))
    if not compress:
        x.to_csv(path, sep=sep, na_rep=na, index=False, **kwargs)
        return
    # The wrapper owns the encoder, so a caller's encoding= and errors= go
    # to it, as pandas' own writer would apply them.
    encoding = kwargs.pop("encoding", None) or "utf-8"
    errors = kwargs.pop("errors", None) or "strict"
    with open(path, "wb") as raw, \
            gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as gz, \
            io.TextIOWrapper(gz, encoding=encoding, errors=errors, newline="") as text:
        x.to_csv(text, sep=sep, na_rep=na, index=False, **kwargs)


def _write_xlsx(x: Any, path: str, sheet: str = "Sheet1", **kwargs: Any) -> None:
    """XLSX writer.  Handles single data frame, named-dict-of-frames, or
    a pre-built ``openpyxl.Workbook`` instance.

    pandas gets an open file: it refuses a path that does not end in .xlsx,
    and dw_save writes to a temporary name first."""
    try:
        from openpyxl import Workbook as _OpenpyxlWorkbook
    except ImportError as exc:  # pragma: no cover
        raise ImportError(
            "[cso_toolkit.dw_save] Writing .xlsx requires the 'openpyxl' "
            "package, which is not installed.\n"
            "  Fix: `pip install openpyxl`."
        ) from exc

    if isinstance(x, _OpenpyxlWorkbook):
        x.save(path)
        return
    if isinstance(x, dict) and all(isinstance(v, pd.DataFrame) for v in x.values()):
        with open(path, "wb") as fh, pd.ExcelWriter(fh, engine="openpyxl") as writer:
            for nm, df in x.items():
                df.to_excel(writer, sheet_name=str(nm)[:31], index=False, **kwargs)
        return
    if isinstance(x, pd.DataFrame):
        with open(path, "wb") as fh, pd.ExcelWriter(fh, engine="openpyxl") as writer:
            x.to_excel(writer, sheet_name=sheet, index=False, **kwargs)
        return
    raise TypeError(
        f"[cso_toolkit.dw_save] (.xlsx) Got `x` of type {type(x).__name__!r}, "
        "but .xlsx accepts only:\n"
        "  - a pandas.DataFrame (single sheet)\n"
        "  - a dict mapping sheet name -> DataFrame (multi sheet)\n"
        "  - an openpyxl.Workbook (pre-built workbook)\n"
        "  Fix: convert `x` to one of the above before calling dw_save."
    )


def _write_dta(x: pd.DataFrame, path: str, **kwargs: Any) -> None:
    """Stata .dta writer (pandas wrapper)."""
    x.to_stata(path, write_index=False, **kwargs)


def _write_parquet(x: pd.DataFrame, path: str, **kwargs: Any) -> None:
    """Parquet writer (pyarrow via pandas)."""
    x.to_parquet(path, index=False, **kwargs)


def _write_json(x: Any, path: str, **kwargs: Any) -> None:
    """JSON writer.  Pretty-prints; falls back to ``str()`` for non-JSON-able values."""
    if isinstance(x, pd.DataFrame):
        x.to_json(path, orient="records", indent=2, **kwargs)
        return
    with open(path, "w", encoding="utf-8") as f:
        json.dump(x, f, indent=2, default=str, **kwargs)


def _write_yaml(x: Any, path: str, **kwargs: Any) -> None:
    """YAML writer (PyYAML)."""
    try:
        import yaml
    except ImportError as exc:  # pragma: no cover
        raise ImportError(
            "[cso_toolkit.dw_save] Writing .yaml requires the 'PyYAML' "
            "package, which is not installed.\n"
            "  Fix: `pip install PyYAML`."
        ) from exc
    with open(path, "w", encoding="utf-8") as f:
        yaml.safe_dump(x, f, sort_keys=False, **kwargs)


def _write_pickle(x: Any, path: str, **kwargs: Any) -> None:
    """Pickle writer.  Python's analogue to R's ``saveRDS``."""
    import pickle
    with open(path, "wb") as f:
        pickle.dump(x, f, **kwargs)


def _json_ready(x: Any) -> Any:
    """Metadata as JSON: a DataFrame becomes an array of records (as R's
    jsonlite writes a data frame), so an input manifest from
    ``dw_fetch_inputs()`` lands in the sidecar as rows, not as its printed
    form (#152); numpy scalars become Python numbers."""
    if isinstance(x, pd.DataFrame):
        return [{k: _json_ready(v) for k, v in r.items()} for r in x.to_dict("records")]
    if isinstance(x, pd.Series):
        return [_json_ready(v) for v in x.tolist()]
    if isinstance(x, Mapping):
        return {k: _json_ready(v) for k, v in x.items()}
    if isinstance(x, (list, tuple)):
        return [_json_ready(v) for v in x]
    if isinstance(x, np.ndarray) and x.ndim or isinstance(x, (pd.Index, pd.api.extensions.ExtensionArray)):
        return [_json_ready(v) for v in x.tolist()]
    if hasattr(x, "item") and callable(getattr(x, "item")) and type(x).__module__ == "numpy":
        return x.item()
    try:
        if pd.isna(x):
            return None
    except (TypeError, ValueError):
        pass
    return x


class _FrozenText:
    """The text of a frozen fetch, for :func:`dw_save` to keep as it was sent
    (dw_api.py)."""

    def __init__(self, text: str) -> None:
        self.text = text

    def write(self, path: str) -> None:
        Path(path).write_bytes(self.text.encode("utf-8"))


def _git_would_track(path: str) -> bool:
    """Whether Git would track a file: it does already, or no rule ignores it.

    ``False`` also outside a repository and when git does not answer.
    """
    return _git_ignored(path) is False


def _git_ignored(path: str) -> Optional[bool]:
    """Whether a rule leaves a file out of Git.  ``False`` also for a file Git
    tracks already; ``None`` outside a repository and when git does not answer."""
    import subprocess

    from .dw_project import _git_timeout
    folder = Path(path).parent
    while not folder.is_dir() and folder != folder.parent:
        folder = folder.parent
    try:
        r = subprocess.run(["git", "-C", str(folder), "check-ignore", "-q", path], stdin=subprocess.DEVNULL,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=_git_timeout())
    except (OSError, subprocess.SubprocessError):
        return None
    return {0: True, 1: False}.get(r.returncode)


def _git_ignores_all(paths: Sequence[str]) -> bool:
    """Whether a rule ignores every one of these files, asked in one call."""
    import subprocess

    from .dw_project import _git_timeout
    folder = Path(paths[0]).parent
    while not folder.is_dir() and folder != folder.parent:
        folder = folder.parent
    try:
        r = subprocess.run(["git", "-C", str(folder), "check-ignore", "--stdin", "-z"], input="\0".join(paths).encode("utf-8"),
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=_git_timeout())
    except (OSError, subprocess.SubprocessError):
        return False
    return r.returncode == 0 and r.stdout.count(b"\0") == len(paths)


def _save_at(path: str, original: Optional[str] = None, takeover: bool = False,
             compare: bool = True) -> Optional[Dict[str, Any]]:
    """Where a producer's save goes in a project that sets ``places``, and
    whether it may.

    Compares what this clone last had with the deposit, so that a colleague's
    file is never replaced without ``takeover``.  Nothing is written here.
    ``None``: no ``places``, or not one of its files; the save goes on as
    without it.  Else :func:`cso_toolkit.dw_project._where`'s answer with
    ``path`` (the original), ``deposit`` (the shared file it was compared
    with), ``teams_copy`` and ``z_copy`` (``None``: none), ``pending`` (the
    block ``places`` while the copies are being made) and ``overrode`` (what
    a takeover passed).

    ``compare=False`` is for the downloads, which compare the content of every
    place themselves and replace nothing without ``overwrite``.
    """
    from .dw_project import _base_decide, _base_get, _base_key, _where
    if original not in (None, "teams", "z") and (compare or original != "repo"):
        raise ValueError('[cso_toolkit.dw_save] `original` must be "teams" or "z".\n'
                         "  Fix: leave it out to use the folder's home in cso_project.yml.")
    at = _where(path, original)
    if at is None:
        if original is None:
            return None
        raise ValueError(f"[cso_toolkit.dw_save] `original` is for a file of the raw or the working data, and {path} is neither.\n"
                         "  Fix: drop `original`, or save under teamsRawData or teamsWrkData.")
    z_root = _str1(_state._get("dwZDrive") and str(_state._get("dwZDrive")))
    canon = _state._get("teamsRawDataCanonical" if at["name"].startswith("raw/") else "teamsWrkDataCanonical")
    on_z = at["home"] == "z"
    z_here = at["z"] is not None and z_root is not None and os.path.isdir(z_root)
    teams_here = at["teams"] is not None and os.path.isdir(str(canon))
    at["path"] = at[at["home"]]
    at["deposit"] = at["z"] if on_z else at["teams"]
    if not (teams_here and (not on_z or z_here)):
        what, why, fix = (
            ("Z:", "the original of this file is kept on Z:", "connect Z:") if teams_here else
            ("The Teams folder", "nobody can tell whether a colleague has changed the file there, and it would have no copy",
             "check that the Teams folder is synchronised on this computer and that the profile points to it"))
        raise _stop("SAVE_PLACE_NOT_REACHED", OSError,
            f"[cso_toolkit.dw_save] {what} cannot be reached, so {at['name']} was not saved.\n"
            f"  Why: {why}.\n  Fix: {fix}, load the profile again, and save again.", path=at["path"])
    if at["home"] == "repo":
        _save_not_in_git(at["repo"])
    do = _base_decide(_base_get(at["root"], at["name"]), _base_key(at["repo"]) if at["home"] == "repo" else "",
                      _base_key(at["deposit"]))["save"] if compare else "save"
    at["overrode"] = []
    if do != "save":
        there = os.path.exists(at["deposit"])
        rec = (_record_of(at["deposit"]) if there else None) or {}
        by, when = _str1(rec.get("user")), _str1(rec.get("written_at"))
        who = f" The deposit's file was saved by {by}{f' at {when}' if when else ''}." if by else ""
        why = {"stop_unread": "the deposit has a file with this name, and it was never read or saved from here",
               "stop_theirs": "the deposit's file has changed since it was last read or saved here" if there else
                              "somebody has deleted the deposit's file since it was last read or saved here",
               "stop_both": "the file here and the deposit's file have both changed since they were last the same"}[do]
        if not takeover:
            raise _stop("FILE_DIFFERS", PermissionError,
                f"[cso_toolkit.dw_save] {at['name']} was not saved: it would replace a file that this copy of the repository has not read.\n"
                f"  Why: {why}.{who}\n"
                "  Fix: read it first with dw_use(), which brings the deposit's file here, and run the step again; or, if you "
                "have checked it and mean to replace it, pass `takeover=True`, which the record keeps.", path=at["deposit"])
        at["overrode"] = {"stop_unread": ["never_read"], "stop_theirs": ["deposit_changed"],
                          "stop_both": ["deposit_changed", "local_changed"]}[do]
    at["teams_copy"] = None if at["home"] == "teams" else at["teams"]
    at["z_copy"] = at["z"] if z_here and not on_z else None
    at["pending"] = {
        "repo": "original" if at["home"] == "repo" else "manifest only",
        "teams": "original" if at["home"] == "teams" else "pending",
        "z": "original" if on_z else "pending" if z_here else "not connected" if z_root else "not used"}
    return at


def _save_not_in_git(path: str, more: Sequence[str] = ()) -> None:
    """Stop when Git would track a file that a producer saves in the repository.

    ``more``: other files of the same folder, as those of a zip, in one question."""
    if more and _git_ignores_all([path, *more]):
        return
    path = next((p for p in (path, *more) if _git_would_track(p)), "")
    if path:
        raise _stop("SAVE_FILE_IN_GIT", PermissionError,
            f"[cso_toolkit.dw_save] Git would track {path}, so it was not saved.\n"
            "  Why: the project keeps this folder's data out of Git; only the record of each file is committed.\n"
            "  Fix: add the folder to .gitignore (templates/gitignore has the lines), and take the file out of Git "
            "if it is there already: git rm --cached.", path=path)


def _record_stands(sidecar: str, new: Mapping[str, Any]) -> bool:
    """Whether the record that is there says the same as a new one would.

    The file's SHA-256, its keys, vintage and metadata are the same, and the
    copies were made.  Then it stays as it is, so that a run that changes
    nothing leaves nothing to commit.
    """
    try:
        old = json.loads(Path(sidecar).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return False
    if not isinstance(old, dict) or _made_by_read(old) or not _str1(old.get("sha256")):
        return False
    if any(old.get(k) != new.get(k) for k in ("path", "format", "sha256", "isid", "vintage", "metadata", "schema")):
        return False
    had, want = old.get("places"), new["places"]
    return isinstance(had, dict) and list(had) == list(want) and all(
        had[k] == want[k] or (want[k] in ("pending", "not connected") and had[k] == "copy") for k in want)


def _record_places(sidecar: str, places: Mapping[str, str]) -> None:
    """Write what became of the copies into a record, and leave every other byte."""
    old = Path(sidecar).read_bytes()
    new = _text_places(old, places)
    if new != old:
        Path(sidecar).write_bytes(new)


def _text_places(record: bytes, places: Mapping[str, str]) -> bytes:
    """The bytes of a record, with another block ``places``."""
    block = ('"places": {\n    "repo": "%s",\n    "teams": "%s",\n    "z": "%s"\n  }'
             % (places["repo"], places["teams"], places["z"])).encode("ascii")
    return re.sub(rb'"places": \{[^}]*\}', lambda _: block, record, count=1)


def _places_made(at: Mapping[str, Any], made: Iterable[str], had: Any = None) -> Dict[str, str]:
    """The block ``places`` of a download, once its copies were made.

    ``made`` has those of ``"teams"`` and ``"z"`` that were.  ``had`` is the
    block in the record of the same file: a copy on Z: that was made before
    is still there when Z: is not connected."""
    done = set(made)
    was_there = isinstance(had, dict) and had.get("z") == "copy"
    return {k: ("copy" if k in done else "failed") if v == "pending" else
            "copy" if v == "not connected" and was_there else v for k, v in at["pending"].items()}


def _places_say(at: Mapping[str, Any], places: Mapping[str, str], fn: str, what: str) -> None:
    """What to say about the copies of a download.

    Teams must have the file, as for :func:`dw_save`: without it the call
    stops, after the records say so.
    """
    if places["teams"] == "failed":
        raise _stop("SAVE_COPY_FAILED", OSError,
            f"[cso_toolkit.{fn}] {what} was saved, but its copy on Teams could not be made: {at['teams']}\n"
            "  Why: colleagues and reviewers read the file there, and would get the earlier one or none.\n"
            "  Fix: check that the Teams folder can be written to and that the file is not open, then call again.", path=at["path"])
    if places["z"] == "not connected":
        _warn("SAVE_NO_Z_COPY", fn, path=at["path"],
            message=f"Z: is not connected, so {what} was saved without its copy there.",
            why="Z: now has an earlier version of the file, or none, and dw_publish() does not accept a file that Z: lacks.",
            fix="connect Z: and load the profile again, then call again; with overwrite=True, if Z: has an earlier version.")


def _put_copy(path: str, to: str, sha: str, has_rec: bool, rec: Optional[str] = None) -> bool:
    """Copy a file and its record to another place, and check the copy.

    The copy is made and checked under another name; then the record, then the
    file's own name.  If that fails, the record that was there is put back.
    ``sha`` is the SHA-256 the copy must have, and ``has_rec`` says whether the
    record goes with it: ``rec``, or the one beside the file.  ``False``:
    everything is as it was.
    """
    ext = ".provenance.json"
    tmp, to_rec = Path(f"{to}.tmp"), Path(to + ext)
    before, wrote = None, False
    try:
        Path(to).parent.mkdir(parents=True, exist_ok=True)
        before = to_rec.read_bytes() if to_rec.exists() else None
        shutil.copy2(path, tmp)
        if _sha256_file(tmp) != sha:
            raise OSError("the copy is not the same as the original")
        if has_rec:
            wrote = True
            shutil.copy2(rec or path + ext, to_rec)
        tmp.replace(to)
        return True
    except OSError as exc:
        _log.debug("[places] copy to %s failed: %s", to, exc)
        with contextlib.suppress(OSError):
            tmp.unlink(missing_ok=True)
            if wrote:
                to_rec.unlink(missing_ok=True) if before is None else to_rec.write_bytes(before)
        return False


def _save_copies(at: Mapping[str, Any]) -> Dict[str, str]:
    """Make the copies of a saved original, check them, and finish the records.

    In each place the copy is compared with the original by SHA-256 before it
    takes the file's name, and the record goes before it.  A failed copy on
    Teams stops, with the original kept and the base as it was; one on Z:
    warns.  ``at`` is :func:`_save_at`'s answer.
    """
    from .dw_project import _base_key, _base_set
    ext, path = ".provenance.json", at["path"]
    rec = path + ext
    has_rec = os.path.exists(rec)
    sha = _sha256_file(path)
    places = dict(at["pending"])
    if has_rec and places["z"] == "not connected":
        old = (_record_of(path) or {}).get("places")
        if isinstance(old, dict) and old.get("z") == "copy":
            places["z"] = "copy"

    def finish() -> None:
        if not has_rec:
            return
        _record_places(rec, places)
        to = [at["repo"]] if at["home"] != "repo" else []
        to += [at["teams"]] if places["teams"] == "copy" else []
        to += [at["z"]] if places["z"] == "copy" and at["z_copy"] is not None else []
        for f in to:
            try:
                Path(f).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(rec, f + ext)
            except OSError:
                _warn("SAVE_RECORD_INCOMPLETE", "dw_save", path=path,
                    message=f"The record could not be written: {f + ext}. The file itself was saved.",
                    why="the folder cannot be written to, or the record is open in another program.",
                    fix="check the folder, then save again with overwrite=True.")

    if at["teams_copy"] is not None:
        ok = _put_copy(path, at["teams_copy"], sha, has_rec)
        places["teams"] = "copy" if ok else "failed"
        if not ok:
            finish()
            raise _stop("SAVE_COPY_FAILED", OSError,
                f"[cso_toolkit.dw_save] {path} was saved, but its copy on Teams could not be made or is not the same: {at['teams_copy']}\n"
                "  Why: colleagues and reviewers read the file there, and would get the earlier one or none.\n"
                "  Fix: check that the Teams folder can be written to and that the file is not open, then save again with "
                "overwrite=True.", path=path)
        _log.info("[dw_save] Teams copy -> %s", at["teams_copy"])
    if at["z_copy"] is not None:
        ok = _put_copy(path, at["z_copy"], sha, has_rec)
        places["z"] = "copy" if ok else "failed"
        if ok:
            _log.info("[dw_save] Z: copy -> %s", at["z_copy"])
        else:
            _warn("SAVE_MIRROR_FAILED", "dw_save", path=path,
                message=f"The copy on Z: could not be made, or is not the same: {at['z_copy']}. The file itself was saved.",
                why="Z: now has an earlier version of the file, or none: the drive is not mapped, or the folder cannot be written to.",
                fix="check that Z: can be reached, then save again with overwrite=True.")
    elif at["pending"]["z"] == "not connected":
        _warn("SAVE_NO_Z_COPY", "dw_save", path=path,
            message=f"Z: is not connected, so {Path(path).name} was saved without its copy there.",
            why="Z: now has an earlier version of the file, or none, and dw_publish() does not accept a file that Z: lacks.",
            fix="connect Z: and load the profile again, then save the file again with overwrite=True (and force=True in a script).")
    finish()
    _base_set(at["root"], at["name"], _base_key(path))
    return places


def _commit(tmp_path: str, path: str, record: Optional[Callable[[], Optional[str]]] = None) -> Optional[str]:
    """Write a file's record, then give the file its final name.

    The record goes first, so that a write cut short never leaves a file
    without one (#607): what is left is a file that does not match its
    record, which every check reports.  If the file cannot take its name, the
    record that was there before is put back.  Returns what ``record()``
    returned.
    """
    sidecar = Path(f"{path}.provenance.json")
    had, before = record is not None and sidecar.exists(), None
    if had:
        try:
            before = sidecar.read_bytes()
        except OSError:   # something is there that cannot be read: leave it
            pass

    def undo() -> None:
        Path(tmp_path).unlink(missing_ok=True)
        if before is not None:
            sidecar.write_bytes(before)
        elif record is not None and not had:
            sidecar.unlink(missing_ok=True)

    try:
        sha = record() if record is not None else None
    except Exception:
        undo()
        raise
    try:
        Path(tmp_path).replace(path)
    except OSError as exc:
        undo()
        raise OSError(
            f"[cso_toolkit.dw_save] Atomic rename {tmp_path} -> {path} failed.\n"
            f"  Underlying error: {exc.strerror or exc}\n"
            "  Fix: make sure the destination is not open in another "
            "process (Excel locks .xlsx files), then retry."
        ) from exc
    return sha


def _write_provenance(
    path: str, x: Any, fmt: str,
    vintage: Optional[str], metadata: Optional[Mapping[str, Any]],
    isid: Optional[Sequence[str]],
    lineage: Optional[Mapping[str, Any]] = None,
    file: Optional[str] = None,
    at: Optional[Mapping[str, Any]] = None,
) -> Optional[str]:
    """Emit a ``.provenance.json`` sidecar for a saved file.

    ``path`` is the file's final path; ``file`` the one to hash, when the
    file is still a temporary one about to take that name.

    ``lineage`` carries the multi-producer fields from
    :func:`cso_toolkit.dw_project._collab_preflight`; ``None`` (single-producer)
    adds nothing, so the key set is unchanged.

    ``at`` is :func:`_save_at`'s answer in a project that sets ``places``:
    the record then has the file's project name, the block ``places`` and LF
    line ends, since Git keeps it, and stays as it is when it already says
    the same.
    """
    schema: dict = {}
    if isinstance(x, pd.DataFrame):
        schema = {"rows": int(len(x)), "cols": int(len(x.columns)),
                  "columns": list(x.columns)}
    sha = _sha256_file(file or path)
    prov = {
        "path": path if at is None else at["name"],
        "format": fmt,
        "written_at": _now_iso(),
        "user": _current_user(),
        "dw_mode": _state._get("dw_mode"),
        "written_with": _written_with(),
        "vintage": vintage,
        "sha256": sha,
        # An Excel file only: SharePoint changes its bytes on upload (issue 679).
        **({"content_sha256": _content_sha256(file or path)} if _is_workbook(path) else {}),
        **({} if at is None else {"places": dict(at["pending"])}),
        "isid": list(isid) if isid else None,
        "schema": schema,
    }
    if lineage:
        prov.update(lineage)
    if metadata is not None:
        prov["metadata"] = _json_ready(dict(metadata))
    # Wrap the sidecar write so a non-JSON-serialisable metadata value
    # (rare but possible — e.g. a numpy scalar or custom class) emits a
    # warning rather than rolling back the primary file write.  Sidecar
    # is metadata; the asset is what matters.  Backported from
    # DW-Production; see B3 in docs/dw-production-alignment-2026-05-25.md.
    sidecar = f"{path}.provenance.json"
    try:
        if at is None:
            with open(sidecar, "w", encoding="utf-8") as f:
                json.dump(prov, f, indent=2, default=str)
        else:
            text = json.dumps(prov, indent=2, default=str)
            if at["overrode"] or not _record_stands(sidecar, json.loads(text)):
                Path(sidecar).write_bytes((text + "\n").encode("utf-8"))
    except (TypeError, OSError) as exc:
        _warn("SAVE_RECORD_INCOMPLETE", "dw_save", path=str(path),
            message=f"Provenance sidecar write failed for {path}: {exc}. The file itself was written.",
            why="a value in `metadata` that JSON cannot hold, or a folder that cannot be written to.",
            fix="give `metadata` numbers, text, dates as text, or lists and dicts of them; then save again "
                "with overwrite=True.")
    # The hash, for the reviewer's check (dw_review.py).
    return sha


def dw_save(
    x: Any,
    path: Optional[Union[str, Path]] = None,
    *,
    name: Optional[str] = None,
    sector: Optional[str] = None,
    kind: str = "wrk",
    isid: Optional[Sequence[str]] = None,
    metadata: Optional[Mapping[str, Any]] = None,
    compress: bool = False,
    overwrite: Optional[bool] = None,
    force: bool = False,
    provenance: bool = True,
    vintage: Optional[str] = None,
    allow_canonical_write: bool = False,
    takeover: bool = False,
    original: Optional[str] = None,
    review: bool = True,
    fill_z: Optional[str] = None,
    **kwargs: Any,
) -> str:
    """Save an object to disk, dispatching on the file extension.

    Supported extensions:

    ===========================  =======================================
    Extension                    Writer
    ===========================  =======================================
    ``.csv`` / ``.tsv`` / ``.txt``  ``pandas.DataFrame.to_csv``
    ``.csv.gz`` / ``.tsv.gz``       ``to_csv`` into ``gzip.GzipFile(mtime=0)``
    ``.xlsx``                       ``openpyxl`` (DF or dict of DFs)
    ``.pkl`` / ``.pickle``          ``pickle.dump``
    ``.dta``                        ``pandas.DataFrame.to_stata``
    ``.parquet``                    ``pandas.DataFrame.to_parquet``
    ``.json``                       ``json.dump`` (pretty)
    ``.yml`` / ``.yaml``            ``yaml.safe_dump``
    ===========================  =======================================

    Path resolution — pick one:

    * ``path=...`` — used as-is (absolute or relative).
    * ``name=...`` + ``sector`` / ``kind`` / ``vintage`` — resolved via
      :func:`dw_resolve_path`.

    Mode contract (v0.4.0): enforced at call site.

    * **Reviewer mode** — writes resolving to canonical Teams paths OR
      Z: drive paths raise ``PermissionError`` unless
      ``allow_canonical_write=True`` (Database Manager bootstrap).
    * **Producer mode** — the file must have a place in the deposit
      (Teams) or on Z:; otherwise :func:`dw_save` hard-stops.  Every
      successful write fans out to BOTH mirrors when both are available.
      When the profile says that Z: is not connected (``dw_z_available``
      is ``False``), the save stands and warns (``SAVE_NO_Z_COPY``).  A
      path on Z: itself stops (``WRITE_NOT_ALLOWED``) unless
      ``allow_canonical_write=True``: Z: is the copy of the deposit.

    Overwrite gate: ``overwrite=None`` (the default) means ``True`` in
    reviewer mode for a sandbox target, where re-running a write is safe,
    and ``False`` otherwise (a canonical or Z: target too, even with
    ``allow_canonical_write=True``), as in R.  When the gate is on, the check
    examines every destination that will be written (primary, Teams
    mirror, Z: mirror) — :func:`dw_save` raises ``FileExistsError`` if
    ANY of them exists.  Pass ``overwrite=True`` to replace; in producer
    mode a script also passes ``force=True``, because an existing deposit is
    replaced only after a yes at the prompt or with ``force``.

    Quality contract: ``isid=("col1", "col2", ...)`` runs :func:`dw_isid`
    before writing.

    Provenance sidecar: ``provenance=True`` writes
    ``<path>.provenance.json`` with timestamp, user, dw_mode, sha256,
    schema, and the user-supplied ``metadata``.  The sidecar is also
    carbon-copied to each remote mirror so reviewer sessions can verify
    provenance without round-tripping through the producer.

    Collaboration model: in a project whose ``cso_project.yml`` sets
    ``collaboration: multi-producer`` (see :func:`dw_collaboration`), a
    non-reviewer write over an existing output that has a sidecar raises
    ``PermissionError`` when the file was changed outside ``dw_save``
    (out-of-band change) or was written by another user after this
    session started (concurrent write), unless ``takeover=True``.  A write
    that simply follows another producer's only logs a note.  The sidecar
    gains ``collaboration``, ``previous_sha256``, ``previous_user``,
    ``previous_written_at``, ``git_branch``, ``git_commit`` (and
    ``takeover`` when used).  Single-producer projects are unaffected.

    Places (from v0.23.0): in a project whose ``cso_project.yml`` sets
    ``places``, a producer's save goes first to where the original of the
    file is kept (the repository, unless the file or ``original`` says Teams
    or Z:), and is then copied to the other places.  The record says where
    the original is and where the copies are, and the repository always has a
    copy of the record.  ``path`` names the file: the same path in the
    repository, on Teams or on Z: means the same file.  A save stops when the
    deposit has a version that this copy of the repository has not read
    (``FILE_DIFFERS``), when git would commit the file
    (``SAVE_FILE_IN_GIT``), when Teams cannot be reached
    (``SAVE_PLACE_NOT_REACHED``) and when the copy to Teams fails
    (``SAVE_COPY_FAILED``).  Without ``places`` nothing changes.

    Parameters
    ----------
    x
        Object to write.
    path
        Literal output path.  Mutually exclusive with ``name``.
    name
        File basename, resolved via :func:`dw_resolve_path`.
    sector, kind, vintage
        Forwarded to :func:`dw_resolve_path`.
    isid
        Key columns for the uniqueness check.
    metadata
        Mapping merged into the ``.provenance.json`` sidecar.
    compress
        Gzip CSV/TSV/TXT writes; appends ``.gz``.
    overwrite
        ``None`` (the default) resolves to ``True`` in reviewer mode and
        ``False`` in producer mode or with no mode set.  When ``False``,
        raise if ANY destination that will be written already exists.
        Set ``True`` to replace.
    force
        Replacing a producer's deposit needs a yes: an interactive session
        asks at the prompt, and any other stops.  ``True`` replaces it
        without asking, for a pipeline that does so on purpose.  A
        reviewer's sandbox files are not affected.  The rule is the same in
        R and Stata.
    provenance
        Whether to write the ``.provenance.json`` sidecar.
    vintage
        Optional vintage tag recorded in the sidecar.
    allow_canonical_write
        Bypass the reviewer-mode guard, and the producer-mode one that
        forbids a save straight on Z:.  The file and its record are also
        copied to Z: when the path is in the deposit.
    takeover
        Multi-producer projects only: replace an existing output although
        it was changed outside ``dw_save`` or written by another user after
        this session started.  Recorded in the new sidecar (``takeover``:
        user, time, guards overridden).  Ignored in single-producer
        projects, unless ``cso_project.yml`` sets ``places`` (from v0.23.0):
        there it replaces, in every project, a file of the deposit that has
        changed since it was last read or saved from this copy of the
        repository.
    original
        ``"teams"`` or ``"z"``: where the original of this file is kept, for
        this call only, in a project whose ``cso_project.yml`` sets
        ``places`` (from v0.23.0).  ``None`` (the default) takes the home of
        the file's folder.
    review
        Reviewer mode only.  ``True`` (default) checks the file just
        written against the deposited file of the same place, says the
        result in one line (``same``, ``same rows``, ``differs``,
        ``not deposited`` or ``not checked``, with the reason: the
        deposit's folder is not on this machine, or the deposited file
        could not be hashed), and, when the session sets
        ``dw_records_dir``, writes it into that folder's review file with
        the names of the producer and the reviewer.  The check never
        stops a save.  ``False`` leaves it out.  See
        :mod:`cso_toolkit.dw_review`.  In producer mode, with the same
        setting, each save of the working data also keeps an entry in
        that folder's ``produced.yml`` and brings ``report_producer.md``
        up to date.
    fill_z
        Reviewer mode only: which files the check may add to Z: when they
        are not there.  ``"reproduced"`` adds the deposit's copy of a file
        that this run gives again and ``"none"`` adds nothing; ``"all"`` does
        the same here as ``"reproduced"``, and in :func:`dw_use` adds the
        files that a run only reads.  ``None`` (the default) takes the session's
        ``dw_fill_z``, and ``"reproduced"`` when that is not set.
    **kwargs
        Format-specific arguments passed through to the underlying writer.

        .. note::
           The legacy ``mirror_to_z`` keyword (v0.3.0 and earlier) has
           no effect — the Z: mirror is automatic and paired with the
           Teams mirror.  Passing it emits a deprecation warning and is
           otherwise ignored; drop it from the call.

    Returns
    -------
    str
        The resolved output path.

    Raises
    ------
    PermissionError
        When the resolved path lands under a canonical root and the
        session is in reviewer mode without ``allow_canonical_write=True``.
        Also raised when the output directory cannot be created
        (filesystem permissions / Teams sync lock).
    ValueError
        When neither ``path`` nor ``name`` is supplied, or the file
        extension is not in the supported set.
    FileExistsError
        When the target file exists and ``overwrite`` is ``False``
        (given, or resolved from ``None`` outside reviewer mode), or when a
        producer replaces a deposit without a yes at the prompt or
        ``force=True``.
    OSError
        When the atomic rename of the tmp file to the final path fails
        (commonly because the destination is open in another process —
        e.g. Excel locking an .xlsx).

    Examples
    --------
    >>> import tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_save
    >>> wrk = Path(tempfile.mkdtemp()) / "wrk"
    >>> _state.configure(teamsWrkData=str(wrk))
    >>> df = pd.DataFrame({"a": [1, 2], "b": ["x", "y"]})
    >>> out = dw_save(df, name="example.csv", sector="t", kind="wrk",
    ...               isid=["a"], metadata={"vintage": "2026-05"})
    >>> Path(out).parts[-3:]
    ('wrk', 't', 'example.csv')
    >>> Path(out + ".provenance.json").exists()
    True
    """
    from ._deprecation import not_publisher
    not_publisher("dw_save", "saves no data")
    fill_z = _fill_z("dw_save", fill_z)
    said_before = len(_LOG)
    if path is None:
        path = dw_resolve_path(name=name, sector=sector, kind=kind, vintage=vintage)
    path = str(path)

    # v0.3.0 -> v0.4.0 deprecation: mirror_to_z used to be a kwarg, now
    # automatic.  Silently swallow + warn if a caller still passes it
    # so old client code does not break hard.
    if "mirror_to_z" in kwargs:
        kwargs.pop("mirror_to_z")
        _warn("SAVE_ARGUMENT_IGNORED", "dw_save", category=DwDeprecationWarning,
            message="`mirror_to_z` is deprecated and ignored.",
            why="since v0.4.0 a producer's save is copied to Teams and Z: by itself, whichever the session "
                "makes available.",
            fix="drop it from the call.")

    # Compression: append .gz for CSV/TSV/TXT, and auto-enable
    # compression when the path ALREADY ends in .gz (no caller foot-gun).
    # Backported from DW-Production; see B2 in
    # docs/dw-production-alignment-2026-05-25.md.  Done before the mirror
    # paths are worked out, so the Teams and Z: copies get the same .gz
    # name and the overwrite check looks for it (#25, as in R).
    fmt = Path(path).suffix.lower().lstrip(".")
    path_ends_in_gz = path.lower().endswith(".gz")
    if compress and fmt in ("csv", "tsv", "txt") and not path_ends_in_gz:
        path = path + ".gz"
    elif not compress and path_ends_in_gz:
        compress = True

    # --- Mode contract (v0.4.0: broadened reviewer guard) ---
    is_canon = dw_is_canonical(path)
    is_under_z = _dw_path_is_under_z(path)
    dw_mode = _state._mode("dw_save")
    is_reviewer = dw_mode == "reviewer"
    is_producer = dw_mode == "producer"

    # overwrite=None follows R (v0.4.1): True in reviewer mode for a sandbox
    # target, which is safe to re-run; False in producer mode, with no mode
    # set, and for a canonical or Z: target even with allow_canonical_write
    # (step 4, decision 1, docs/qa-audit-2026-12-05/decisions.md).
    # dw_is_canonical() counts a path under dwZDrive as canonical, so
    # is_canon covers the Z: target too.
    if overwrite is None:
        overwrite = is_reviewer and not is_canon

    if is_reviewer and not allow_canonical_write and (is_canon or is_under_z):
        where = "Z: drive" if is_under_z else "canonical (Teams) deposit"
        raise _stop("WRITE_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_save] Reviewer mode forbids writes to "
            f"{where}: {path}\n"
            "  Reviewer sessions must keep canonical + Z: deposits "
            "read-only to preserve vintage permanence; writes go to "
            "the sandbox.\n"
            "  Fix:\n"
            "    1. Resolve a sandbox path instead (the profile's "
            "teamsWrkData usually points there in reviewer mode), OR\n"
            "    2. If this is a deliberate Database Manager bootstrap, "
            "pass `allow_canonical_write=True` to bypass the guard.", path=path
        )

    # A project that sets `places`: the original goes to its home, and this
    # clone's base is compared with the deposit before anything is written.
    at = _save_at(path, original, takeover) if is_producer and not allow_canonical_write else None
    if at is not None:
        path = at["path"]
        is_canon = False
        if not provenance:
            _warn("SAVE_ARGUMENT_IGNORED", "dw_save",
                message=f"`provenance=False` is ignored for {at['name']}.",
                why="the project sets `places`, and the record is what its repository keeps of a data file.",
                fix="drop it from the call.")
            provenance = True

    # A producer saves in the deposit; Z: is its copy.  A file saved straight
    # on Z: would not be in the deposit, or would differ from the one there,
    # and nothing would say so.
    if at is None and is_producer and not allow_canonical_write and _dw_is_only_on_z(path):
        raise _stop("WRITE_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_save] A producer's file is not saved straight on the Z: drive: {path}\n"
            "  Why: Z: holds the copy of the deposit, which dw_save makes by itself. A file saved only there "
            "is missing from the deposit, or differs from the one it has.\n"
            "  Fix: save it at its place in the deposit (under teamsWrkData or teamsRawData), or pass "
            "`allow_canonical_write=True` to write on Z: alone on purpose.", path=path
        )

    # --- Producer pre-flight (v0.4.0: at least one mirror required) ---
    mirrors = _dw_remote_mirrors(path) if at is None else {"teams": at["teams_copy"], "z": at["z_copy"]}
    teams_mirror = mirrors["teams"]
    z_mirror = mirrors["z"]
    if at is None and is_producer and not allow_canonical_write and not is_canon:
        if teams_mirror is None and z_mirror is None:
            raise PermissionError(
                "[cso_toolkit.dw_save] A producer's file must also go to the "
                f"deposit (Teams) or to Z:, and neither has a place for {path}\n"
                "  Why: a producer's output that is only on one computer "
                "cannot be reviewed or recovered.\n"
                "  Fix: write under teamsWrkData or teamsRawData, with "
                "teamsWrkDataCanonical or teamsRawDataCanonical set, and "
                "dwZDrive with dw_z_available=True for Z:. For a scratch "
                "file, use a plain writer such as DataFrame.to_csv()."
            )

    if isid is not None and isinstance(x, pd.DataFrame):
        dw_isid(x, keys=isid, where=path)

    # --- Multi-producer guards + lineage (cso_project.yml) ---
    # None in a single-producer project (the sidecar is then unchanged).  In
    # a multi-producer project an existing output with a sidecar is refused
    # when it was changed outside dw_save or written by another user after
    # this session started, unless takeover=True; reviewer sessions write to
    # the sandbox and skip the guards.  See dw_project.py.  Skipped when the
    # overwrite gate below will refuse anyway (same order as R: overwrite
    # gate first, then the collaboration guards).
    lineage = None
    if overwrite or not Path(path).exists():
        lineage = _collab_preflight(path if at is None else at["deposit"], takeover=takeover,
                                    is_reviewer=is_reviewer, based=at is not None)
    # With `places`, every project records what a takeover replaced.
    if at is not None and at["overrode"]:
        lineage = {**(lineage or {}), "takeover": {"user": _current_user(), "at": _now_iso(), "overrode": at["overrode"]}}

    # Replacing a producer's deposit needs a yes at the prompt, or force=True
    # (R's rule, in the three languages since v0.21.0; #614).
    if overwrite and is_producer and not force:
        there = [str(p) for p in dict.fromkeys((path, teams_mirror, z_mirror))
                 if p is not None and Path(p).exists()]
        if there:
            _confirm_overwrite(there)

    try:
        Path(path).parent.mkdir(parents=True, exist_ok=True)
    except PermissionError as exc:
        raise PermissionError(
            f"[cso_toolkit.dw_save] Cannot create output directory "
            f"{Path(path).parent}.\n"
            f"  Underlying error: {exc.strerror or exc}\n"
            "  Fix: check filesystem permissions; on Windows, the Teams "
            "sync client sometimes locks folders during sync — wait or "
            "pause sync before retrying."
        ) from exc

    tmp_path = path + ".tmp"
    if Path(tmp_path).exists():
        Path(tmp_path).unlink()

    # Strip .gz for dispatch
    fmt_dispatch = Path(path.removesuffix(".gz")).suffix.lower().lstrip(".")

    if isinstance(x, _FrozenText):
        x.write(tmp_path)
    elif fmt_dispatch == "csv":
        _write_csv(x, tmp_path, sep=",", compress=compress, **kwargs)
    elif fmt_dispatch == "tsv":
        _write_csv(x, tmp_path, sep="\t", compress=compress, **kwargs)
    elif fmt_dispatch == "txt":
        _write_csv(x, tmp_path, sep="\t", compress=compress, **kwargs)
    elif fmt_dispatch == "xlsx":
        _write_xlsx(x, tmp_path, **kwargs)
    elif fmt_dispatch in ("pkl", "pickle"):
        _write_pickle(x, tmp_path, **kwargs)
    elif fmt_dispatch == "dta":
        _write_dta(x, tmp_path, **kwargs)
    elif fmt_dispatch == "parquet":
        _write_parquet(x, tmp_path, **kwargs)
    elif fmt_dispatch == "json":
        _write_json(x, tmp_path, **kwargs)
    elif fmt_dispatch in ("yml", "yaml"):
        _write_yaml(x, tmp_path, **kwargs)
    elif fmt_dispatch == "xlsm":
        Path(tmp_path).unlink(missing_ok=True)
        raise ValueError(
            f"[cso_toolkit.dw_save] A workbook with macros (.xlsm) is not written (path: {path}).\n"
            "  Why: the writer would drop the macros, and the file would say it has them.\n"
            "  Fix: save as .xlsx."
        )
    else:
        Path(tmp_path).unlink(missing_ok=True)
        supported = "csv, tsv, txt, xlsx, pkl, dta, parquet, json, yml, yaml"
        raise _stop("FORMAT_NOT_SUPPORTED", ValueError,
            f"[cso_toolkit.dw_save] Unsupported file extension "
            f"{fmt_dispatch!r} (path: {path}).\n"
            f"  Supported extensions: {supported}\n"
            "  Fix: rename the output so it has one of the supported "
            "extensions, or extend dw_save's dispatch table.", path=path
        )

    # v0.4.0 overwrite gate: refuse if ANY of primary / Teams / Z: exists.
    # The mirror destinations only count when this write will actually fan
    # out to them (producer mode + canonical / DBM bootstrap).  Reviewer
    # writes are sandbox-only, so we should not block them on the
    # existence of an unrelated Teams/Z: file at the derived path.
    will_fan_out = is_producer or (is_canon and allow_canonical_write)
    if not overwrite:
        existing = []
        if Path(path).exists():
            existing.append(("primary", path))
        if will_fan_out:
            if (teams_mirror is not None and teams_mirror != path
                    and Path(teams_mirror).exists()):
                existing.append(("Teams mirror", teams_mirror))
            if (z_mirror is not None and z_mirror != path
                    and Path(z_mirror).exists()):
                existing.append(("Z: mirror", z_mirror))
        if existing:
            Path(tmp_path).unlink(missing_ok=True)
            where = "\n    ".join(f"{label}: {p}" for label, p in existing)
            raise _stop("FILE_EXISTS", FileExistsError,
                f"[cso_toolkit.dw_save] Refusing to overwrite existing "
                f"deposit (overwrite=False):\n    {where}\n"
                "  Fix: pass overwrite=True to replace the deposit, or "
                "write to a different path / vintage.", path=path
            )
    # What the producer's report compares with (dw_review.py).
    produced = None
    if is_producer:
        from . import dw_review
        produced = dw_review._produced_before(path if at is None else at["teams"], said_before)

    # The record first, then the file's final name.
    psha = _commit(tmp_path, path, record=(lambda: _write_provenance(
        path, x, fmt=fmt_dispatch, vintage=vintage, metadata=metadata,
        isid=isid, lineage=lineage, file=tmp_path, at=at)) if provenance else None)

    # --- The reviewer's check against the deposit (dw_review.py) ---
    # A sandbox write only: with allow_canonical_write the file written is
    # the deposit itself.  Never stops the save.
    if is_reviewer and not is_canon and review:
        from . import dw_review

        dw_review._after_save(path, x, isid, sha=psha, fill_z=fill_z)

    # --- v0.4.0 redundant mirror fan-out ---
    # Only producer-mode writes (and DBM-bootstrap canonical writes) fan
    # out to Teams + Z:.  Reviewer-mode writes land only in the sandbox.
    if not will_fan_out:
        return path

    sidecar = f"{path}.provenance.json"
    if at is not None:
        _save_copies(at)
    elif is_canon:
        # DBM bootstrap path: primary IS canonical, mirror to Z: only.
        if _state._get("dw_z_available"):
            mirrored = _dw_mirror_to_z(path)
            if mirrored and provenance and Path(sidecar).exists():
                try:
                    shutil.copy2(sidecar, f"{mirrored}.provenance.json")
                except OSError as exc:
                    _warn("SAVE_MIRROR_FAILED", "dw_save", path=path,
                        message=f"Z: sidecar mirror FAILED for: {mirrored}.provenance.json ({exc!s}). The file itself was copied.",
                        why="the copy on Z: has no provenance record, or the one of an earlier version.",
                        fix="check that Z: can be reached, then save again with overwrite=True.")
    else:
        # Standard producer write: fan out to BOTH mirrors.
        if teams_mirror is not None:
            teams_done = _dw_mirror_to_teams(path, teams_mirror)
            if teams_done and provenance and Path(sidecar).exists():
                try:
                    shutil.copy2(sidecar, f"{teams_done}.provenance.json")
                except OSError as exc:
                    _warn("SAVE_MIRROR_FAILED", "dw_save", path=path,
                        message=f"Teams sidecar mirror FAILED for: {teams_done}.provenance.json ({exc!s}). "
                                "The file itself was copied.",
                        why="the copy in the deposit has no provenance record, or the one of an earlier version.",
                        fix="check that the Teams folder can be reached, then save again with overwrite=True.")
        if z_mirror is not None:
            # Carbon-copy directly from primary (Z: structure is derived
            # from Teams canonical; we DO NOT want a stale teams_mirror
            # to seed the Z: copy).
            try:
                Path(z_mirror).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(path, z_mirror)
                _log.info("[dw_save] Z: mirror -> %s", z_mirror)
                if provenance and Path(sidecar).exists():
                    shutil.copy2(sidecar, f"{z_mirror}.provenance.json")
            except OSError as exc:
                _warn("SAVE_MIRROR_FAILED", "dw_save", path=path,
                    message=f"Z: mirror FAILED for: {z_mirror} ({exc!s}). The file itself was written.",
                    why="Z: now has an earlier version of the file, or none: the drive is not mapped, or the folder "
                        "cannot be written to.",
                    fix="check that Z: can be reached, then save again with overwrite=True.")
    # Said only when the profile looked for Z: and did not find it: a project
    # that sets no dw_z_available has no Z: to miss.
    z_said = _state._get("dw_z_available")
    if at is None and z_said is not None and not z_said and teams_mirror is not None and not _dw_is_only_on_z(path):
        _warn("SAVE_NO_Z_COPY", "dw_save", path=path,
            message=f"Z: is not connected, so {Path(path).name} was saved without its copy there.",
            why="Z: now has an earlier version of the file, or none, and dw_publish() does not accept a file "
                "that Z: lacks.",
            fix="connect Z: and load the profile again, then save the file again with overwrite=True (and "
                "force=True in a script).")
    if produced is not None:
        dw_review._produced_after(path if at is None else at["teams"], produced, x, isid, psha)

    return path


def _interactive() -> bool:
    """Whether somebody is at a prompt: the Python shell, IPython or a notebook."""
    return hasattr(sys, "ps1") or bool(sys.flags.interactive)


def _confirm_overwrite(paths: Sequence[str]) -> None:
    """Ask before a producer's deposit is replaced; stop when nobody can answer."""
    where = "\n    ".join(paths)
    if _interactive():
        print(f"[cso_toolkit.dw_save] About to OVERWRITE existing deposit(s):\n    {where}", file=sys.stderr)
        try:
            answer = input("  Overwrite? [y/N]: ").strip().lower()
        except (EOFError, RuntimeError):  # a notebook run by a program has no prompt
            answer = None
        if answer in ("y", "yes"):
            return
        if answer is not None:
            raise _stop("FILE_EXISTS", FileExistsError,
                "[cso_toolkit.dw_save] Overwrite declined at the prompt -- nothing written.\n"
                "  Fix: run it again and answer 'y' to overwrite, or write to a different path.", path=paths[0]
            )
    raise _stop("FILE_EXISTS", FileExistsError,
        "[cso_toolkit.dw_save] Refusing to overwrite an existing producer deposit "
        f"non-interactively:\n    {where}\n"
        "  Why: overwrite=True alone replaces a deposit only after a yes at the prompt.\n"
        "  Fix: pass force=True to replace it on purpose in a script, or run it in an "
        "interactive session.", path=paths[0]
    )


# ---------------------------------------------------------------------------
# dw_use — uniform read
# ---------------------------------------------------------------------------

# The Unicode White_Space characters: tab to carriage return, space, next
# line, no-break space, ogham space mark, en quad to hair space, the line and
# paragraph separators, narrow no-break space, medium mathematical space and
# ideographic space. Written out rather than left to ``str.isspace`` (which
# also takes the four ASCII separators U+001C to U+001F), so that R
# (``.DW_WS_CLASS``), Python and Stata (``dw_use``, ``dw_compare``) mean the same
# characters by "whitespace" (#320).
_WS_CHARS = ("\t\n\x0b\x0c\r \x85\xa0\u1680"
             + "".join(chr(c) for c in range(0x2000, 0x200B))
             + "\u2028\u2029\u202f\u205f\u3000")


def _is_blank_str(v: Any) -> bool:
    """True for a string of ``_WS_CHARS`` only, ``""`` included."""
    return isinstance(v, str) and v.strip(_WS_CHARS) == ""


def _read_csv(path: str, sep: str, cols: Optional[Sequence[str]] = None,
              **kwargs: Any) -> pd.DataFrame:
    """CSV/TSV/TXT reader (pandas wrapper).

    A blank cell, an empty quoted field and a cell that is exactly ``NA``
    read as ``NaN``.  pandas' own list, with ``None``, ``NULL``, ``n/a`` and a
    dozen more, is turned off, as R and Stata read those as text (#605).  In a
    column whose other cells are all numbers, the spellings of ``_NO_NUMBER``,
    such as ``NaN`` and ``#N/A``, are missing too, with a warning.

    A cell of whitespace only, quoted or not (spaces, tabs, a no-break space
    or any other character of ``_WS_CHARS``), reads as ``NaN``, as a blank
    cell does, in every column (#320). pandas keeps it as text and then
    reads a number column holding one as text, so the file is read again
    with those strings as ``na_values``: the column gets the type it would
    have had without them. Skipped when the caller passes ``dtype`` or
    ``converters``, or reads in chunks. A caller who passes ``na_values``,
    ``keep_default_na`` or ``na_filter`` gets pandas' own rules.
    """
    usecols = list(cols) if cols else None
    used: Dict[str, Any] = {}

    def read(**na: Any) -> Any:
        used.update(na)
        return pd.read_csv(path, sep=sep, usecols=usecols, **na, **kwargs)

    x = _read_with_na(read, kwargs)
    if not isinstance(x, pd.DataFrame) or any(k in kwargs for k in (
            "na_values", "keep_default_na", "na_filter", "dtype", "converters")):
        return x
    found = _missing_spellings(x)
    if not found:
        return x
    # Read again with them as missing, so that the column gets the type it
    # would have had without them. The cells that are missing already, blank
    # ones included, stay so.
    gone = used["na_values"]
    x = read(na_values={c: [*gone, *(found[c][1] if c in found else ())] for c in x.columns}, keep_default_na=False)
    names = sorted({v.strip() for _, cells in found.values() for v in cells})
    _warn("USE_CELLS_AS_MISSING", "dw_use", path=path if isinstance(path, str) else None,
          message=f"{sum(n for n, _ in found.values())} cell(s) read as missing in the number column(s) "
                  f"{', '.join(map(str, found))}: {', '.join(names)}.",
          why="the other cells of each column are numbers, and these spellings, such as NaN and Excel's error values, stand for no number.",
          fix="nothing, if no value is what they mean; otherwise correct them in the file or where it comes from.")
    return x


# The spellings of no number that R's fread() reads as missing in a column of
# numbers; R (.DW_NO_NUMBER) and Stata (dw_use) have the same list. In a text
# column they are text.
_NO_NUMBER = re.compile(r"\s*[+-]?(NaN|nan|NAN|NaNQ|NaN%|qNaN|sNaN|1\.#(IND|QNAN|SNAN)"
                        r"|#(N/A|VALUE!|REF!|NUM!|NAME\?|NULL!|DIV/0!))\s*")


def _missing_spellings(x: pd.DataFrame) -> Dict[Any, Any]:
    """The columns that are text only because of cells in ``_NO_NUMBER``: for
    each, how many cells, and the strings they hold."""
    found: Dict[Any, Any] = {}
    for i, name in enumerate(x.columns):
        col = x.iloc[:, i]
        if not (col.dtype == object or pd.api.types.is_string_dtype(col)):
            continue
        cells = col.dropna()
        hits = {v for v in pd.unique(cells) if isinstance(v, str) and _NO_NUMBER.fullmatch(v)}
        if not hits:
            continue
        rest = cells[~cells.isin(hits)]
        if not pd.to_numeric(rest, errors="coerce").isna().any():
            found[name] = (int(cells.isin(hits).sum()), sorted(hits))
    return found


# What a cell must hold to be missing, in a text file and in an Excel file
# (#605). A cell of whitespace only is missing too: see _read_with_na.
_NA_CELLS = ("", "NA")


def _blank_strings(x: Any) -> set:
    """The strings of whitespace only in a table, or in a dict of tables."""
    out: set = set()
    for df in x.values() if isinstance(x, dict) else [x]:
        for i in range(df.shape[1]):
            col = df.iloc[:, i]
            if col.dtype == object or pd.api.types.is_string_dtype(col):
                out.update(v for v in pd.unique(col.dropna()) if _is_blank_str(v))
    return out


def _read_with_na(read: Any, kwargs: Dict[str, Any]) -> Any:
    """Call a pandas reader with the toolkit's rule for missing cells.

    ``read`` takes the ``na_values`` and ``keep_default_na`` to pass on;
    ``kwargs`` are the caller's own arguments, which win.
    """
    if any(k in kwargs for k in ("na_values", "keep_default_na", "na_filter")):
        return read()
    x = read(na_values=list(_NA_CELLS), keep_default_na=False)
    if not isinstance(x, (pd.DataFrame, dict)) or any(k in kwargs for k in ("dtype", "converters")):
        return x
    blanks = _blank_strings(x)
    if not blanks:
        return x
    return read(na_values=[*_NA_CELLS, *sorted(blanks)], keep_default_na=False)


#: Arguments of ``pandas.read_excel`` that say how to type the cells.
_XLSX_OWN_TYPES = ("dtype", "converters", "true_values", "false_values", "na_values", "keep_default_na",
                   "na_filter", "parse_dates", "date_format", "thousands", "decimal", "index_col")


def _xlsx_cell_text(v: Any) -> Any:
    """A cell of a text column as text, in the form R's ``readxl`` gives: a
    date is the number Excel holds, and a logical value TRUE or FALSE."""
    if isinstance(v, str) or pd.isna(v):
        return v
    if isinstance(v, (bool, np.bool_)):
        return "TRUE" if v else "FALSE"
    if isinstance(v, (_dt.datetime, _dt.date, _dt.time, _dt.timedelta)):
        from openpyxl.utils.datetime import to_excel
        v = to_excel(v)
    return f"{v:.16g}"


def _xlsx_types(raw: pd.DataFrame) -> pd.DataFrame:
    """Type each column of a sheet read cell by cell.

    A column with a text cell is text, so a code such as 01 stays 01.  A cell
    of whitespace only is missing, and does not make its column text (#605).
    """
    out = []
    for i in range(raw.shape[1]):
        cells = [None if _is_blank_str(v) else v for v in raw.iloc[:, i]]
        here = [v for v in cells if not pd.isna(v)]
        if any(isinstance(v, str) for v in here):
            col = pd.Series([_xlsx_cell_text(v) for v in cells], index=raw.index)
        elif here and all(isinstance(v, _dt.datetime) for v in here):
            col = pd.Series(pd.to_datetime(cells), index=raw.index)
        else:
            col = pd.Series(cells, index=raw.index, dtype=object).infer_objects()
            if col.dtype == object and all(isinstance(v, (bool, int, float)) for v in here):
                col = col.astype("float64")
        out.append(col)
    x = pd.concat(out, axis=1) if out else raw
    x.columns = raw.columns
    return x


def _read_xlsx(path: str, sheet: Union[str, int] = 0,
               cols: Optional[Sequence[str]] = None, **kwargs: Any) -> pd.DataFrame:
    """XLSX and XLSM reader (pandas → openpyxl).

    The rule for missing cells is the one of :func:`_read_csv` (#605).  A
    column with a text cell is text, as in R and Stata: ``pandas`` alone reads
    the codes 01 and 02 as the numbers 1 and 2.  A caller who passes an
    argument about types gets pandas' own rules.
    """
    def read(**own: Any) -> Any:
        return pd.read_excel(path, sheet_name=sheet, engine="openpyxl", **own, **kwargs)

    if any(k in kwargs for k in _XLSX_OWN_TYPES):
        x = _read_with_na(read, kwargs)
    else:
        x = read(dtype=object, na_values=list(_NA_CELLS), keep_default_na=False)
        x = {k: _xlsx_types(v) for k, v in x.items()} if isinstance(x, dict) else _xlsx_types(x)
    if cols is not None:
        keep = [c for c in cols if c in x.columns]
        x = x[keep]
    return x


def _read_pickle(path: str, **kwargs: Any) -> Any:
    """Pickle reader.  Python analogue to R's ``readRDS``."""
    import pickle
    with open(path, "rb") as f:
        return pickle.load(f, **kwargs)


def _read_json(path: str, **kwargs: Any) -> Any:
    """JSON reader."""
    with open(path, encoding="utf-8") as f:
        return json.load(f, **kwargs)


def _read_yaml(path: str, **kwargs: Any) -> Any:
    """YAML reader (PyYAML)."""
    try:
        import yaml
    except ImportError as exc:  # pragma: no cover
        raise ImportError("dw_use (yaml): the 'PyYAML' package is required.") from exc
    with open(path, encoding="utf-8") as f:
        return yaml.safe_load(f, **kwargs)


# ---------------------------------------------------------------------------
# Remote-URL freeze (B1 from DW-Production alignment audit, 2026-05-25)
# ---------------------------------------------------------------------------

def _is_allowlisted_url(url: str) -> bool:
    """Return ``True`` if ``url`` matches any pattern in
    ``_state.dw_url_allowlist``.  Empty allowlist => never matches."""
    import re
    allow = _state._get("dw_url_allowlist", ())
    if not allow:
        return False
    return any(re.search(p, url) for p in allow)


def _dw_frozen_root() -> str:
    """Resolve the frozen-cache root.

    Order: ``_state.dw_frozen_root`` -> ``_state.githubFolder/_frozen``
    -> ``<cwd>/_frozen``.
    """
    root = _state._get("dw_frozen_root")
    if root:
        return str(root)
    gh = _state._get("githubFolder")
    if gh:
        return str(Path(gh) / "_frozen")
    return str(Path.cwd() / "_frozen")


def _url_to_frozen_path(url: str) -> str:
    """Map a remote URL to its filesystem path under the frozen-cache root."""
    import re
    rel = re.sub(r"^https?://", "", url)
    return str(Path(_dw_frozen_root()) / rel).replace("\\", "/")


def _write_remote_provenance(url: str, frozen_path: str, extra: Optional[dict] = None) -> str:
    """Write a `.provenance.json` sidecar for a frozen remote file.

    ``extra``: fields written after ``sha256``, such as the ``git_blob`` of a
    region release checked against its commit.
    """
    prov = {
        "url": url,
        "sha256": _sha256_file(frozen_path),
        **(extra or {}),
        "bytes": Path(frozen_path).stat().st_size,
        "fetched_at": _now_iso(),
        "fetched_by": _current_user(),
        "dw_mode": _state._get("dw_mode") or "unknown",
        "written_with": _written_with(),
    }
    sidecar = f"{frozen_path}.provenance.json"
    try:
        with open(sidecar, "w", encoding="utf-8") as f:
            json.dump(prov, f, indent=2, default=str)
    except (TypeError, OSError) as exc:
        _warn("SAVE_RECORD_INCOMPLETE", "dw_use", path=str(frozen_path),
            message=f"Remote-freeze sidecar write failed for {frozen_path}: {exc}. The file itself was frozen.",
            why="the folder cannot be written to, or another program holds the record.",
            fix="check the folder, then freeze the file again with overwrite=True.")
    return sidecar


def _download_and_freeze(url: str, frozen_path: str, at: Optional[Mapping[str, Any]] = None) -> str:
    """Download a URL once and freeze it under the local cache root.

    ``at`` is :func:`_save_at`'s answer in a project that sets ``places``."""
    import urllib.request
    Path(frozen_path).parent.mkdir(parents=True, exist_ok=True)
    _log.info("[dw_use:remote] Downloading: %s", url)
    urllib.request.urlretrieve(url, frozen_path)  # noqa: S310 (allowlisted)
    sidecar = _write_remote_provenance(url, frozen_path, None if at is None else {"places": dict(at["pending"])})
    _log.info("[dw_use:remote] Frozen to: %s", frozen_path)
    if at is not None:
        _save_copies(at)
        return frozen_path
    _log.info(
        "[dw_use:remote] COMMIT the frozen file + %s so subsequent runs are deterministic.",
        Path(sidecar).name,
    )
    return frozen_path


_REGION_RELEASE_URL = re.compile(
    r"^https?://(raw\.githubusercontent\.com/unicef-drp/country-and-region-metadata-api-db/"
    r"|github\.com/unicef-drp/country-and-region-metadata-api-db/(raw|blob)/)"
    r"[^?#]*/country_region\.csv([?#].*)?$",
    re.IGNORECASE,
)
_REF_SEGMENT = re.compile(
    r"^https?://(raw\.githubusercontent\.com/[^/]+/[^/]+/"
    r"|github\.com/[^/]+/[^/]+/(raw|blob)/)([^/?#]+)",
    re.IGNORECASE,
)


def _is_region_release_url(url: str) -> bool:
    """Is ``url`` the region release file that :func:`dw_groupings` reads?

    ``country_region.csv`` of the Country and Region Metadata release, as a
    raw GitHub URL (``raw.githubusercontent.com/...`` or
    ``github.com/.../raw|blob/...``), at any ref.  Case is ignored, as GitHub
    ignores it in the owner and the repository.  The pattern is kept here,
    not taken from dw_groupings.py, so that dw_io.py stands alone; a test
    checks that it matches the URL dw_groupings builds (#552).
    """
    return _REGION_RELEASE_URL.match(url) is not None


def _refuse_region_release_url(url: str) -> None:
    """Refuse the region release file in dw_use() (#552).

    :func:`dw_groupings` checks a fetched release file against its commit
    before it freezes it; :func:`dw_use` would freeze the same file
    unchecked, at the path dw_groupings reads.  So dw_use refuses the
    file's URL in every mode, fetching or reading, and names
    ``dw_groupings(ref=)`` instead.
    """
    m = _REF_SEGMENT.match(url)
    seg = m.group(3) if m else ""
    ref = seg.lower() if re.fullmatch(r"[0-9a-fA-F]{40}", seg) else "<full commit hash>"
    raise ValueError(
        "[cso_toolkit.dw_use] The region release file is read with "
        f"dw_groupings(), not dw_use(): {url}\n"
        "  dw_groupings() checks the file against its commit before it "
        "freezes it; dw_use() would freeze it unchecked, at the path "
        "dw_groupings() reads.\n"
        f'  Fix: dw_groupings(ref="{ref}"); ref is the full commit hash of '
        "the release, not a branch or a tag. For the file itself, read the "
        "copy dw_groupings() freezes, by its local path: "
        "<dw_frozen_root>/raw.githubusercontent.com/unicef-drp/"
        "Country-and-Region-Metadata-API-DB/<commit>/country_region.csv"
    )


def _resolve_remote_url(url: str) -> str:
    """Resolve a remote URL to a frozen local path.

    Producer mode: downloads once if not already frozen.  Reviewer
    mode: refuses with the standard envelope when the frozen copy
    isn't on disk yet.  The region release file is refused in every
    mode: :func:`dw_groupings` reads it (#552).
    """
    if _is_region_release_url(url):
        _refuse_region_release_url(url)
    if not _is_allowlisted_url(url):
        allow = _state._get("dw_url_allowlist", ())
        allow_str = ", ".join(allow) if allow else "<empty>"
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_use] URL not in `dw_url_allowlist`: {url}\n"
            f"  Configured allowlist: {allow_str}\n"
            "  Fix: extend dw_url_allowlist in the consumer's profile, "
            "e.g.\n"
            "    _state.configure(dw_url_allowlist=[\n"
            "        r'^https://raw\\.githubusercontent\\.com/your-org/',\n"
            "    ])"
        )
    frozen_path = _url_to_frozen_path(url)
    # A frozen folder inside the raw data follows `places`, for a producer.
    from .dw_project import _base_get, _where
    at = None
    if _state._mode("dw_use") == "producer":
        at = _where(frozen_path, fn="dw_use")
        if at is not None and any(at[k] is not None and Path(at[k]).exists() for k in ("repo", "teams", "z")):
            # A copy that Teams did not get when the address was read is made now.
            if (at["home"] == "repo" and at["teams"] is not None and Path(at["repo"]).exists() and not Path(at["teams"]).exists()
                    and "places" in (_record_of(at["repo"]) or {}) and not _base_get(at["root"], at["name"])
                    and os.path.isdir(str(_state._get("teamsRawDataCanonical" if at["name"].startswith("raw/") else "teamsWrkDataCanonical")))):
                again = _save_at(frozen_path)
                assert again is not None
                _save_copies(again)
            frozen_path = (_use_at(frozen_path) or {"path": frozen_path})["path"]
    elif _state._mode("dw_use") in ("reviewer", "publisher"):
        # The deposit's copy: Git has the record only.
        raw = _state._get("teamsRawData"), _state._get("teamsRawDataCanonical")
        its = _where(frozen_path, fn="dw_use") or (_where(_swap_root(frozen_path, *raw), fn="dw_use") if all(raw) else None)
        if its is not None and any(its[k] is not None and Path(its[k]).exists() for k in ("teams", "z")):
            frozen_path = _resolve_for_read_reviewer(its["teams"], fallback_canonical=True)
    if Path(frozen_path).exists():
        _log.info("[dw_use:remote] Reading frozen: %s",
                  frozen_path.replace(_dw_frozen_root(), "<dw_frozen_root>"))
        _run_fetch("dw_use", frozen_path, "frozen", url=url)
        return frozen_path
    mode = _state._mode("dw_use")
    if mode in ("reviewer", "publisher"):
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_use:remote] {mode.capitalize()} mode forbids fetching "
            f"from the network.\n"
            f"  Missing frozen copy: {frozen_path}\n"
            f"  URL:                 {url}\n"
            f"  Fix: a producer must call dw_use({url!r}) once and commit "
            "the frozen file + sidecar before the reviewer pipeline can "
            "read it."
        )
    if at is not None:
        at = _save_at(frozen_path)
        assert at is not None
        frozen_path = at["path"]
    _download_and_freeze(url, frozen_path, at)
    _run_fetch("dw_use", frozen_path, "fetched", url=url)
    return frozen_path


def _resolve_for_read_producer(path: str, fallback_canonical: bool) -> str:
    """Producer / unknown-mode read resolution.

    Local-first: try ``path`` as-is; if missing and ``fallback_canonical``
    is ``True``, walk the ``teamsWrkData -> teamsWrkDataCanonical``
    (etc.) prefix map.  Preserves v0.3.0 behaviour exactly.
    """
    if Path(path).exists():
        return path
    if not fallback_canonical:
        raise _stop("FILE_NOT_FOUND", FileNotFoundError,
            f"[cso_toolkit.dw_use] File not found and fallback_canonical=False:\n"
            f"  {path}\n"
            "  Fix: drop the fallback_canonical=False argument, "
            "or verify the path exists.", path=path
        )
    # Normalise both sides (Copilot finding on PR #7): the profile may
    # supply Windows-style roots with backslashes while `path` from
    # dw_resolve_path() has been forward-slashed.  Without
    # normalisation the prefix check would never trigger.
    path_n = _normalize(path)
    swaps = [
        (_state._get("teamsRawData"), _state._get("teamsRawDataCanonical")),
        (_state._get("teamsWrkData"), _state._get("teamsWrkDataCanonical")),
        (_state._get("teamsFolder"),  _state._get("teamsFolderCanonical")),
    ]
    attempted = [path]
    for src, dst in swaps:
        if not (src and dst and src != dst):
            continue
        alt = _swap_root(path_n, src, dst)
        if alt is not None:
            attempted.append(alt)
            if Path(alt).exists():
                _log.info("[dw_use] Falling back to canonical: %s", alt)
                return alt
    attempted_str = "\n    ".join(attempted)
    raise _stop("FILE_NOT_FOUND", FileNotFoundError,
        f"[cso_toolkit.dw_use] File not found at literal path or under "
        f"any configured canonical root.\n"
        f"  Attempted:\n    {attempted_str}\n"
        "  Fix: confirm the file was produced by the upstream pipeline, "
        "or that _state.team*Canonical globals are set to the right roots.", path=path
    )


def _resolve_for_read_reviewer(path: str, fallback_canonical: bool) -> str:
    """Reviewer- and publisher-mode read resolution — network-first.

    Order (v0.4.0): Teams canonical → Z: drive mirror (with
    ``USE_Z_COPY``) → repo-local fallback (with provenance warning) → hard-stop with envelope-shaped
    ``FileNotFoundError``.  Reviewers should never silently pick up a
    local artefact that diverged from the canonical deposit; the
    warning makes the fallback auditable.
    """
    # If the literal path IS canonical AND it exists, use it directly.
    # Otherwise derive Teams + Z: mirrors and try those first.
    pn = _normalize(path)
    if dw_is_canonical(pn) and Path(pn).exists():
        return pn

    mode = _state._mode("dw_use")
    who = "Publisher" if mode == "publisher" else "Reviewer"
    mirrors = _dw_remote_mirrors(pn)
    teams_path = mirrors["teams"]
    z_path = mirrors["z"]

    attempted: list[str] = []

    # 1. Teams canonical
    if teams_path is not None:
        attempted.append(teams_path)
        if Path(teams_path).exists():
            _log.info("[dw_use:%s] Reading from Teams canonical: %s",
                      mode, teams_path)
            return teams_path

    # 2. Z: drive mirror
    if z_path is not None:
        attempted.append(z_path)
        if Path(z_path).exists():
            _warn("USE_Z_COPY", "dw_use", path=z_path,
                message=f"The deposit does not have {Path(path).name}, or cannot be reached: its copy on Z: was "
                        f"read, {z_path}.",
                why="the two shared stores should hold the same file, and only one has it.",
                fix="check that Teams is in sync; if the file is not in the deposit, ask the producer to save it "
                    "again.")
            return z_path

    # 3. Repo-local fallback (with warning)
    if fallback_canonical and Path(path).exists():
        _warn("USE_LOCAL_COPY", "dw_use", path=path,
            message=f"{who} mode: falling back to local copy at {path}, because Teams "
                    f"({teams_path or '<not configured>'}) and Z: ({z_path or '<not configured>'}) are unavailable.",
            why="nothing says that this copy is the deposited file, so a result made from it is not a review.",
            fix="reconnect to Teams or Z: and run it again.")
        return path

    # 4. Hard stop
    attempted.append(path)
    attempted_str = "\n    ".join(attempted)
    raise _stop("FILE_NOT_FOUND", FileNotFoundError,
        f"[cso_toolkit.dw_use] {who} mode could not resolve a read "
        f"path: file is missing in Teams, Z:, and locally.\n"
        f"  Attempted:\n    {attempted_str}\n"
        "  Fix: confirm the file exists on Teams / Z:, OR contact the "
        "sector producer to publish the missing artefact.", path=path
    )


def _resolve_for_read(path: str, fallback_canonical: bool) -> str:
    """Resolve a read path, dispatching on session mode.

    v0.4.0: reviewer sessions are network-first; producer / unknown
    sessions are local-first (v0.3.0 preserved).  Remote URLs continue
    to route through the freeze resolver regardless of mode.
    """
    # Remote URL?  Hand off to the freeze resolver.
    if path.startswith("http://") or path.startswith("https://"):
        return _resolve_remote_url(path)

    if _state._reads_deposit("dw_use"):
        return _resolve_for_read_reviewer(path, fallback_canonical)
    return _resolve_for_read_producer(path, fallback_canonical)


def _use_at(path: str, fallback: bool = True) -> Optional[Dict[str, Any]]:
    """Which file a producer's read takes in a project that sets ``places``.

    The deposit's file, when it changed since this clone last read or saved
    it, is brought into the repository first, and the one it replaces is kept.
    The toolkit's own reads (the reference of a comparison) take the path as
    given, and so does ``fallback_canonical=False``.  ``None``: the read goes
    on as without ``places``.  Else ``path`` (the file to read), ``shared``
    (the deposit's file, when it is the same; ``None`` otherwise) and
    ``warned`` (whether it said that the file was changed).
    """
    from .dw_api import _keep_copy, _keep_folder
    from .dw_download import _ext
    from .dw_project import _base_decide, _base_get, _base_key, _base_set, _where
    if not fallback or _UNLISTED or re.match("https?://", path, re.I) or _state._mode("dw_use") != "producer":
        return None
    at = _where(path, fn="dw_use")
    if at is None:
        return None
    # The file's own record says where its original is; else its folder does.
    said = (_record_of(at["repo"]) or {}).get("places")
    own = [k for k in ("repo", "teams", "z") if isinstance(said, dict) and said.get(k) == "original"]
    if len(own) == 1:
        at["home"] = own[0]
    canon = _state._get("teamsRawDataCanonical" if at["name"].startswith("raw/") else "teamsWrkDataCanonical")
    on_teams = at["teams"] is not None and os.path.isdir(str(canon))
    on_z = at["z"] is not None and os.path.isdir(str(_state._get("dwZDrive")))
    file, repo, teams, home = os.path.basename(at["name"]), at["repo"], at["teams"], at["home"]
    base = _base_get(at["root"], at["name"])

    def has(key: str) -> None:
        if key != base:
            _base_set(at["root"], at["name"], key)

    def not_found() -> Exception:
        looked = [p for p in ((repo, teams) if home == "repo" else (teams, at["z"])) if p is not None]
        more = (", and that the Teams folder is synchronised on this computer" if not on_teams else
                ", and that Z: is connected" if home == "z" and not on_z else "")
        return _stop("FILE_NOT_FOUND", FileNotFoundError,
            f"[cso_toolkit.dw_use] {at['name']} was not found.\n  Looked in:\n    " + "\n    ".join(looked) +
            f"\n  Fix: check the name{more}; if a colleague makes the file, ask for it to be saved again.", path=path)

    if home != "repo":
        main = at[home]
        if on_z if home == "z" else on_teams:
            if not os.path.isfile(main):
                raise not_found()
            has(_base_key(main, once=True))
            return {"path": main, "shared": main if home == "teams" else None}
        # The other shared place, whose copy nothing here can compare.
        if home == "z" and on_teams and os.path.isfile(teams):
            _warn("USE_LOCAL_COPY", "dw_use", path=teams,
                message=f"Z: is not connected, and the original of {file} is kept there: its copy on Teams was read.",
                why="nothing here can tell whether the original has changed since the copy was made.",
                fix="connect Z:, load the profile again, and read the file again.")
            return {"path": teams, "shared": None}
        if home == "teams" and on_z and os.path.isfile(at["z"]):
            _warn("USE_Z_COPY", "dw_use", path=at["z"],
                message=f"The deposit does not have {file}, or cannot be reached: its copy on Z: was read, {at['z']}.",
                why="the two shared stores should hold the same file, and only one has it.",
                fix="check that Teams is in sync; if the file is not in the deposit, ask the producer to save it again.")
            return {"path": at["z"], "shared": None}
        raise not_found()

    theirs = _base_key(teams, once=True) if on_teams else None
    do = _base_decide(base, _base_key(repo, once=True), theirs)["read"]
    if do == "none":
        if on_z and os.path.isfile(at["z"]):
            _warn("USE_Z_COPY", "dw_use", path=at["z"],
                message=f"Neither the repository nor the deposit has {file}: its copy on Z: was read, {at['z']}.",
                why="the two shared stores should hold the same file, and only one has it.",
                fix="check that Teams is in sync; if the file is not in the deposit, save it again.")
            return {"path": at["z"], "shared": None}
        raise not_found()
    if do == "local":
        has(str(theirs))
        return {"path": repo, "shared": teams}
    if do == "local_warn":
        if not theirs:
            cut = theirs is None
            _warn("USE_LOCAL_COPY", "dw_use", path=repo,
                message=f"The Teams folder cannot be reached: the copy of {file} in the repository was read." if cut else
                        f"The deposit does not have {file}: the file in the repository was read.",
                why="nobody can tell whether a colleague has changed the file there." if cut else
                    "somebody has deleted the deposit's file since it was last read or saved here." if base else
                    "it was never saved with dw_save(), so nobody else has it.",
                fix="check that the Teams folder is synchronised on this computer, and read the file again." if cut else
                    "save it with dw_save(), if others need it.")
        else:
            _warn("USE_LOCAL_CHANGED", "dw_use", path=repo,
                message=f"{file} was changed in the repository since it was last read or saved: the changed file was read, and the "
                        "deposit has the earlier one.",
                why="a program other than dw_save() wrote it, so colleagues and reviewers do not have what this result is made from.",
                fix=f"save it with dw_save(); or, to read the deposit's file, delete the one here ({repo}) and read again.")
        return {"path": repo, "shared": None, "warned": bool(theirs)}
    rec = _record_of(teams) or {}
    by, when = _str1(rec.get("user")), _str1(rec.get("written_at"))
    who = f" The deposit's file was saved by {by}{f' at {when}' if when else ''}." if by else ""
    if do in ("stop_unread", "stop_both"):
        why = "both have changed since they were last the same" if do == "stop_both" else "the deposit's file was never read or saved from here"
        raise _stop("FILE_DIFFERS", PermissionError,
            f"[cso_toolkit.dw_use] {at['name']} was not read: the file in the repository and the deposit's file are different, and "
            f"nothing says which one is right.\n  Why: {why}.{who}\n"
            f"  Fix: to read the deposit's file, rename or delete the one here ({repo}) and read again; to keep the one here, save it "
            "with dw_save(..., takeover=True), which the record keeps.", path=repo)
    # copy, copy_keep
    if _git_would_track(repo):
        raise _stop("SAVE_FILE_IN_GIT", PermissionError,
            f"[cso_toolkit.dw_use] Git would track {repo}, so the deposit's file was not copied there and not read.\n"
            "  Why: the project keeps this folder's data out of Git; only the record of each file is committed.\n"
            "  Fix: add the folder to .gitignore (templates/gitignore has the lines), and take the file out of Git "
            "if it is there already: git rm --cached.", path=repo)

    def failed(_: Any, why: Any) -> Exception:
        return _stop("COPY_DAMAGED", OSError,
            f"[cso_toolkit.dw_use] The deposit's {file} could not be brought into the repository: {why}.\n"
            "  Why: a read never uses a copy that is not the same as the deposit's file, and never drops the file it replaces.\n"
            f"  Fix: check the space on the disk, and that {repo} is not open in another program, then read again.", path=repo)

    kept = None
    if do == "copy_keep":
        _keep_folder(repo, fail=failed)
        kept = _keep_copy(repo, ext=_ext(file), fail=failed)["kept"]
    has_rec = os.path.isfile(f"{teams}.provenance.json")
    if not _put_copy(teams, repo, _sha256_file(teams), has_rec):
        raise failed(repo, "the copy could not be made, or is not the same")
    if not has_rec:
        Path(f"{repo}.provenance.json").unlink(missing_ok=True)
    has(_base_key(repo))
    if base and base != theirs:
        _warn("USE_COPY_UPDATED", "dw_use", path=repo,
            message=f"The deposit has a newer {file} than the one last read or saved here: it was copied into the repository and read.{who}",
            why="the file was no longer in the repository." if kept is None else f"the earlier one is kept: {kept}",
            fix="nothing, if the new file is what you mean to use; results made from the earlier one may change.")
    else:
        _log.info("[dw_use] copied from Teams -> %s", repo)
    return {"path": repo, "shared": teams}


def _use_home(teams: str) -> Optional[str]:
    """A deposited file's place in the repository, or ``None`` without ``places``."""
    from .dw_project import _where
    try:
        at = _where(teams, fn="dw_use")
    except (ImportError, OSError, ValueError):
        return None
    return None if at is None else str(at["repo"])


def _in_repo(path: str) -> Optional[Dict[str, Any]]:
    """A file of the repository by its place in a project that sets ``places``.

    For a producer: a reviewer's sandbox may be a folder of the repository.
    """
    from .dw_project import _where
    root = _state._get("rootFolder")
    if not root or _state._mode("dw_use") != "producer" or _rel_under(path, str(root)) is None:
        return None
    try:
        return _where(path, fn="dw_use")
    except (ImportError, OSError, ValueError):
        return None


def dw_use(
    path: Optional[Union[str, Path]] = None,
    *,
    name: Optional[str] = None,
    sector: Optional[str] = None,
    kind: str = "wrk",
    cols: Optional[Sequence[str]] = None,
    as_: str = "dataframe",
    fallback_canonical: bool = True,
    verify_z: Union[bool, str] = True,
    stage: Optional[bool] = None,
    overwrite: bool = False,
    fill_z: Optional[str] = None,
    record: Optional[bool] = None,
    **kwargs: Any,
) -> Any:
    """Read a file from disk, dispatching on the file extension.

    Same extension matrix and path resolution as :func:`dw_save`.  Adds a
    non-blocking Z: integrity check for canonical reads.

    Parameters
    ----------
    path
        Literal input path.  Mutually exclusive with ``name``.
    name
        File basename, resolved via :func:`dw_resolve_path`.
    sector, kind
        Forwarded to :func:`dw_resolve_path`.
    cols
        Optional column subset (for ``.csv`` / ``.tsv`` / ``.xlsx`` / ``.xlsm`` /
        ``.parquet``).
    as_
        Return type for tabular formats.  Currently ``"dataframe"`` is
        the only supported value; kept as a parameter for parity with
        the R helper.
    fallback_canonical
        If the literal path is missing, retry under the canonical root.
    verify_z
        ``True``, ``False``, or ``"sha256"``.  Controls the Z: integrity
        check for canonical reads.
    stage
        Reviewer mode only.  ``True`` copies the canonical input into the
        sandbox with :func:`dw_stage` (hash-checked) and reads the
        verified copy; ``False`` reads in place.  ``None`` (default)
        follows the session's ``dw_autostage`` setting, which is off
        unless the profile turns it on.
    overwrite
        Forwarded to :func:`dw_stage` when staging: re-copy from the
        canonical source even when a staged copy exists.
    fill_z
        Reviewer mode only.  ``"all"`` adds a file of the deposit that this
        run only reads to Z: when it is not there, with its record and a mark
        that says it was not reproduced.  ``"reproduced"`` and ``"none"`` only
        list it, in the ``reads.yml`` of its folder of the session's
        ``dw_records_dir`` and in the reviewer's report.  ``None`` (the
        default) takes the session's ``dw_fill_z``, and ``"reproduced"`` when
        that is not set.
    record
        Whether the read leaves a record of a file of the deposit; see the
        notes.  ``None`` (the default) takes the session's
        ``dw_record_reads``, and ``True`` when that is not set.
    **kwargs
        Format-specific arguments passed through to the underlying reader.
        For ``.csv``, ``.tsv`` and ``.txt`` that is ``pandas.read_csv``, and
        for ``.xlsx`` and ``.xlsm`` ``pandas.read_excel``. In both, a blank
        cell, a cell that is exactly ``NA`` and a cell of whitespace only
        (spaces, tabs, a no-break space or any other Unicode space, quoted
        or not) read as ``NaN``, as in R and Stata, and a number column with
        such a cell stays numeric (#320). No other spelling is missing:
        ``None``, ``NULL`` or ``N/A`` is text (#605). In a text file, ``NaN``
        and Excel's error values such as ``#N/A`` are missing in a column
        whose other cells are all numbers, with the warning
        ``USE_CELLS_AS_MISSING``. In an Excel file, a column with a text cell
        is text, so a code such as 01 stays 01. Passing
        ``na_values``, ``keep_default_na`` or ``na_filter`` brings back
        pandas' own rules; ``keep_default_na=True`` alone is its default
        list. Passing ``dtype`` or ``converters`` leaves the whitespace
        cells as text.

    Returns
    -------
    object
        The loaded object.  Tabular formats are returned as a
        :class:`pandas.DataFrame`.  In a run of ``dw_run()`` (R or Stata)
        that keeps records, the file is also listed in ``inputs.jsonl`` in
        the run's folder, with its size, its SHA-256 and what its record
        says.

    Notes
    -----
    What a read records, in a session with a ``dw_mode``, for a file of the
    deposit:

    * A record, when the file has none.  A producer's read writes
      ``<file>.provenance.json`` beside the file, and on Z: when the copy
      there is the same file.  A reviewer or a publisher writes nothing in the
      deposit: theirs is ``<dw_records_dir>/<folder>/read/<file>.json``.  It
      has the file's SHA-256, size and date, its rows and columns (of the
      first sheet, for a workbook; not when the read passed options to the
      reader), and who read it, when and with what.  Its ``record_origin`` is
      ``"read"``, and ``written_at`` and ``user`` are empty: nobody recorded
      who saved the file.  Such a record does not count as the producer's:
      :func:`dw_publish` still stops, and :func:`dw_api_fetch` still warns.
      A record that is there is never changed; :func:`dw_save`, a download or
      a fetch writes its own in its place.
    * A line in ``<dw_records_dir>/<folder>/reads.yml``, and in the section
      "Files read" of that folder's report for the session's mode, which is
      written when it is not there.  Neither says that the file was
      reproduced or compared.  A file that :func:`dw_unzip` extracted gets no
      line when its zip is listed for the same role.

    When the file is not the one its record describes, the read warns with
    the code ``USE_FILE_CHANGED``.  SharePoint changes Office files on
    upload, so an Excel workbook is judged by the checksum of its content in
    the record (``content_sha256``), and nothing is said of a workbook whose
    record has none, or of another Office file.  What cannot be written warns with
    ``USE_RECORD_NOT_WRITTEN``, and the data are returned.

    From cso-toolkit 0.23.0, in a project whose ``cso_project.yml`` sets
    ``places``, a producer reads the file of the repository.  The path names
    the file: the same path in the repository, on Teams or on Z: means the
    same file.  First the read compares it with the deposit's file and with
    the one last read or saved here:

    * The deposit's file is new or has changed: it is copied into the
      repository and read.  An earlier one is kept in ``_superseded`` beside
      it, and the read says so (``USE_COPY_UPDATED``).
    * The file here was changed by another program: it is read, with the
      warning ``USE_LOCAL_CHANGED``.
    * Both have changed, or the deposit has a different file that was never
      read here: the read stops (``FILE_DIFFERS``).
    * Teams cannot be reached, or does not have the file: the one here is
      read, with the warning ``USE_LOCAL_COPY``.  When neither has it, the
      copy on Z: is read (``USE_Z_COPY``).

    A file whose original is kept on Teams or on Z: is read there.  A
    reviewer and a publisher read the deposit, as in other projects.
    ``fallback_canonical=False`` reads the path as it is given.  Without
    ``places`` nothing changes.

    Raises
    ------
    FileNotFoundError
        When the file is missing both at the literal path and (if
        ``fallback_canonical=True``) under canonical.
    ValueError
        When the file extension is not in the supported set, or ``record``
        is not ``True``, ``False`` or ``None``.
    ImportError
        Lazy-raised when the format-specific reader's package
        (``openpyxl`` for .xlsx, ``PyYAML`` for .yaml) is not installed.

    Examples
    --------
    >>> import tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_save, dw_use
    >>> _state.configure(teamsWrkData=str(Path(tempfile.mkdtemp()) / "wrk"))
    >>> _ = dw_save(pd.DataFrame({"REF_AREA": ["AAA", "BBB"], "OBS_VALUE": [1.0, 2.0]}),
    ...             name="dw_ed_edu.csv", sector="ed", kind="wrk")
    >>> print(dw_use(name="dw_ed_edu.csv", sector="ed", kind="wrk").to_string(index=False))
    REF_AREA  OBS_VALUE
         AAA          1
         BBB          2

    A strict column subset:

    >>> list(dw_use(name="dw_ed_edu.csv", sector="ed", kind="wrk", cols=["OBS_VALUE"]).columns)
    ['OBS_VALUE']
    """
    fill_z = _fill_z("dw_use", fill_z)
    record = _record_reads(record)
    if path is None:
        path = dw_resolve_path(name=name, sector=sector, kind=kind)
    path = str(path)

    # Reviewer auto-stage (R v0.4.9).  Opt-in per call (stage=True) or for
    # the session (dw_autostage).  Off by default: read in place as before.
    stage_on = bool(stage) if stage is not None else bool(_state._get("dw_autostage"))
    at = None
    if (stage_on and _state._mode("dw_use") == "reviewer"
            and not path.lower().startswith(("http://", "https://"))):
        resolved = dw_stage(path, overwrite=overwrite)
    else:
        at = _use_at(path, fallback_canonical)
        resolved = _resolve_for_read(path, fallback_canonical=fallback_canonical) if at is None else at["path"]
    # A reviewer or a publisher: is the deposit's file the one of this branch?
    if not _UNLISTED and dw_is_canonical(resolved):
        from .dw_places import _manifest_look
        _manifest_look("dw_use", resolved)

    # Z: integrity check (non-blocking)
    shared = resolved if at is None else at["shared"]
    z_found = None
    if verify_z and shared is not None and dw_is_canonical(shared) and _state._get("dw_z_available"):
        cmp = "sha256" if verify_z == "sha256" else "size"
        res = dw_verify_z(shared, compare=cmp)
        z_found = {"match_sha256": "same", "size_mismatch": "differs", "sha256_mismatch": "differs"}.get(res["status"])
        if res["status"] not in ("match_size", "match_sha256", "no_z_mirror"):
            _warn("USE_COPIES_DIFFER", "dw_use", path=res["path"],
                message=f"Z: integrity check failed: {res['status']}. The Teams file was read; Z: {res.get('z_path')!s}",
                why="the two shared stores should hold the same file; one was not updated, or was changed by hand.",
                fix='find out which copy is right (dw_verify_z() with compare="sha256"), then ask the producer to '
                    "save the file again.")

    fmt = Path(resolved.removesuffix(".gz")).suffix.lower().lstrip(".")
    if fmt == "csv":
        x = _read_csv(resolved, sep=",", cols=cols, **kwargs)
    elif fmt == "tsv":
        x = _read_csv(resolved, sep="\t", cols=cols, **kwargs)
    elif fmt == "txt":
        x = _read_csv(resolved, sep="\t", cols=cols, **kwargs)
    elif fmt in ("xlsx", "xlsm"):
        x = _read_xlsx(resolved, cols=cols, **kwargs)
    elif fmt in ("pkl", "pickle"):
        x = _read_pickle(resolved, **kwargs)
    elif fmt == "dta":
        x = pd.read_stata(resolved, columns=list(cols) if cols else None, **kwargs)
    elif fmt == "parquet":
        x = pd.read_parquet(resolved, columns=list(cols) if cols else None, **kwargs)
    elif fmt == "json":
        x = _read_json(resolved, **kwargs)
    elif fmt in ("yml", "yaml"):
        x = _read_yaml(resolved, **kwargs)
    else:
        supported = "csv, tsv, txt, xlsx, xlsm, pkl, dta, parquet, json, yml, yaml"
        raise _stop("FORMAT_NOT_SUPPORTED", ValueError,
            f"[cso_toolkit.dw_use] Unsupported file extension {fmt!r} "
            f"(path: {resolved}).\n"
            f"  Supported extensions: {supported}\n"
            "  Fix: ensure the file has one of the supported extensions.", path=resolved
        )

    _read_keep(resolved, x, cols, not kwargs, fill_z, record, warned=bool(at and at.get("warned")), z_found=z_found)
    _run_input(resolved)
    return x


# ---------------------------------------------------------------------------
# The files a run reads and fetches
# ---------------------------------------------------------------------------
# While a run is on (dw_run() in R or Stata sets CSO_RUN_DIR), two lists are
# kept in its folder, a line of JSON for each file: inputs.jsonl has every file
# dw_use() read, and fetches.jsonl every file brought in from a source and every
# frozen copy of one that was read. run.json has both. A file the toolkit reads
# for itself (the reference of a comparison, a frozen copy that dw_api_fetch()
# reads) is no input of the step, so _unlisted() keeps it out. The same in R
# (dw_io.R) and Stata (_dw_run_list.ado); parity case run_files_read.

_UNLISTED = 0


@contextlib.contextmanager
def _unlisted() -> Iterator[None]:
    """Read files for the toolkit itself: not listed among the run's inputs."""
    global _UNLISTED
    _UNLISTED += 1
    try:
        yield
    finally:
        _UNLISTED -= 1


#: The SHA-256 of the files read in this session: size, time of change, hash.
_SHA: Dict[str, Any] = {}


def _sha_once(path: str) -> str:
    """The SHA-256 of a file, calculated once in a session.

    It is calculated again when the size or the time of change is another, or
    when the file had just been changed: a second change within the clock's
    step would not show.
    """
    path = _full_path(path)
    st = os.stat(path)
    was = _SHA.get(path)
    if was is not None and was[:2] == (st.st_size, st.st_mtime_ns):
        return str(was[2])
    now = _dt.datetime.now().timestamp()
    sha = _sha256_file(path).lower()
    if st.st_mtime < now - 2:
        _SHA[path] = (st.st_size, st.st_mtime_ns, sha)
    else:
        _SHA.pop(path, None)
    return sha


def _run_dir() -> Optional[str]:
    """The folder of the run that is on, or ``None``."""
    folder = os.environ.get("CSO_RUN_DIR", "")
    return folder if folder and os.path.isdir(folder) else None


def _run_lines(folder: str, name: str, about: Optional[str] = None) -> List[Dict[str, Any]]:
    """One of a run's lists: a dictionary for each line that can be read, or
    only for those that hold the text ``about``."""
    out = []
    try:
        with open(os.path.join(folder, name), encoding="utf-8", errors="replace") as f:
            for line in f:
                if about is not None and about not in line:
                    continue
                try:
                    out.append(json.loads(line))
                except ValueError:
                    continue
    except FileNotFoundError:
        pass
    return [x for x in out if isinstance(x, dict)]


def _run_line(folder: str, name: str, line: Mapping[str, Any]) -> None:
    """Add a line to one of a run's lists."""
    with open(os.path.join(folder, name), "a", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(line, ensure_ascii=False, separators=(",", ":")) + "\n")


def _run_list_failed(fn: str, name: str, path: str, exc: Exception) -> None:
    """Say that a run's list lacks a file; the call itself goes on."""
    _warn("RUN_RECORD_INCOMPLETE", fn, f"{os.path.basename(path)} could not be added to the run's list {name}: {exc}",
          why="the list says which files the run used, and it lacks this one. The file itself was read or saved.",
          fix="check that you can write to the run's folder, then run again if the list matters.")


def _run_node() -> Optional[str]:
    """The node of the plan that is running, or ``None``."""
    return os.environ.get("CSO_RUN_NODE") or None


def _place_name(path: str) -> str:
    """A file's name from the project's folders, the same in every role.

    ``wrk/``, ``raw/``, ``deposit/`` or ``project/`` and the path below that
    folder, whether the file is in the deposit, on Z: or in a reviewer's
    sandbox, so that a producer's list and a reviewer's can be compared.  The
    full path for a file that is in none of them.
    """
    def root(name: str) -> Optional[str]:
        x = _state._get(name)
        return str(x) if x not in (None, "") else None

    home = _in_repo(path)
    if home is not None:
        return str(home["name"])
    at = _swap_root(path, root("dwZDrive"), root("teamsFolderCanonical")) or path
    for word, name in (("wrk", "teamsWrkDataCanonical"), ("wrk", "teamsWrkData"),
                       ("raw", "teamsRawDataCanonical"), ("raw", "teamsRawData"),
                       ("deposit", "teamsFolderCanonical"), ("deposit", "teamsFolder"), ("project", "rootFolder")):
        r = root(name)
        rel = _rel_under(at, r) if r else None
        if rel:
            return f"{word}/{rel}"
    return path


def _full_path(path: Union[str, Path]) -> str:
    """A path as a run's list writes it: whole, with ``/``."""
    p = str(path).replace("\\", "/")
    return p if re.match(r"([A-Za-z]:|/|~)", p) else f"{os.getcwd()}/{p}".replace("\\", "/")


def _run_input(path: Union[str, Path], fn: str = "dw_use") -> None:
    """List a file that :func:`dw_use` read.

    One line for each file, content and node.  The SHA-256 is calculated once
    in a run: a file with the same size and time of change is not read again,
    unless it changed in the second in which it was listed or later.
    """
    folder = _run_dir()
    if folder is None or _UNLISTED:
        return
    path = _full_path(path)
    try:
        now, size, changed, node = _now_iso(), os.path.getsize(path), _stage_mtime_iso(path), _run_node()
        before = [x for x in _run_lines(folder, "inputs.jsonl", os.path.basename(path)) if x.get("path") == path]
        sha = next((x["sha256"] for x in reversed(before) if x.get("bytes") == size and x.get("modified_at") == changed
                    and changed < (x.get("read_at") or "")), None) or _sha_once(path)
        if any(x.get("sha256") == sha and x.get("node") == node for x in before):
            return
        rec = _record_of(path)
        meta = rec["metadata"] if isinstance(rec.get("metadata"), dict) else {}

        def first(*values: Any) -> Optional[str]:
            return next((x for x in values if _str1(x)), None)

        api = first(meta.get("api"))
        _run_line(folder, "inputs.jsonl", {
            "file": _place_name(path), "path": path, "bytes": size, "sha256": sha,
            "recorded_sha256": (first(rec.get("sha256")) or "").lower() or None,
            "saved_at": first(rec.get("written_at")), "saved_by": first(rec.get("user"), rec.get("fetched_by")),
            "fetched_at": first(meta.get("fetched_at"), rec.get("fetched_at")),
            "source": first(meta.get("url"), rec.get("url"), f"{api}/{first(meta.get('fetch_key'))}" if api else None),
            "node": node, "read_at": now, "modified_at": changed, "language": "Python"})
    except (OSError, ValueError) as exc:
        _run_list_failed(fn, "inputs.jsonl", path, exc)


# What a read leaves behind: a record of a file that has none, a line in the
# folder's reads.yml and the section "Files read" of its report (dw_review.py).
# A zip that dw_unzip() extracts is read too. The same in R (dw_io.R) and Stata
# (_dw_read_keep.ado); parity cases read_records and unzip_reads.

def _record_reads(value: Optional[bool] = None, fn: str = "dw_use") -> bool:
    """Whether reads leave a record: ``record``, or the session's
    ``dw_record_reads``, or ``True``."""
    x = _state._get("dw_record_reads") if value is None else value
    if x is None:
        return True
    if isinstance(x, bool):
        return x
    raise ValueError(
        f"[cso_toolkit.{fn}] `{'dw_record_reads' if value is None else 'record'}` must be True or False.\n"
        "  Why: it says whether a read leaves a record of a file that has none.\n"
        "  Fix: use True (the default) or False.")


def _file_columns(path: str, fmt: str) -> Optional[List[str]]:
    """The names of a table's columns, without its rows; ``None`` when they
    cannot be read."""
    try:
        if fmt in ("csv", "tsv", "txt"):
            return [str(c) for c in pd.read_csv(path, sep="," if fmt == "csv" else "\t", nrows=0).columns]
        if fmt in ("xlsx", "xlsm"):
            return [str(c) for c in pd.read_excel(path, nrows=0, engine="openpyxl").columns]
        if fmt == "dta":
            with pd.read_stata(path, iterator=True) as f:
                return list(f.variable_labels())
        if fmt == "parquet":
            import pyarrow.parquet as pq
            return list(pq.read_schema(path).names)
    except Exception:  # noqa: BLE001 - the record says that they are not known
        pass
    return None


def _read_record_text(path: str, sha: str, x: Any, cols: Optional[Sequence[str]], plain: bool, fn: str = "dw_use") -> str:
    """The text of the record that a read makes.

    Who saved the file, and when, is not known, so those fields are empty.
    ``plain`` says that the reader got no options of its own: with them, ``x``
    may be a part of the file.
    """
    fmt = Path(re.sub(r"\.gz$", "", path, flags=re.I)).suffix.lower().lstrip(".")
    schema: Optional[Dict[str, Any]] = None
    if isinstance(x, pd.DataFrame) and plain:
        names = [str(c) for c in x.columns] if not cols else _file_columns(path, fmt)
        if names is not None:
            schema = {"rows": len(x), "cols": len(names), "columns": names}
            if fmt in ("xlsx", "xlsm"):
                schema["sheet"] = 1
    return json.dumps({
        "path": _place_name(path), "format": fmt, "record_origin": "read", "written_at": None, "user": None,
        "dw_mode": _state._mode(fn), "sha256": sha,
        **({"content_sha256": _content_sha256(path)} if _is_workbook(path) else {}), "bytes": os.path.getsize(path),
        "file_modified_at": _stage_mtime_iso(path), "schema": schema, "read_at": _now_iso(), "read_by": _current_user(),
        "read_with": _written_with(),
        "note": f"Made by {fn}() for a file that had no record: who saved the file, when and from what is not known.",
    }, indent=2, ensure_ascii=False) + "\n"


def _read_keep(path: str, x: Any, cols: Optional[Sequence[str]], plain: bool, fill: str, record: bool, warned: bool = False,
               z_found: Optional[str] = None, fn: str = "dw_use") -> None:
    """Keep what a read of a file of the deposit says about it.

    Never stops: the data were read.  In a session without a mode, nothing.
    ``warned``: the read said already that the file is not the recorded one.
    ``z_found``: what the read found on Z: (``_reads_note``).  ``fn``: the
    function that read the file: ``dw_use``, or ``dw_unzip`` for a zip.
    """
    from . import dw_review
    from .dw_publish import _OFFICE

    mode = _state._mode(fn)
    if mode is None:
        return
    if _UNLISTED or not record:
        if mode == "reviewer":
            dw_review._reads_note(path, fill, z_found=z_found, fn=fn)
        return

    def failed(what: str, exc: Exception) -> None:
        _warn("USE_RECORD_NOT_WRITTEN", fn, path=path,
              message=f"{what} of {os.path.basename(path)} could not be written: {exc}. The file itself was read.",
              why="a folder that cannot be written to, or another program that holds the file.",
              fix="check the folder, then read the file again; or pass record=False." if fn == "dw_use"
              else "check the folder, then call again; or set dw_record_reads to False.")

    def put(file: str, text: str) -> None:
        os.makedirs(os.path.dirname(file), exist_ok=True)
        Path(file).write_bytes(text.encode("utf-8"))

    def side(p: Any) -> str:
        return f"{p}.provenance.json"

    state, sha, by_zip = "none", None, False
    try:
        path = _full_path(path)
        sha = _sha_once(path)
        at = _two_places(path)
        here = at["teams"] is not None and os.path.isfile(at["teams"])
        found = next((p for p in [side(path)] + ([side(at["teams"])] if here else []) if os.path.isfile(p)), None)
        own: Optional[str] = None       # where a reviewer's or a publisher's record goes
        if found is None and here and mode != "producer":
            with _quiet():
                folder = dw_review._dir(fn, "record of the read")
            if folder is not None:
                own = f"{str(folder).rstrip('/')}/{at['folder']}/read/{at['key']}.json"
                if os.path.isfile(own):
                    found = own
        if found is not None:
            try:
                rec = json.loads(Path(found).read_text(encoding="utf-8"))
            except (OSError, ValueError):
                rec = None
            by_read = _made_by_read(rec)
            said = (_str1(rec.get("sha256")) or "").lower() if isinstance(rec, dict) else ""
            state = "read" if by_read else "found"
            checked = not _OFFICE.search(path) or (_is_workbook(path) and isinstance(rec, dict) and _str1(rec.get("content_sha256")))
            if checked and _fits_record(path, rec, sha) == "no" and said not in _sha256_eol_variants(path):
                state = "differs"
                if not warned:
                    _warn("USE_FILE_CHANGED", fn, path=path,
                          message=f"{os.path.basename(path)} is not the file its record describes: the SHA-256 differs. The data were read.",
                          why="the file was changed after its record was written.",
                          fix=(f"find out who changed it; if the new file is the right one, delete the record an earlier read made ({found}) "
                               "and read it again." if by_read else "find out who changed it; the producer can save it again."))
            if state == "found":
                by_zip = dw_review._reads_by_zip(rec, at["teams"], mode)
        elif mode == "producer" and here and (_rel_under(path, at["teams"]) == "" or
                                              (_in_repo(path) is not None and _sha_once(at["teams"]) == sha)):
            text = _read_record_text(path, sha, x, cols, plain, fn)
            put(side(at["teams"]), text)
            # In a project that sets `places`, the repository has the record too.
            home = _use_home(at["teams"])
            if home is not None:
                put(side(home), text)
            state = "read"
            z = at["z"]
            if (at["z_state"] == "here" and z is not None and os.path.isfile(z) and not os.path.exists(side(z))
                    and os.path.getsize(z) == os.path.getsize(path) and _sha256_file(z).lower() == sha):
                put(side(z), text)
        elif own is not None:
            put(own, _read_record_text(path, sha, x, cols, plain, fn))
            state = "read"
    except Exception as exc:  # noqa: BLE001 - see the docstring
        failed("The record", exc)
    dw_review._reads_note(path, fill if mode == "reviewer" else "none",
                          read={"mode": mode, "sha": sha, "state": state, "failed": failed, "by_zip": by_zip}, z_found=z_found, fn=fn)


def _age_days(at: Any) -> Optional[int]:
    """The whole days since a fetch time as records hold it, or ``None``."""
    t = _parse_iso(at)
    return None if t is None else max(0, (_dt.datetime.now(_dt.timezone.utc) - t).days)


def _run_fetch(fn: str, path: Union[str, Path], status: str, api: Optional[str] = None, fetch_key: Optional[str] = None,
               url: Optional[str] = None, rec: Optional[Mapping[str, Any]] = None,
               chosen: bool = False) -> Optional[Dict[str, Any]]:
    """List a file that was fetched, or a frozen copy that was read.

    Every fetch is listed (``status`` ``fetched``, ``new``, ``same`` or
    ``replaced``).  A ``frozen`` copy is listed once for each node that reads
    it, and not at all after this run's own fetch of it.  Returns ``None``
    outside a run; else ``mine`` (the line), ``before`` (the lines that were
    there) and ``seen`` (whether they have this content).
    """
    folder = _run_dir()
    if folder is None:
        return None
    path = _full_path(path)
    try:
        rec = _record_of(path) if rec is None else rec
        meta = rec["metadata"] if isinstance(rec.get("metadata"), dict) else {}
        sha = _sha256_file(path).lower()
        at = _str1(rec.get("fetched_at")) or _str1(meta.get("fetched_at")) or _str1(rec.get("written_at"))
        live = status != "frozen"
        by = _current_user() if live else _str1(rec.get("user")) or _str1(rec.get("fetched_by"))
        mine = {"api": api, "fetch_key": fetch_key, "file": _place_name(path), "url": url, "bytes": os.path.getsize(path),
                "sha256": sha, "fetched_at": at, "fetched_by": by, "age_days": _age_days(at), "chosen": bool(chosen),
                "status": status, "function": fn, "node": _run_node(), "language": "Python"}
        before = _run_lines(folder, "fetches.jsonl")

        def name(x: Mapping[str, Any]) -> Any:
            return (x["api"], x.get("fetch_key")) if x.get("api") else x.get("file")

        same = [x for x in before if name(x) == name(mine) and x.get("sha256") == sha]
        if live or not any(x.get("node") == mine["node"] for x in same):
            _run_line(folder, "fetches.jsonl", mine)
        return {"mine": mine, "before": before, "seen": bool(same)}
    except (OSError, ValueError) as exc:
        _run_list_failed(fn, "fetches.jsonl", path, exc)
        return None


# ---------------------------------------------------------------------------
# dw_stage — reviewer auto-stage with hash guard
# ---------------------------------------------------------------------------

def _stage_mtime_iso(path: Union[str, Path]) -> str:
    """File mtime as a record writes it: UTC, whole seconds, ending in ``Z``."""
    ts = int(Path(path).stat().st_mtime // 1)
    return _iso(_dt.datetime.fromtimestamp(ts, _dt.timezone.utc))


def dw_stage(path: Union[str, Path], overwrite: bool = False) -> str:
    """Stage a canonical input into the reviewer's sandbox, hash-verified.

    Python port of R's ``dw_stage()``.  Reviewer mode only; in any other
    mode it returns ``path`` unchanged with no I/O.

    ``path`` may be the sandbox path or the canonical path a sector
    conductor builds; either way the sandbox target is derived from it.
    The source is Z: when it holds the file, else Teams.

    * **First stage** (no sandbox copy): when Z: and Teams both hold the
      file their sha256 must agree, else ``RuntimeError`` (CANONICAL
      INTEGRITY).  The file is copied to ``<path>.dw_stage.tmp``,
      hash-checked, and renamed into place (one retry, then
      ``RuntimeError``, COPY INTEGRITY), and the sidecar
      ``<path>.staged.json`` is written.
    * **Later runs**: the copy is not repeated.  A missing sidecar, a
      sidecar of another ``type``, or a sandbox file whose sha256 no
      longer matches the sidecar raises ``RuntimeError`` (SANDBOX DRIFT).
      When the source's size or mtime changed and its sha256 differs,
      a ``UserWarning`` (UPSTREAM CHANGED) is issued and the sandbox is
      NOT refreshed: rolling inputs forward is the reviewer's decision.
    * ``overwrite=True`` re-copies from the source unconditionally.
    * A target that is still inside the canonical deposit or its Z: copy
      after the canonical-to-sandbox mapping (a session that does not
      redirect ``teamsFolder`` to the sandbox, or a Z: path) raises
      ``PermissionError`` before any I/O (#226).

    The sidecar schema is the R one, so a file staged in R verifies in
    Python and vice versa.

    Parameters
    ----------
    path
        Sandbox or canonical path of the input.
    overwrite
        Re-copy from the canonical source even if a staged copy exists.

    Returns
    -------
    str
        The normalised sandbox path (``path`` unchanged outside reviewer
        mode).

    Examples
    --------
    A reviewer session whose sandbox, Teams and Z: folders are made here:

    >>> import tempfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state
    >>> root = Path(tempfile.mkdtemp())
    >>> for side in ("teams", "z"):
    ...     _ = (root / side / "ed").mkdir(parents=True)
    ...     _ = (root / side / "ed" / "dw_ed_edu.csv").write_text("REF_AREA,OBS_VALUE\\nAAA,1\\n")
    >>> sandbox, teams = str(root / "sandbox"), str(root / "teams")
    >>> _state.configure(dw_mode="reviewer", dwZDrive=str(root / "z"), dw_z_available=True,
    ...                  teamsFolder=sandbox, teamsFolderCanonical=teams,
    ...                  teamsRawData=sandbox, teamsRawDataCanonical=teams,
    ...                  teamsWrkData=sandbox, teamsWrkDataCanonical=teams)

    The first call copies the canonical file into the sandbox; later calls
    check its hash.

    >>> p = dw_stage(root / "teams" / "ed" / "dw_ed_edu.csv")
    >>> Path(p).parts[-3:]
    ('sandbox', 'ed', 'dw_ed_edu.csv')
    >>> Path(p).read_text()
    'REF_AREA,OBS_VALUE\\nAAA,1\\n'
    """
    if _state._mode("dw_stage") != "reviewer":
        return str(path)

    sandbox_path = _dw_canonical_to_sandbox(path)
    # #226: the mapping does not apply when the session does not redirect
    # the path's root to the sandbox (a hand-built reviewer session where
    # teamsFolder == teamsFolderCanonical, for a path outside the Raw/Wrk
    # roots), nor to a Z: path.  The target is then the canonical deposit
    # or its Z: copy, and staging would write there (copy the Teams file
    # onto itself and leave a .staged.json beside it).  Stop before any
    # I/O.  dw_is_canonical() counts dwZDrive paths too.
    if dw_is_canonical(sandbox_path):
        raise _stop("WRITE_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_stage] Refusing to stage '{Path(sandbox_path).name}': "
            "the target is inside the canonical deposit or its Z: copy.\n"
            f" Target: {sandbox_path}\n"
            " Why: dw_stage copies into the reviewer's sandbox, and this path "
            "does not map to one, so staging would write into the deposit.\n"
            " Fix: redirect teamsFolder, teamsRawData and teamsWrkData to the "
            "sandbox in reviewer mode (the standard profile does), or pass the "
            "sandbox path.", path=sandbox_path
        )
    mirrors = _dw_remote_mirrors(sandbox_path)
    src_candidates = {k: mirrors.get(k) for k in ("z", "teams")}
    # A source that is the target itself is no source (#226).
    src_candidates = {k: v for k, v in src_candidates.items()
                      if v and _normalize(v) != _normalize(sandbox_path)}
    sidecar = sandbox_path + ".staged.json"
    name = Path(sandbox_path).name

    def short(h: Optional[str]) -> str:
        return h[:12] if h else "<na>"

    def sha(f: str) -> Optional[str]:
        try:
            return _sha256_file(f)
        except OSError:
            return None

    def first_src() -> Optional[tuple]:
        for k in ("z", "teams"):
            p = src_candidates.get(k)
            if p and Path(p).is_file():
                return p, k
        return None

    Path(sandbox_path).parent.mkdir(parents=True, exist_ok=True)
    needs_copy = not Path(sandbox_path).exists() or bool(overwrite)

    if needs_copy:
        src = first_src()
        if src is None:
            looked = "\n        ".join(dict.fromkeys([sandbox_path, *src_candidates.values()]))
            raise _stop("FILE_NOT_FOUND", FileNotFoundError,
                f"[cso_toolkit.dw_stage] '{name}' not found in sandbox, Z:, or Teams.\n"
                f" Looked: {looked}\n"
                " Fix: ask the producer to deposit this input, or remount "
                "the missing canonical drive.", path=sandbox_path
            )
        src_path, src_root = src
        z_p, t_p = src_candidates.get("z"), src_candidates.get("teams")
        if z_p and t_p and Path(z_p).is_file() and Path(t_p).is_file():
            zsha, tsha = sha(z_p), sha(t_p)
            if zsha and tsha and zsha != tsha and not _same_record(z_p, t_p):
                raise _stop("FILE_DIFFERS", RuntimeError,
                    f"[cso_toolkit.dw_stage] CANONICAL INTEGRITY: Z: and Teams "
                    f"disagree for '{name}'.\n"
                    f" Z={short(zsha)} Teams={short(tsha)}\n"
                    " Fix: re-deposit the canonical artifact on whichever "
                    "mirror is stale and re-stage; the producer's deposit "
                    "pipeline must converge Z: and Teams before any reviewer reads.", path=sandbox_path
                )
        src_sha = sha(src_path)
        # Atomic copy: stage to a temp file, check its hash, then replace.
        # os.replace overwrites an existing target on Windows too, so the
        # forced re-stage needs no separate remove (R needs one).
        # A failed copy (disk full, antivirus lock, source gone) counts as a
        # failed attempt, as R's file.copy() returning FALSE does: retry
        # once, then stop with COPY INTEGRITY, never leaving the temp file.
        # copyfile (not copy2) gives the sandbox a fresh mtime, as R does.
        tmp_path = sandbox_path + ".dw_stage.tmp"

        def drop_tmp() -> None:
            try:
                Path(tmp_path).unlink(missing_ok=True)
            except OSError:
                pass

        ok_copy = False
        try:
            for attempt in (1, 2):
                drop_tmp()
                try:
                    shutil.copyfile(src_path, tmp_path)
                    if sha(tmp_path) == src_sha:
                        os.replace(tmp_path, sandbox_path)
                        ok_copy = True
                        break
                except OSError:
                    pass
                drop_tmp()
                if attempt == 1:
                    _log.info("[dw_stage] copy mismatch for %s -- retrying once ...", name)
        finally:
            drop_tmp()
        if not ok_copy:
            raise _stop("COPY_DAMAGED", RuntimeError,
                f"[cso_toolkit.dw_stage] COPY INTEGRITY: sandbox copy of '{name}' "
                f"does not match source after re-copy (src {short(src_sha)} != "
                f"sandbox {short(sha(sandbox_path))}).\n"
                f" Fix: investigate the filesystem between {src_root.upper()} "
                "and the sandbox (disk full / antivirus / permission); re-stage "
                "with overwrite=True once the filesystem is healthy.", path=sandbox_path
            )
        try:
            version: Optional[str] = dw_toolkit_version()
        except Exception:  # noqa: BLE001
            version = None
        record = {
            "type": "dw_stage",
            "source": src_path,
            "source_root": src_root,
            "sha256": src_sha,
            "size": Path(src_path).stat().st_size,
            "mtime": _stage_mtime_iso(src_path),
            "staged_at": _now_iso(),
            "dw_toolkit_version": version,
        }
        Path(sidecar).write_text(json.dumps(record, indent=2), encoding="utf-8")
        _log.info("[dw_stage] %s staged from %s + copy verified (sha256 %s)",
                  name, src_root.upper(), short(src_sha))
        return sandbox_path

    # ---- later run, overwrite=False: verify, do NOT re-copy ----
    if not Path(sidecar).exists():
        raise _stop("RECORD_NOT_READABLE", RuntimeError,
            f"[cso_toolkit.dw_stage] '{name}' present in sandbox but has no "
            f"archived hash sidecar at {sidecar}.\n"
            " Fix: re-stage with overwrite=True to establish the baseline.", path=sandbox_path
        )
    try:
        sc: Optional[dict] = json.loads(Path(sidecar).read_text(encoding="utf-8"))
        if not isinstance(sc, dict):
            sc = None
    except (OSError, ValueError):
        sc = None
    # A missing `type` is tolerated (sidecars from the v0.4.5-dev era).
    if sc is not None and sc.get("type") and sc.get("type") != "dw_stage":
        raise _stop("RECORD_NOT_READABLE", RuntimeError,
            f"[cso_toolkit.dw_stage] sidecar at {sidecar} has type='{sc['type']}' "
            "(expected 'dw_stage').\n"
            " Fix: re-stage with overwrite=True to refresh -- the sidecar was "
            "likely written by another tool (e.g. dw_save) and shouldn't be "
            "interpreted as a dw_stage archive.", path=sandbox_path
        )
    live = sha(sandbox_path)
    if sc is None or live is None or live != sc.get("sha256"):
        archived = sc.get("sha256") if sc else None
        raise _stop("FILE_DIFFERS", RuntimeError,
            f"[cso_toolkit.dw_stage] SANDBOX DRIFT: '{name}' no longer matches "
            f"its archived hash (archived {short(archived)} != live {short(live)}).\n"
            " The staged copy was modified out of band.\n"
            " Fix: re-stage with overwrite=True to restore the canonical "
            "version, or investigate which tool wrote to the sandbox before "
            "re-running the review.", path=sandbox_path
        )
    # Upstream drift: size + mtime fast path, sha256 only on change.
    src = first_src()
    if src is not None:
        src_path, src_root = src
        st_size = Path(src_path).stat().st_size
        # Compared as times: a sidecar written before v0.21.0 has the mtime in
        # local time with its offset.
        if st_size != sc.get("size", -1) or _parse_iso(sc.get("mtime")) != _parse_iso(_stage_mtime_iso(src_path)):
            if sha(src_path) != sc.get("sha256"):
                _warn("STAGE_SOURCE_CHANGED", "dw_stage", path=str(src_path),
                    message=f"UPSTREAM CHANGED: '{name}' on {src_root.upper()} differs from the staged copy, "
                            "which is the one read.",
                    why="the file was deposited again after you staged it. It is not refreshed by itself, so that a "
                        "reviewer decides when an input moves.",
                    fix="stage it again with overwrite=True to read the new version.")
    _log.info("[dw_stage] verified staged copy of %s", name)
    return sandbox_path


# ---------------------------------------------------------------------------
# dw_compare — added / removed / changed
# ---------------------------------------------------------------------------

def _norm_str(s: pd.Series) -> pd.Series:
    """Coerce to string, trim, normalise missing-equivalents to ``""``.

    Floats are written as R's ``as.character()`` writes them, with 15
    significant digits, so ``2020.0`` reads ``"2020"`` and matches an integer
    or text ``2020`` on the other side (#399).
    """
    if pd.api.types.is_float_dtype(s):
        out = s.map(lambda x: format(x, ".15g") if pd.notna(x) else "").astype(object)
    else:
        out = s.astype(str)
    # Every Unicode space is trimmed, and only these five spellings are
    # missing: "nan" and "None" are text, since "None" can be a category
    # (#320). A real NaN or None is still missing, by the line after.
    out = out.str.strip(_WS_CHARS)
    out = out.where(~out.isin({"NA", "N/A", "NULL", "."}), "")
    out = out.where(~s.isna(), "")
    return out


def _dw_compare_numeric(a: pd.Series, b: pd.Series) -> bool:
    """Whether a value column is compared as numbers when the caller names none.

    It holds numbers on both sides, or on one with no value at all on the other.
    """
    def number(s: pd.Series) -> bool:
        return pd.api.types.is_numeric_dtype(s) and not pd.api.types.is_bool_dtype(s)
    return ((number(a) and number(b)) or (number(a) and bool(b.isna().all()))
            or (number(b) and bool(a.isna().all())))


def _dw_compare_keys_problem(current, reference, by: Sequence[str]) -> Optional[dict]:
    """What is wrong with the ``by`` keys of a comparison, if anything (#455).

    Every ``by`` column must be in both sides, and the keys must be unique
    in each after the folding :func:`dw_compare` applies (:func:`_norm_str`),
    since that is what it merges on. One row whose keys are all empty is a
    key like any other; two such rows repeat it. A side that is not a
    DataFrame is not checked. Returns ``None`` or a dict with ``kind``
    (``"no_by"``, ``"missing"`` or ``"duplicated"``), ``what``, ``lines``,
    ``why`` and ``fix``, worded as R's ``.dw_compare_keys_problem()``.
    """
    if not by or any((not isinstance(b, str)) or b == "" for b in by):
        return {"kind": "no_by", "what": "no `by` columns were given", "lines": [],
                "why": "a comparison needs the columns that identify a row.",
                "fix": 'pass `by`, the key columns of the output, such as '
                       '["REF_AREA", "INDICATOR", "TIME_PERIOD"].'}
    sides = [(name, x) for name, x in (("current", current), ("the reference", reference))
             if isinstance(x, pd.DataFrame)]
    gone = [(name, [b for b in by if b not in x.columns]) for name, x in sides]
    gone = [(name, g) for name, g in gone if g]
    if gone:
        return {"kind": "missing", "what": "the `by` columns are not all in both files",
                "lines": [f"missing from {name}: {', '.join(g)}" for name, g in gone],
                "why": "a key without them would match rows that are not the same (#455).",
                "fix": "pass in `by` the columns that identify a row in both files."}
    lines = []
    for name, x in sides:
        keys = pd.DataFrame({b: _norm_str(x[b]).to_numpy() for b in by})
        dup = keys.duplicated()
        n = int(dup.sum())
        if not n:
            continue
        i = int(dup.to_numpy().nonzero()[0][0])
        first = keys.iloc[i]
        example = ", ".join(f'{b} = "{first[b]}"' for b in by)
        on = int((keys == first).all(axis=1).sum())
        what = "1 row repeats a key" if n == 1 else f"{n} rows repeat a key"
        lines.append(f"in {name}, {what}; for example {example} is on {on} rows")
    if not lines:
        return None
    return {"kind": "duplicated", "what": "the `by` keys are not unique", "lines": lines,
            "why": "with a key on several rows, the join pairs each of them with each "
                   "row of that key on the other side, so the counts are wrong, and on "
                   "a large file the join can run out of memory (#455).",
            "fix": "add to `by` the columns that tell those rows apart (dw_isid() "
                   "checks a key), or remove the repeated rows."}


def dw_compare(
    current: Optional[Union[pd.DataFrame, str, Path]],
    reference: Optional[Union[pd.DataFrame, str, Path]],
    by: Sequence[str],
    value_cols: Optional[Sequence[str]] = None,
    numeric_value_cols: Optional[Sequence[str]] = None,
    tol: float = 1e-5,
    label: str = "compare",
    write_report_to: Optional[Union[str, Path]] = None,
    diagnose: bool = False,
    report: bool = False,
    unit_col: Optional[str] = None,
    base_units: Optional[Sequence[str]] = None,
    group_col: Optional[str] = None,
    level_names: Sequence[str] = ("units", "aggregates"),
    max_lines: int = 1000,
    refresh: bool = True,
) -> dict:
    """Compare a current dataset against a reference.

    Three-way comparison of two data frames keyed on ``by``, returning the
    rows added on the current side, removed on the reference side, and
    value-changed rows on the intersection.  Numeric value columns use a
    tolerance-based equality; string columns normalise to strings trimmed
    of every Unicode space, with the missing-equivalents (``""``, ``"NA"``,
    ``"N/A"``, ``"NULL"``, ``"."``) folded to ``""``; ``"nan"`` and
    ``"None"`` are text (#320).

    Parameters
    ----------
    current
        ``pd.DataFrame`` or path to a file (passed through :func:`dw_use`).
        An empty frame or ``None`` warns: every reference row then reports
        as removed.  A frame with no columns (``pd.DataFrame()``) counts as
        ``None`` and takes the other side's columns.
    reference
        Same as ``current``.  An empty frame, ``None``, or a path to a file
        that is missing is a first deposit: a warning, and every current row
        reports as added (as in R).  A file that is there but cannot be read
        stops the comparison (see Raises).
    by
        Key columns; one string is one column, as in R. Each must be in
        both sides, and together they must identify the rows of each side
        after the folding above; one row whose keys are all empty is a key
        like any other. Otherwise the comparison stops (see Raises).
    value_cols
        Columns to value-compare.  Default ``None`` = all non-key columns
        present on both sides.
    numeric_value_cols
        Subset of ``value_cols`` to compare as numbers, within ``tol``; the
        others are compared as text. ``None`` (default) takes the columns that
        hold numbers on both sides, as Stata does. ``[]`` compares every column
        as text.
    tol
        Numeric tolerance.
    label
        Label used in the summary row and report filenames.
    write_report_to
        Directory to write ``<label>_summary.csv``,
        ``<label>_added_rows.csv``, ``<label>_removed_rows.csv``,
        ``<label>_changed_rows.csv`` (and, with ``diagnose=True``,
        ``<label>_profile.txt``).
    diagnose
        ``True`` adds ``"profile"``, from :func:`dw_profile_diff`: which
        columns differ, how far the numeric values moved, and which key
        values the changed, added and removed rows concentrate on; and
        prints it. Default ``False``.
    report
        ``True`` adds ``"report"``, the detailed report: the counts, the
        columns that differ, the changes of each numeric column by size
        and, with ``unit_col``, every unit that differs. With
        ``write_report_to`` it is also written as ``<label>_compare.md``,
        and its lines by unit as ``<label>_by_unit.csv``. R and Stata write
        the same Markdown file, byte for byte. Default ``False``.
    unit_col
        With ``report``, the key column that names the unit of a row, such
        as the area. The report then lists each unit with a changed, added
        or removed row: how many rows, and the median and the largest
        relative change of the first column of ``numeric_value_cols``.
    base_units
        With ``unit_col``, the codes of the base units, such as the
        countries; every other code is an aggregate. The report then has a
        section for each of the two levels. ``None`` (default) puts every
        unit in one level.
    group_col
        With ``unit_col``, a second key column to break each unit down by,
        such as the indicator.
    level_names
        Two names: the level of the units in ``base_units`` (of every unit,
        without ``base_units``) and the level of the others. Default
        ``("units", "aggregates")``.
    max_lines
        The most lines a table by unit shows in the report;
        ``report["cells"]`` and the CSV file keep every line. Default 1000.
    refresh
        With ``report`` and ``write_report_to``, ``True``, the default,
        writes the report again; ``False`` keeps a report that is there, and
        the files beside it, and says so. The comparison is made and
        returned either way.

    Returns
    -------
    dict
        Keys ``"summary"``, ``"added"``, ``"removed"``, ``"changed"``; with
        ``diagnose=True`` also ``"profile"``; with ``report=True`` also
        ``"report"``, a dict of the frames ``"counts"`` (``rows``, ``n``),
        ``"columns"`` (``column``, ``n_changed``), ``"bands"`` (``column``,
        ``band``, ``n``), ``"levels"``, ``"units"`` and ``"cells"`` (``None``
        without ``unit_col``; ``cells`` has ``level``, ``unit``, ``status``,
        ``group``, ``rows``, ``median_rel``, ``max_rel``), and ``"text"``,
        the lines of the Markdown report.

    Notes
    -----
    In the report, a relative change is
    ``abs(current - reference) / abs(reference)``; it is not measured where
    the reference is 0 or either value is not a number. Each size band
    holds its lower limit. A percentage is rounded half up: two decimals
    below 10%, one below 100%, none above, and ``<0.01%`` for a change that
    would print as 0.00%. Units, statuses (changed, added, removed) and
    groups are listed in that order, the codes by their code points.
    ``text`` holds no date, path or user name, so the same data give the
    same lines. The file has, below its title, a header that ``text`` leaves
    out: who produced the reference and when, in which language and with
    which version of the toolkit, read from the record beside the file
    (``not recorded`` when ``reference`` is a DataFrame or has no record);
    in a reviewer's session, who reviewed it and when; and the mode.

    Raises
    ------
    ValueError
        When both ``current`` and ``reference`` are ``None`` (or a missing
        reference with no current); when ``by`` is empty; when a ``by``
        column is missing from either side (the message names it and lists
        each side's columns); when the ``by`` keys are not unique in either
        side (it names the side, how many rows repeat a key and one such
        key); or when both are paths that resolve to the same file (#111):
        in reviewer mode a sandbox path is read network-first from the
        canonical deposit, so
        ``dw_compare(sandbox_path, canonical_path)`` would compare the
        deposit with itself and report a false "0 changed". Pass
        ``current`` as a DataFrame. Also when ``reference`` is a path to a
        file that exists but cannot be read (:func:`dw_use` fails on it, or
        it reads with no columns): until #320 any such file was a first
        deposit, so a damaged deposit reported every current row as added.

    Examples
    --------
    >>> import pandas as pd
    >>> current = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "CCC"], "OBS_VALUE": [1.0, 2.5, 3.0]})
    >>> reference = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "DDD"], "OBS_VALUE": [1.0, 2.0, 4.0]})

    One row added (CCC), one removed (DDD), one changed (BBB):

    >>> res = dw_compare(current, reference, by=["REF_AREA"], value_cols=["OBS_VALUE"])
    >>> res["summary"][["added", "removed", "changed"]].values.tolist()
    [[1, 1, 1]]
    >>> res["changed"]["REF_AREA"].tolist()
    ['BBB']
    """
    if isinstance(current, (str, Path)) and isinstance(reference, (str, Path)):
        def _res(p):
            try:
                with _quiet():
                    return _resolve_for_read(str(p), True)
            except Exception:  # noqa: BLE001 -- unreadable: the normal path reports it
                return None
        rc, rr = _res(current), _res(reference)
        if _same_file(rc, rr):
            why = (f"in {_state._mode('dw_compare')} mode dw_use() reads a sandbox path network-first from the "
                   "canonical deposit, so the new output was replaced by the deposited one."
                   if _state._reads_deposit("dw_compare") else "both arguments point at one file.")
            raise ValueError(
                "[cso_toolkit.dw_compare] `current` and `reference` resolve to the same file, so "
                "the comparison would report no change whatever the data:\n"
                f"  current:   {current}\n  reference: {reference}\n  resolved:  {rc}\n"
                f"  Why: {why}\n"
                "  Fix: read the new data yourself and pass it as a DataFrame, e.g. "
                f"dw_compare(current=pd.read_csv({str(current)!r}), reference={str(reference)!r}, ...)."
            )
    if current is not None and not isinstance(current, pd.DataFrame):
        with _unlisted():
            current = dw_use(current)
    # The file the reference comes from, whose record names the producer in
    # the report.
    ref_file = None
    if report and write_report_to is not None and isinstance(reference, (str, Path)):
        try:
            with _quiet():
                ref_file = _resolve_for_read(str(reference), True)
        except Exception:  # noqa: BLE001 -- missing or unreadable: said below
            ref_file = None
    # The reference (the deposited "old" side) is absent on a first producer
    # run: a missing file becomes None, warned below as a first deposit, as
    # in R (step 4, decision 6). A file that is there but cannot be read
    # stops, as does one that reads with no columns: treating it as a first
    # deposit would report every current row as added (#320).
    ref_missing = None
    if reference is not None and not isinstance(reference, pd.DataFrame):
        ref_path = str(reference)

        def _unreadable(why: str) -> ValueError:
            return ValueError(
                "[cso_toolkit.dw_compare] the reference file exists but cannot be "
                "read, so there is nothing to compare against:\n"
                f"  reference: {ref_path}\n  Why: {why}\n"
                "  Only a missing reference is a first deposit.\n"
                "  Fix: repair or replace the file, or point `reference` at the "
                "deposited one."
            )
        try:
            with _expecting("FILE_NOT_FOUND"), _unlisted():
                reference = dw_use(reference)
        except FileNotFoundError as exc:
            ref_missing = exc.dw["message"] if isinstance(exc, DwError) else str(exc)
            reference = None
        except Exception as exc:  # noqa: BLE001 -- any other read failure
            raise _unreadable(str(exc)) from exc
        if isinstance(reference, pd.DataFrame) and reference.shape[1] == 0:
            raise _unreadable("it reads with no columns, as an empty (zero-byte) file does.")

    # A frame with no columns (pd.DataFrame()) carries nothing to compare
    # on: treat it as None, so it takes the other side's columns below.
    if isinstance(current, pd.DataFrame) and current.shape[1] == 0:
        current = None
    if isinstance(reference, pd.DataFrame) and reference.shape[1] == 0:
        reference = None

    if current is None and reference is None:
        raise ValueError(
            "[cso_toolkit.dw_compare] both `current` and `reference` are "
            "empty -- nothing to compare.\n"
            "  Fix: load the new data into `current` (and deposit/point at "
            "a reference) first."
        )

    # An empty or absent side makes added/removed misleading (all removed or
    # all added), so say so rather than report a mass delta silently.
    def _empty(z) -> bool:
        return z is None or (isinstance(z, pd.DataFrame) and len(z) == 0)

    if _empty(current):
        _warn("COMPARE_CURRENT_EMPTY", "dw_compare",
            message="`current` is empty: every `reference` row reports as removed.",
            why="no data is in memory to compare, most often because an earlier step produced none.",
            fix="pass the recomputed rows in `current` (a DataFrame), and check the step that makes them.")
    if _empty(reference):
        why = f" (no file: {ref_missing})" if ref_missing else ""
        _warn("COMPARE_REFERENCE_EMPTY", "dw_compare",
            message=f"`reference` is empty{why}: every `current` row reports as added.",
            why="it is treated as a first deposit: there is nothing to compare with.",
            fix="nothing, for a first deposit. Otherwise check that the reference file is there and can be read.")

    # A None side becomes a 0-row frame with the other side's columns.
    if current is None:
        current = reference.iloc[0:0].copy()
    if reference is None:
        reference = current.iloc[0:0].copy()

    common = [c for c in current.columns if c in reference.columns]
    # Every `by` column in both sides, and keys that identify the rows of
    # each: a column left out, or a key on several rows, would match rows
    # that are not the same, and a many-to-many merge can outgrow the memory
    # (#455).
    if isinstance(by, str):
        by = [by]
    by = list(by) if by is not None else []
    problem = _dw_compare_keys_problem(current, reference, by)
    if problem is not None:
        lines = list(problem["lines"])
        if problem["kind"] == "missing":
            def _cols(x: pd.DataFrame) -> str:
                n = [str(c) for c in x.columns]
                return ", ".join(n[:8]) + (", ..." if len(n) > 8 else "")
            lines += [f"columns of current: {_cols(current)}",
                      f"columns of the reference: {_cols(reference)}"]
        body = (":\n  " + "\n  ".join(lines)) if lines else "."
        text = (f"[cso_toolkit.dw_compare] {problem['what']}{body}\n"
                f"  Why: {problem['why']}\n"
                f"  Fix: {problem['fix']}")
        if problem["kind"] == "duplicated":
            raise _stop("KEYS_NOT_UNIQUE", ValueError, text)
        raise ValueError(text)

    if value_cols is None:
        value_cols = [c for c in common if c not in by]
    else:
        value_cols = [c for c in value_cols if c in common]
    # The profile measures the drift of the columns the caller names.
    measured = [c for c in ([] if numeric_value_cols is None else numeric_value_cols) if c in value_cols]
    numeric_value_cols = measured if numeric_value_cols is not None else [
        c for c in value_cols if _dw_compare_numeric(current[c], reference[c])]

    # The report's settings, checked before the comparison is made.
    if isinstance(level_names, str):
        level_names = [level_names]
    level_names = list(level_names) if level_names is not None else []
    if base_units is not None and not isinstance(base_units, str):
        base_units = list(base_units)
    rp = _dw_compare_report_problem(bool(report), by, unit_col, base_units, group_col, level_names, max_lines,
                                    refresh)
    if rp is not None:
        raise ValueError(f"[cso_toolkit.dw_compare] {rp['what']}\n  Why: {rp['why']}\n  Fix: {rp['fix']}")

    # Normalise common columns
    cur = current.copy()
    ref = reference.copy()
    for c in common:
        cur[c] = _norm_str(cur[c])
        ref[c] = _norm_str(ref[c])

    # Anti-joins via indicator merge
    added = (cur.merge(ref[by].assign(_present=True), on=by, how="left")
                .query("_present.isna()", engine="python")
                .drop(columns=["_present"]))
    removed = (ref.merge(cur[by].assign(_present=True), on=by, how="left")
                  .query("_present.isna()", engine="python")
                  .drop(columns=["_present"]))

    # Inner join with suffixes on value columns
    joined = ref[by + list(value_cols)].merge(
        cur[by + list(value_cols)], on=by, how="inner",
        suffixes=("_reference", "_current"),
    )

    def _values_equal(a: pd.Series, b: pd.Series, is_numeric: bool) -> pd.Series:
        both_missing = (a == "") & (b == "")
        if is_numeric:
            an = pd.to_numeric(a, errors="coerce")
            bn = pd.to_numeric(b, errors="coerce")
            both_num = an.notna() & bn.notna()
            num_eq = both_num & ((an == bn) | ((an - bn).abs() <= tol))
            both_str = an.isna() & bn.isna()
            str_eq = both_str & (a == b)
            return both_missing | num_eq | str_eq
        return both_missing | (a == b)

    for vc in value_cols:
        joined[f"changed_{vc}"] = ~_values_equal(
            joined[f"{vc}_reference"], joined[f"{vc}_current"],
            is_numeric=vc in numeric_value_cols,
        )

    changed_mask = joined[[c for c in joined.columns if c.startswith("changed_")]].any(axis=1)
    changed = joined[changed_mask]

    summary = pd.DataFrame([{
        "label": label,
        "reference_rows": len(reference),
        "current_rows": len(current),
        "row_delta": len(current) - len(reference),
        "added": len(added),
        "removed": len(removed),
        "changed": len(changed),
        "completed_at": _dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
    }])

    # With refresh=False a report that exists is kept, and with it the files
    # written beside it, which belong to the same comparison (#615).
    if write_report_to is not None and report and not refresh:
        kept = Path(write_report_to) / f"{label}_compare.md"
        if kept.is_file():
            print(f"[cso_toolkit.dw_compare] `refresh` is False: kept the report that was there, "
                  f"and the files beside it: {kept}")
            write_report_to = None
    if write_report_to is not None:
        out = Path(write_report_to)
        out.mkdir(parents=True, exist_ok=True)
        summary.to_csv(out / f"{label}_summary.csv", index=False)
        added.to_csv(out / f"{label}_added_rows.csv", index=False)
        removed.to_csv(out / f"{label}_removed_rows.csv", index=False)
        changed.to_csv(out / f"{label}_changed_rows.csv", index=False)
    result = {"summary": summary, "added": added, "removed": removed, "changed": changed}
    if diagnose:
        result["profile"] = dw_profile_diff(result, by=by, numeric_value_cols=measured)
        if result["profile"]["text"]:
            print(f"[cso_toolkit.dw_compare] {label} profile:\n" + "\n".join(result["profile"]["text"]))
        if write_report_to is not None:
            (Path(write_report_to) / f"{label}_profile.txt").write_text(
                "\n".join(result["profile"]["text"]) + "\n", encoding="utf-8")
    if report:
        result["report"] = _dw_compare_report(
            cur, ref, added, removed, joined, by, list(value_cols), numeric_value_cols, tol, label,
            unit_col, base_units, group_col, level_names, int(max_lines))
        if write_report_to is not None:
            # The same bytes on every system: UTF-8, line feeds.
            # The header goes below the title, in the file only.
            text = result["report"]["text"]
            text = [*text[:2], *_report_header(ref_file), "", *text[2:]]
            (Path(write_report_to) / f"{label}_compare.md").write_bytes(
                ("\n".join(text) + "\n").encode("utf-8"))
            cells = result["report"]["cells"]
            if cells is not None and len(cells):
                cells.to_csv(Path(write_report_to) / f"{label}_by_unit.csv", index=False)
    return result


def _dw_compare_report_problem(report: bool, by: Sequence[str], unit_col: Any, base_units: Any,
                               group_col: Any, level_names: Sequence[Any],
                               max_lines: Any, refresh: Any = True) -> Optional[dict]:
    """What is wrong with the settings of dw_compare()'s report, or ``None``."""
    def one(x: Any) -> bool:
        return isinstance(x, str) and x != ""

    if not isinstance(refresh, bool):
        return {"what": "`refresh` must be `True` or `False`.",
                "why": "it says whether a report that exists is written again.",
                "fix": "leave it out to write the report again, or pass `refresh=False` to keep it."}
    if not report:
        if not refresh:
            return {"what": "`refresh` is about the report, and `report` is not `True`.",
                    "why": "without the report it would be ignored without a message.",
                    "fix": "add `report=True`, or leave it out."}
        if unit_col is None and base_units is None and group_col is None:
            return None
        return {"what": "`unit_col`, `base_units` and `group_col` describe the report, and `report` is not `True`.",
                "why": "without the report they would be ignored without a message.",
                "fix": "add `report=True`, or leave them out."}
    if unit_col is None:
        if base_units is None and group_col is None:
            return None
        return {"what": "`base_units` and `group_col` need `unit_col`.",
                "why": "they split and break down the units, and no column names the unit.",
                "fix": 'name the column in `unit_col`, as `unit_col="REF_AREA"`.'}
    for nm, x in (("unit_col", unit_col), ("group_col", group_col)):
        if x is None:
            continue
        if not one(x) or x not in by:
            return {"what": f"`{nm}` must be one of the `by` columns ({', '.join(by)}).",
                    "why": "a row is counted under the unit its key names; a column that is not in the key "
                           "can differ between the two sides.",
                    "fix": f"pass one key column in `{nm}`."}
    if group_col is not None and group_col == unit_col:
        return {"what": "`group_col` is the same column as `unit_col`.",
                "why": "the breakdown would repeat the unit.",
                "fix": "pass another key column in `group_col`, or leave it out."}
    if base_units is not None and (isinstance(base_units, str)
                                   or not all(isinstance(u, str) for u in base_units)):
        return {"what": "`base_units` must be a list of codes, each a string.",
                "why": "the codes are matched with the values of `unit_col`, which are compared as text.",
                "fix": 'pass the codes as text, as `base_units=["AAA", "BBB"]`.'}
    if (len(level_names) != 2 or not all(one(x) for x in level_names)
            or level_names[0] == level_names[1]):
        return {"what": "`level_names` must be two different names.",
                "why": "the first names the units in `base_units` (or every unit, without it), the second the others.",
                "fix": 'pass, for example, `level_names=("countries", "aggregates")`.'}
    if isinstance(max_lines, bool) or not isinstance(max_lines, (int, float)) or max_lines != max_lines \
            or max_lines < 1:
        return {"what": "`max_lines` must be 1 or more.",
                "why": "it is the number of lines a table of the report shows.",
                "fix": "pass `max_lines=1000`, the default, or another positive number."}
    return None


def _dw_compare_report(current: pd.DataFrame, reference: pd.DataFrame, added: pd.DataFrame,
                       removed: pd.DataFrame, joined: pd.DataFrame, by: Sequence[str],
                       value_cols: Sequence[str], numeric_value_cols: Sequence[str], tol: float,
                       label: str, unit_col: Optional[str], base_units: Optional[Sequence[str]],
                       group_col: Optional[str], level_names: Sequence[str], max_lines: int) -> dict:
    """The detailed report of a dw_compare() comparison.

    Builds what ``dw_compare(report=True)`` returns as ``"report"``. R and
    Stata write the same lines, so every number is formatted by a rule all
    three can follow.
    """
    nan = float("nan")

    def big(x: Any) -> str:
        return f"{int(x):,}"

    def pct(z: float, status: str) -> str:
        # A change that was not measured reads "n/a" for a changed row, and
        # is left empty for an added or removed one, which has no change.
        if z != z:
            return "n/a" if status == "changed" else ""
        # Rounded half up by hand, so that R, Python and Stata print one
        # text for a value that lies halfway.
        p = z * 100
        if p < 0.005:
            return "<0.01%"
        if p < 10:
            return f"{math.floor(p * 100 + 0.5) / 100:.2f}%"
        if p < 100:
            return f"{math.floor(p * 10 + 0.5) / 10:.1f}%"
        return f"{int(math.floor(p + 0.5)):,}%"

    def esc(x: Any) -> str:
        return re.sub(r"[\r\n]+", " ", str(x)).replace("|", "\\|")

    def code(x: Any) -> str:
        return "`" + esc(x) + "`"

    def cap1(t: str) -> str:
        return t[:1].upper() + t[1:]

    def flag(vc: str) -> pd.Series:
        return joined[f"changed_{vc}"].astype(bool)

    def rel_of(vc: str, sel: pd.Series) -> pd.Series:
        rv = pd.to_numeric(joined.loc[sel, f"{vc}_reference"], errors="coerce").astype(float)
        cv = pd.to_numeric(joined.loc[sel, f"{vc}_current"], errors="coerce").astype(float)
        ok = rv.notna() & cv.notna() & (rv.abs() != math.inf) & (cv.abs() != math.inf) & (rv.abs() > 1e-9)
        return ((cv - rv).abs() / rv.abs()).where(ok)

    def med(x: pd.Series) -> float:
        # The middle value, or the mean of the two middle ones.
        v = sorted(float(z) for z in x if z == z)
        n = len(v)
        if not n:
            return nan
        return v[n // 2] if n % 2 else (v[n // 2 - 1] + v[n // 2]) / 2

    def top(x: pd.Series) -> float:
        v = [float(z) for z in x if z == z]
        return max(v) if v else nan

    any_changed = pd.Series(False, index=joined.index)
    for vc in value_cols:
        any_changed = any_changed | flag(vc)
    n_changed = int(any_changed.sum())
    counts = pd.DataFrame({
        "rows": ["reference", "current", "same", "changed", "added", "removed"],
        "n": [len(reference), len(current), len(joined) - n_changed, n_changed, len(added), len(removed)]})

    tally = [(vc, int(flag(vc).sum())) for vc in value_cols]
    tally = sorted([t for t in tally if t[1] > 0], key=lambda t: (-t[1], t[0]))
    columns = pd.DataFrame({"column": [t[0] for t in tally], "n_changed": [t[1] for t in tally]})

    band_names = ["Under 0.01%", "0.01% to 0.1%", "0.1% to 1%", "1% to 10%", "10% and over",
                  "Not measured (the reference is 0 or not a number)"]
    band_rows = []
    for vc in [c for c in numeric_value_cols if c in set(columns["column"])]:
        rel = rel_of(vc, flag(vc))
        # Each band holds its lower limit and not its upper one.
        n = [int((rel < 1e-4).sum()), int(((rel >= 1e-4) & (rel < 1e-3)).sum()),
             int(((rel >= 1e-3) & (rel < 1e-2)).sum()), int(((rel >= 1e-2) & (rel < 1e-1)).sum()),
             int((rel >= 1e-1).sum()), int(rel.isna().sum())]
        band_rows += [(vc, b, k) for b, k in zip(band_names, n)]
    bands = pd.DataFrame(band_rows, columns=["column", "band", "n"])

    tol_txt = ("%.12f" % tol).rstrip("0").rstrip(".")
    text = [f"# Comparison report: {esc(label)}", "",
            "- Key: " + ", ".join(code(k) for k in by),
            f"- Columns compared: {big(len(value_cols))}",
            f"- Columns compared as numbers, with a tolerance of {tol_txt}: "
            + (", ".join(code(c) for c in numeric_value_cols) if numeric_value_cols else "none")]
    if unit_col is not None:
        text.append(f"- Unit column: {code(unit_col)}")
        if group_col is not None:
            text.append(f"- Breakdown column: {code(group_col)}")
    count_names = ["In the reference", "In the current data", "Same on both sides", "Changed",
                   "Added (only in the current data)", "Removed (only in the reference)"]
    text += ["", "## Counts", "", "| Rows | Count |", "|---|---:|"]
    text += [f"| {nm} | {big(k)} |" for nm, k in zip(count_names, counts["n"])]
    text += ["", "## Columns that differ", ""]
    if len(columns):
        text += ["| Column | Changed rows |", "|---|---:|"]
        text += [f"| {code(c)} | {big(k)} |" for c, k in zip(columns["column"], columns["n_changed"])]
    else:
        text.append("No column differs.")
    for vc in list(dict.fromkeys(bands["column"])):
        b = bands[bands["column"] == vc]
        text += ["", f"## Size of the changes in {code(vc)}", "", "Relative to the reference value.", "",
                 "| Change | Rows |", "|---|---:|"]
        text += [f"| {nm} | {big(k)} |" for nm, k in zip(b["band"], b["n"])]

    levels_tbl = units = cells = None
    if unit_col is not None:
        measured = next((c for c in numeric_value_cols if c in value_cols), None)
        rel = pd.Series(nan, index=joined.index, dtype=float)
        if measured is not None:
            sel = flag(measured)
            rel.loc[sel] = rel_of(measured, sel)

        def grp(df: pd.DataFrame) -> list:
            return [""] * len(df) if group_col is None else df[group_col].astype(str).tolist()

        ch = joined[any_changed]
        rows = pd.DataFrame({
            "unit": ch[unit_col].astype(str).tolist() + added[unit_col].astype(str).tolist()
                    + removed[unit_col].astype(str).tolist(),
            "group": grp(ch) + grp(added) + grp(removed),
            "status": ["changed"] * len(ch) + ["added"] * len(added) + ["removed"] * len(removed),
            "rel": rel[any_changed].tolist() + [nan] * (len(added) + len(removed))})
        status_order = {"changed": 0, "added": 1, "removed": 2}

        def summarise(keys: list) -> pd.DataFrame:
            out = []
            for k, part in rows.groupby(keys, sort=False):
                k = k if isinstance(k, tuple) else (k,)
                out.append(tuple(k) + (len(part), med(part["rel"]), top(part["rel"])))
            return pd.DataFrame(out, columns=keys + ["rows", "median_rel", "max_rel"])

        cells = summarise(["unit", "status", "group"])
        by_unit = summarise(["unit", "status"])
        ref_units = reference[unit_col].astype(str).value_counts()
        cur_units = current[unit_col].astype(str).value_counts()
        all_units = sorted(set(ref_units.index) | set(cur_units.index))

        def n_status(st: str) -> list:
            tb = rows.loc[rows["status"] == st, "unit"].value_counts()
            return [int(tb.get(u, 0)) for u in all_units]

        base = set(base_units) if base_units is not None else None
        units = pd.DataFrame({
            "unit": all_units,
            "level": [level_names[0] if base is None or u in base else level_names[1] for u in all_units],
            "reference_rows": [int(ref_units.get(u, 0)) for u in all_units],
            "current_rows": [int(cur_units.get(u, 0)) for u in all_units],
            "changed": n_status("changed"), "added": n_status("added"), "removed": n_status("removed")})
        units["same"] = units["reference_rows"] - units["removed"] - units["changed"]
        level_of = dict(zip(units["unit"], units["level"]))
        lv = [level_names[0]] if base is None else list(level_names)
        levels_tbl = pd.DataFrame([{
            "level": lev,
            "units_reference": int((u["reference_rows"] > 0).sum()),
            "units_current": int((u["current_rows"] > 0).sum()),
            "same": int(u["same"].sum()), "changed": int(u["changed"].sum()),
            "added": int(u["added"].sum()), "removed": int(u["removed"].sum())}
            for lev in lv for u in [units[units["level"] == lev]]])
        if len(lv) > 1:
            text += ["", "## Levels", "",
                     "| Level | Units in the reference | Units in the current data | Same | Changed | Added | Removed |",
                     "|---|---:|---:|---:|---:|---:|---:|"]
            text += [f"| {esc(r.level)} | {big(r.units_reference)} | {big(r.units_current)} | {big(r.same)} | "
                     f"{big(r.changed)} | {big(r.added)} | {big(r.removed)} |" for r in levels_tbl.itertuples()]

        def name_list(x: list) -> str:
            if len(x) > 50:
                return ", ".join(esc(u) for u in x[:50]) + f", and {big(len(x) - 50)} more"
            return ", ".join(esc(u) for u in x)

        def table_of(tb: pd.DataFrame, with_group: bool) -> list:
            if not len(tb):
                return []
            recs = sorted(tb.to_dict("records"),
                          key=lambda r: (r["unit"], status_order[r["status"]], r["group"] if with_group else ""))
            shown = recs[:max_lines]
            if with_group:
                out = [f"| {esc(unit_col)} | Status | {esc(group_col)} | Rows | Median change | Largest change |",
                       "|---|---|---|---:|---:|---:|"]
                out += [f"| {esc(r['unit'])} | {r['status']} | {esc(r['group'])} | {big(r['rows'])} | "
                        f"{pct(r['median_rel'], r['status'])} | {pct(r['max_rel'], r['status'])} |" for r in shown]
            else:
                out = [f"| {esc(unit_col)} | Status | Rows | Median change | Largest change |",
                       "|---|---|---:|---:|---:|"]
                out += [f"| {esc(r['unit'])} | {r['status']} | {big(r['rows'])} | "
                        f"{pct(r['median_rel'], r['status'])} | {pct(r['max_rel'], r['status'])} |" for r in shown]
            if len(recs) > max_lines:
                out += ["", f"The first {big(max_lines)} of {big(len(recs))} lines."]
            return out

        def of_level(tb: pd.DataFrame, lev: str) -> pd.DataFrame:
            return tb[[level_of[u] == lev for u in tb["unit"]]] if len(tb) else tb

        for lev in lv:
            u = units[units["level"] == lev]
            differs = u.loc[(u["changed"] + u["added"] + u["removed"]) > 0, "unit"].tolist()
            text += ["", f"## {cap1(lev)} that differ", ""]
            if not differs:
                text.append(f"No row of the {esc(lev)} differs ({big(len(u))} units).")
                continue
            text.append(f"Units with a row that differs: {big(len(differs))} of {big(len(u))}.")
            only_cur = u.loc[u["reference_rows"] == 0, "unit"].tolist()
            only_ref = u.loc[u["current_rows"] == 0, "unit"].tolist()
            if only_cur:
                text += ["", f"Only in the current data ({big(len(only_cur))}): {name_list(only_cur)}."]
            if only_ref:
                text += ["", f"Only in the reference ({big(len(only_ref))}): {name_list(only_ref)}."]
            if measured is not None:
                text += ["", f"The changes are those of {code(measured)}, relative to the reference value."]
            text += [""] + table_of(of_level(by_unit, lev), False)
            if group_col is not None:
                text += ["", f"### {cap1(lev)} that differ, by {code(group_col)}", ""]
                text += table_of(of_level(cells, lev), True)
        if len(cells):
            cells["level"] = [level_of[u] for u in cells["unit"]]
            cells["_s"] = cells["status"].map(status_order)
            cells = (cells.sort_values(["unit", "_s", "group"], kind="stable")
                     [["level", "unit", "status", "group", "rows", "median_rel", "max_rel"]]
                     .reset_index(drop=True))
        else:
            cells = pd.DataFrame(columns=["level", "unit", "status", "group", "rows", "median_rel", "max_rel"])
    return {"counts": counts, "columns": columns, "bands": bands, "levels": levels_tbl, "units": units,
            "cells": cells, "text": text}


def _same_file(a: Optional[str], b: Optional[str]) -> bool:
    """Are two resolved paths the same file? (``None`` never is.)"""
    if not a or not b:
        return False
    na, nb = _normalize(a), _normalize(b)
    if os.name == "nt":
        return na.lower() == nb.lower()
    return na == nb


def dw_profile_diff(cmp: Mapping[str, Any], by: Sequence[str],
                    numeric_value_cols: Optional[Sequence[str]] = None,
                    top_n: int = 5) -> dict:
    """Profile where a :func:`dw_compare` mismatch comes from (#111).

    Mirror of R ``dw_profile_diff()``, lifted from DW-Production's
    ``.dw_diff_profile()``: turns "36,334 changed" into which columns
    differ, how far the numeric values moved and which key values the
    changes concentrate on.

    Returns
    -------
    dict
        ``columns`` (``column``, ``n_changed``), ``magnitude`` (``column``,
        ``abs_q50`` ... ``abs_max``, ``rel_q50`` ... ``rel_max``, over the
        rows where that column changed), ``keys`` (``key``, ``value``,
        ``n``, ``pct`` among the changed rows), ``added`` and ``removed``
        (``key``, ``value``, ``n``), and ``text`` (the printable lines).

    Examples
    --------
    >>> import pandas as pd
    >>> current = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "CCC"], "OBS_VALUE": [1.0, 2.5, 3.0]})
    >>> reference = pd.DataFrame({"REF_AREA": ["AAA", "BBB", "DDD"], "OBS_VALUE": [1.0, 2.0, 4.0]})
    >>> cmp = dw_compare(current, reference, by=["REF_AREA"], numeric_value_cols=["OBS_VALUE"])
    >>> prof = dw_profile_diff(cmp, by=["REF_AREA"], numeric_value_cols=["OBS_VALUE"])
    >>> print("\\n".join(prof["text"]))
      diff columns: OBS_VALUE(1)
      OBS_VALUE |abs| q50/q90/q99/max: 0.5 / 0.5 / 0.5 / 0.5 | rel: 0.25 / 0.25 / 0.25 / 0.25
      changed by REF_AREA (1 distinct): BBB(100%)
      added rows by key -- REF_AREA: CCC(1)
      removed rows by key -- REF_AREA: DDD(1)
    """
    import numpy as np

    def q(x):
        x = x[np.isfinite(x)]
        if not len(x):
            return [float("nan")] * 4
        return [float(v) for v in np.quantile(x, [0.5, 0.9, 0.99, 1.0])]

    def fmt(vals):
        return " / ".join("n/a" if v != v else f"{v:.3g}" for v in vals)

    def top(df, k, n):
        vc = df[k].astype(str).value_counts()
        vc = vc.sort_values(ascending=False, kind="stable").head(n)
        return pd.DataFrame({"key": k, "value": vc.index.tolist(), "n": vc.astype(int).tolist()})

    ch = cmp.get("changed")
    columns = pd.DataFrame({"column": pd.Series(dtype=str), "n_changed": pd.Series(dtype=int)})
    magnitude = pd.DataFrame({"column": pd.Series(dtype=str)})
    keys = pd.DataFrame({"key": pd.Series(dtype=str), "value": pd.Series(dtype=str),
                         "n": pd.Series(dtype=int), "pct": pd.Series(dtype=float)})
    text = []
    if isinstance(ch, pd.DataFrame) and len(ch):
        flags = [c for c in ch.columns if c.startswith("changed_")]
        tally = [(f[len("changed_"):], int(ch[f].fillna(False).astype(bool).sum())) for f in flags]
        tally = sorted([t for t in tally if t[1] > 0], key=lambda t: -t[1])
        columns = pd.DataFrame(tally, columns=["column", "n_changed"])
        if tally:
            text.append("  diff columns: " + " ".join(f"{c}({n})" for c, n in tally))
        mrows = []
        for vc in [c for c in (numeric_value_cols or []) if c in set(columns["column"])]:
            rc, cc = f"{vc}_reference", f"{vc}_current"
            if rc not in ch.columns or cc not in ch.columns:
                continue
            sel = ch[f"changed_{vc}"].fillna(False).astype(bool)
            rv = pd.to_numeric(ch.loc[sel, rc], errors="coerce").to_numpy(dtype=float)
            cv = pd.to_numeric(ch.loc[sel, cc], errors="coerce").to_numpy(dtype=float)
            ad = np.abs(cv - rv)
            with np.errstate(divide="ignore", invalid="ignore"):
                rel = np.where(np.abs(rv) > 1e-9, ad / np.abs(rv), np.nan)
            qa, qr = q(ad), q(rel)
            mrows.append({"column": vc, "abs_q50": qa[0], "abs_q90": qa[1], "abs_q99": qa[2],
                          "abs_max": qa[3], "rel_q50": qr[0], "rel_q90": qr[1], "rel_q99": qr[2],
                          "rel_max": qr[3]})
            text.append(f"  {vc} |abs| q50/q90/q99/max: {fmt(qa)} | rel: {fmt(qr)}")
        if mrows:
            magnitude = pd.DataFrame(mrows)
        krows = []
        for k in [k for k in by if k in ch.columns]:
            t = top(ch, k, top_n)
            t["pct"] = (100 * t["n"] / len(ch)).round(1)
            krows.append(t)
            n_distinct = ch[k].astype(str).nunique()
            text.append(f"  changed by {k} ({n_distinct} distinct): "
                        + " ".join(f"{v}({p:g}%)" for v, p in zip(t["value"], t["pct"])))
        if krows:
            keys = pd.concat(krows, ignore_index=True)

    def side(nm):
        df = cmp.get(nm)
        empty = pd.DataFrame({"key": pd.Series(dtype=str), "value": pd.Series(dtype=str),
                              "n": pd.Series(dtype=int)})
        if not isinstance(df, pd.DataFrame) or not len(df):
            return empty
        parts = [top(df, k, top_n) for k in by if k in df.columns]
        if not parts:
            return empty
        out = pd.concat(parts, ignore_index=True)
        text.append(f"  {nm} rows by key -- " + " | ".join(
            f"{g['key'].iloc[0]}: " + ",".join(f"{v}({n})" for v, n in zip(g["value"], g["n"]))
            for _, g in out.groupby("key", sort=False)))
        return out

    added, removed = side("added"), side("removed")
    return {"columns": columns, "magnitude": magnitude, "keys": keys,
            "added": added, "removed": removed, "text": text}


# ---------------------------------------------------------------------------
# dw_merge — Stata-style merge
# ---------------------------------------------------------------------------

def dw_merge(
    x: pd.DataFrame,
    using: Union[pd.DataFrame, str, Path],
    by: Sequence[str],
    how: str = "m:1",
    **kwargs: Any,
) -> pd.DataFrame:
    """Stata-style merge with cardinality assertion.

    Thin wrapper around ``pd.DataFrame.merge(how="left")`` that warns
    when the actual cardinality of ``by`` on the left or right side
    disagrees with the declared ``how``.  Inspired by Stata's
    ``merge m:1 / 1:1 / 1:m / m:m``.

    Parameters
    ----------
    x
        Left-hand data frame.
    using
        Right-hand data frame, OR a path passed through :func:`dw_use`.
    by
        Join keys.
    how
        One of ``"m:1"``, ``"1:1"``, ``"1:m"``, ``"m:m"``.
    **kwargs
        Passed to ``pd.DataFrame.merge``.

    Returns
    -------
    pd.DataFrame
        A column in both sides that is not a key comes back twice, with the
        suffixes ``_x`` (from ``x``) and ``_y`` (from ``using``), as in R and
        Stata.  Pass ``suffixes`` to choose others.

    Warns
    -----
    UserWarning
        When the observed cardinality of ``by`` on either side disagrees
        with the declared ``how``.

    Raises
    ------
    ValueError
        When ``how`` is not one of ``"m:1"`` / ``"1:1"`` / ``"1:m"`` /
        ``"m:m"``.

    Examples
    --------
    >>> import pandas as pd
    >>> obs = pd.DataFrame({"REF_AREA": ["AAA", "AAA", "BBB"], "TIME_PERIOD": [2020, 2021, 2020],
    ...                     "OBS_VALUE": [1.0, 2.0, 3.0]})
    >>> regions = pd.DataFrame({"REF_AREA": ["AAA", "BBB"], "region": ["North", "South"]})

    Many observations per country, one region per country:

    >>> print(dw_merge(obs, regions, by=["REF_AREA"], how="m:1").to_string(index=False))
    REF_AREA  TIME_PERIOD  OBS_VALUE region
         AAA         2020        1.0  North
         AAA         2021        2.0  North
         BBB         2020        3.0  South
    """
    if how not in ("m:1", "1:1", "1:m", "m:m"):
        raise ValueError(
            f"[cso_toolkit.dw_merge] `how` must be one of "
            "'m:1', '1:1', '1:m', 'm:m'; "
            f"got {how!r}.\n"
            "  Fix: pass the Stata-style cardinality string matching your "
            "data — most commonly 'm:1' (left has many rows, right has one "
            "per key, e.g. attaching country metadata)."
        )
    y = dw_use(using) if not isinstance(using, pd.DataFrame) else using

    x_dup = x[list(by)].duplicated().any()
    y_dup = y[list(by)].duplicated().any()
    expected_x = how in ("m:1", "m:m")
    expected_y = how in ("1:m", "m:m")
    if bool(x_dup) != expected_x:
        _warn("MERGE_HOW_DIFFERS", "dw_merge",
            message=f"left-side duplicates on `by` ({','.join(by)}) do not match how={how!r}: "
                    f"the left side has {'repeated keys' if x_dup else 'no repeated keys'}.",
            why="a key that is repeated where one row is expected multiplies the rows of the result." if x_dup
                else "the merge is not of the kind `how` names; the result is right, the description is not.",
            fix="check that `by` names every key column; or pass the `how` that describes the data.")
    if bool(y_dup) != expected_y:
        _warn("MERGE_HOW_DIFFERS", "dw_merge",
            message=f"right-side duplicates on `by` ({','.join(by)}) do not match how={how!r}: "
                    f"the right side has {'repeated keys' if y_dup else 'no repeated keys'}.",
            why="a key that is repeated where one row is expected multiplies the rows of the result." if y_dup
                else "the merge is not of the kind `how` names; the result is right, the description is not.",
            fix="check that `by` names every key column; or pass the `how` that describes the data.")

    return x.merge(y, on=list(by), how="left", **kwargs)
