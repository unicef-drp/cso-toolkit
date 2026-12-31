"""What a reviewer's ``dw_save()`` says about the deposit.

In reviewer mode :func:`cso_toolkit.dw_save` writes to the sandbox, never to
the deposit.  It then checks the file it wrote against the deposited file of
the same place:

``same``
    the two files have the same bytes;
``same rows``
    the bytes differ, the rows and the columns do not (the rows compared by
    key);
``differs``
    the bytes differ, and the rows or the columns differ, or the rows were
    not compared;
``not deposited``
    the deposit has no such file;
``not checked``
    the file could not be checked here: the deposit's folder is not on this
    machine (a library that is not synced), or the deposited file has no
    provenance record and could not be hashed (too large, or unreadable), or
    its record holds no SHA-256 and the file is not there.

The deposited file is not read when it has a provenance record
(``<file>.provenance.json``, which ``dw_save()`` writes beside every file it
deposits): the record holds its SHA-256, its rows, its key columns and the
user who deposited it.

When the session sets ``dw_records_dir`` (``_state.configure``), each check is
also written into a review file, ``<dw_records_dir>/<folder>/review.yml``,
one per folder of the working data, one entry per file.  The only date in
the file is the deposit's, and it holds no path, so a rerun with the same result leaves it byte for byte as it was.
It names the producer (from the deposit's record) and the reviewer (the user
of the session) of each file.  It covers the parts of the folder its entries
are in (a vintage's subfolder, or ``.`` for the folder's own files): the
deposited files of those parts that were not rerun are listed
(``not_rerun``), and the deposit's other parts too (``not_covered``).  An
entry stays while its file is in the sandbox.  The reviewer's report,
``report_reviewer.md``, is made from its entries, beside it, and says when the
review was made.

A file that is ``same`` or ``same rows`` is also looked for on Z:, at the same
path below ``dwZDrive``.  If it is not there, the deposit's file and its record
are copied to Z:, and the record there gets the block ``z_copy``: who added the
copy, when and why (``REVIEW_Z_FILLED``).  Nothing on Z: is replaced: another
file or another record there warns (``REVIEW_Z_DIFFERS``), and so does a copy
that cannot be made (``REVIEW_Z_NOT_FILLED``).  The entry's line ``z`` says what
Z: has, and the verdict does not depend on it.  Only :func:`dw_replace_z`
replaces a copy on Z:, for the one file it is given.

The same as R's ``dw_review.R``: the same statuses, lines and file bytes.
"""

from __future__ import annotations

import contextlib
import datetime as _dt
import io
import json
import os
import re
import shutil
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Type, Union

from . import _state
from .dw_project import _current_user, _git_info, _iso, _now_iso, _parse_iso, _sha256_file, _str1, _where
from .dw_warnings import _LOG, _made_by_read, _quiet, _stop, _warn

__all__: List[str] = ["dw_replace_z"]

_STATUSES = ("same", "same rows", "differs", "not deposited", "not checked")
_SIDE = ".provenance.json"

#: The defaults of ``dw_review_hash_max`` (1 GiB) and
#: ``dw_review_compare_max`` (200 MiB), as R's options of the same names.
_HASH_MAX = 2 ** 30
_COMPARE_MAX = 200 * 1024 ** 2


def _target(path: Any) -> Optional[Dict[str, str]]:
    """Where a sandbox file's deposited counterpart is.

    ``None`` when ``path`` is not under a sandbox root that has a canonical
    root of its own; else ``ref`` (the deposited path), ``root`` (``"wrk"``
    or ``"raw"``), ``canon_root`` (the canonical root), ``canon_folder``,
    ``sandbox_folder`` (the same folder in the sandbox), ``folder`` (the
    first folder under the root, or ``"_root"``) and ``key`` (the path under
    that folder).
    """
    from .dw_io import _normalize, _rel_under

    roots = (("wrk", _state._get("teamsWrkData"), _state._get("teamsWrkDataCanonical")),
             ("raw", _state._get("teamsRawData"), _state._get("teamsRawDataCanonical")))
    for root, local, canon in roots:
        if not (local and canon):
            continue
        ln = _normalize(local).rstrip("/")
        cn = _normalize(canon).rstrip("/")
        rel = _rel_under(path, local)
        if _rel_under(local, canon) == "" or not rel:
            continue
        parts = rel.split("/")
        one = len(parts) == 1
        return {"ref": f"{cn}/{rel}", "root": root, "canon_root": cn,
                "canon_folder": cn if one else f"{cn}/{parts[0]}",
                "sandbox_folder": ln if one else f"{ln}/{parts[0]}",
                "folder": "_root" if one else parts[0],
                "key": rel if one else "/".join(parts[1:])}
    return None


def _str(x: Any) -> Optional[str]:
    """A record's field as one non-empty string, or ``None``."""
    return x if isinstance(x, str) and x != "" else None


def _int(x: Any) -> Optional[int]:
    """A row count as one whole number, or ``None``."""
    if isinstance(x, bool) or not isinstance(x, (int, float)):
        return None
    if x != x or x < 0 or x != int(x):
        return None
    return int(x)


def _side(path: str, made_by_read: bool = False) -> Optional[Dict[str, Any]]:
    """The provenance record beside a file, or ``None``; one that a read made
    is none, unless ``made_by_read``."""
    f = f"{path}{_SIDE}"
    if not os.path.isfile(f):
        return None
    try:
        with open(f, encoding="utf-8") as fh:
            rec = json.load(fh)
    except (OSError, ValueError):
        return None
    return rec if isinstance(rec, dict) and (made_by_read or not _made_by_read(rec)) else None


def _keys_of(x: Any) -> List[str]:
    if isinstance(x, str):
        return [x] if x else []
    if isinstance(x, (list, tuple)):
        return [str(k) for k in x if k is not None]
    return []


def _check(path: Any, rows: Optional[int] = None,
           isid: Optional[Sequence[str]] = None,
           sha: Optional[str] = None) -> Optional[Dict[str, Any]]:
    """Check the file a reviewer's ``dw_save()`` wrote against the deposit.

    ``None`` when there is nothing to check against (no canonical root for
    this path); else the record: ``folder``, ``key``, ``root``, ``status``,
    ``producer``, ``reviewer``, ``deposited`` and ``reviewed`` (each
    ``sha256`` and ``rows``), and ``rows`` (``added``, ``removed``,
    ``changed``) when the rows were compared.
    """
    target = _target(path)
    if target is None:
        return None
    path = str(path)
    ref = target["ref"]
    # The hash of the file just written: the one this save computed, else its
    # bytes are read.  Never the record beside it, which an earlier save
    # leaves in place when this one writes none (provenance=False, or a
    # record that could not be written).
    cur_sha = _str(sha) or _sha256_file(path)
    # "why" and "canon_root" are for the line dw_save() says, and
    # "sandbox_folder" for the review file's entries; the file keeps none of
    # them.
    rec: Dict[str, Any] = {
        "folder": target["folder"], "key": target["key"], "root": target["root"],
        "canon_folder": target["canon_folder"], "canon_root": target["canon_root"],
        "sandbox_folder": target["sandbox_folder"],
        "status": "not deposited", "why": None,
        "producer": None, "reviewer": _str(_current_user()),
        "deposited": {"sha256": None, "rows": None, "at": None},
        "reviewed": {"sha256": cur_sha.lower(), "rows": _int(rows)}, "rows": None, "columns": None,
    }
    # The deposit's own folder is not on this machine (a library that is not
    # synced): nothing here says whether the file was deposited.
    if not os.path.isdir(target["canon_root"]):
        rec["status"], rec["why"] = "not checked", "no deposit"
        return rec
    dep = _side(ref)
    ref_there = os.path.isfile(ref)
    if not ref_there and dep is None:
        return rec
    dep = dep or {}

    rec["producer"] = _str(dep.get("user"))
    schema = dep.get("schema")
    rec["deposited"]["rows"] = _int(schema.get("rows")) if isinstance(schema, dict) else None
    rec["deposited"]["at"] = _str(dep.get("written_at"))
    ref_sha = _str(dep.get("sha256"))
    hash_max = _state._get("dw_review_hash_max", _HASH_MAX)
    if ref_sha is None and not ref_there:
        rec["why"] = "no file"
    elif ref_sha is None and os.path.getsize(ref) > hash_max:
        rec["why"] = "too large"
    elif ref_sha is None:
        # No record of the deposited file: its bytes are read to hash them.
        try:
            ref_sha = _sha256_file(ref)
        except OSError:
            rec["why"] = "unreadable"
    if ref_sha is None:
        rec["status"] = "not checked"
        return rec
    rec["deposited"]["sha256"] = ref_sha.lower()
    if rec["deposited"]["sha256"] == rec["reviewed"]["sha256"]:
        rec["status"] = "same"
        return rec

    # The bytes differ.  The rows may still be the same (another order of
    # rows, another way of writing a number): compare them by key when that
    # is cheap.
    rec["status"] = "differs"
    keys = _keys_of(isid) or _keys_of(dep.get("isid"))
    ext = Path(path).suffix.lower().lstrip(".")
    compare_max = _state._get("dw_review_compare_max", _COMPARE_MAX)
    small = ref_there and max(os.path.getsize(path), os.path.getsize(ref)) <= compare_max
    # A .dta holds the time it was written, so two saves of the same data
    # never have the same bytes: its rows are compared too, as in Stata.
    if keys and small and ext in ("csv", "tsv", "txt", "dta"):
        from .dw_io import _read_csv, _unlisted, dw_compare, dw_use

        try:
            with _quiet(), contextlib.redirect_stdout(io.StringIO()):
                # The file just written is read where it is, not through
                # dw_use(): in reviewer mode dw_use() reads a sandbox path
                # from the deposit.
                if ext == "dta":
                    import pandas as pd
                    cur = pd.read_stata(path)
                else:
                    cur = _read_csv(path, sep="," if ext == "csv" else "\t")
                # stage=False: with dw_autostage on, dw_use() would stage
                # the deposit into the sandbox, where the file just written is.
                with _unlisted():
                    old = dw_use(ref, verify_z=False, stage=False)
                s = dw_compare(cur, old, by=keys, label=os.path.basename(path))["summary"]
            got = {k: int(s[k].iloc[0]) for k in ("added", "removed", "changed")}
            # dw_compare() compares the columns the two have in common: a
            # column that only one of them has is counted here.
            cols = {"added": len([c for c in cur.columns if c not in set(old.columns)]),
                    "removed": len([c for c in old.columns if c not in set(cur.columns)])}
        except Exception:  # noqa: BLE001 - a comparison that fails leaves "differs"
            got = None
        if got is not None:
            rec["rows"] = got
            if cols["added"] or cols["removed"]:
                rec["columns"] = cols
            elif not (got["added"] or got["removed"] or got["changed"]):
                rec["status"] = "same rows"
    return rec


def _line(rec: Dict[str, Any]) -> str:
    """The one line ``dw_save()`` says about a check."""
    who = f" (deposited by {rec['producer']})" if rec["producer"] else ""
    file = rec["key"] if rec["folder"] == "_root" else f"{rec['folder']}/{rec['key']}"
    status = rec["status"]
    if status == "same":
        return f"review: {file} is the same as the deposit, byte for byte{who}"
    if status == "same rows":
        return f"review: {file} has the same rows as the deposit; the bytes differ{who}"
    if status == "differs":
        if rec["rows"] is None:
            return f"review: {file} DIFFERS from the deposit; the rows were not compared{who}"
        r = rec["rows"]
        c = rec.get("columns")
        cols = f"; {c['added']} columns added, {c['removed']} removed" if c else ""
        return (f"review: {file} DIFFERS from the deposit: {r['added']} rows added, "
                f"{r['removed']} removed, {r['changed']} changed{cols}{who}")
    if status == "not deposited":
        return f"review: {file} is not in the deposit, so there is nothing to compare it with"
    why = rec.get("why")
    if why == "no deposit":
        reason = (f"the deposit's folder {rec.get('canon_root')} is not on this machine (is that library "
                  "synced?), so nothing says whether the file was deposited")
    elif why == "no file":
        reason = "the deposit's provenance record of it holds no SHA-256, and the file is not there to hash"
    elif why == "unreadable":
        reason = "the deposit has no provenance record of it, and the file could not be read to hash it"
    else:
        reason = ("the deposit has no provenance record of it and the file is too large to hash "
                  "(_state.dw_review_hash_max = float('inf') hashes it)")
    return f"review: {file} was NOT CHECKED: {reason}"


# ---------------------------------------------------------------------------
# The copy on Z:
# ---------------------------------------------------------------------------
# Z: is the mirror of the deposit.  When a reviewer's run gives a deposited
# file again (same or same rows), the check also looks at the file's place on
# Z: (the same path below the other root, _two_places()):
#
#   same            Z: has the same file and the same record;
#   filled          the same, and a review put it there: the record on Z: has
#                   the block z_copy, which says who, when and why;
#   differs         Z: has another file or another record.  Nothing is
#                   replaced: the producer settles it;
#   missing         the file is not on Z:, and was not added (fill_z is
#                   "none", or the copy failed);
#   no record       the same file without its record, which was not added;
#   not checked     Z: is not connected, a file could not be read, or the file
#                   was not reproduced;
#   no Z:           the session names no Z:, or the file has no place there.
#
# What is added is the deposit's file and record, never the reviewer's own.
# The mark z_copy is added to the record's text on Z: only; the producer's
# fields keep their bytes.  The check replaces nothing on Z:, and nothing is
# written to the deposit.  The verdict of the review does not depend on Z:.
# Only dw_replace_z() replaces a copy on Z:, for the one file it is given (#680).
# The same in R (dw_review.R) and Stata (_dw_z_check.ado); parity case
# review_z.

_Z_STATUSES = ("same", "filled", "differs", "missing", "no record", "not checked", "no Z:")


class _NotFilled(Exception):
    """Why a copy could not be added to Z:."""


def _z_put(source: str, to: str, sha: str) -> None:
    """Copy a file to a place that has none, under another name first, and
    check the copy.  Raises when the copy is not the file, or when a file
    appeared at the place meanwhile."""
    tmp = f"{to}.{os.getpid()}.tmp"
    try:
        try:
            os.makedirs(os.path.dirname(to), exist_ok=True)
            shutil.copy2(source, tmp)
        except OSError:
            raise _NotFilled("the copy could not be written") from None
        if _sha256_file(tmp).lower() != sha:
            raise _NotFilled("the copy is not the same as the file")
        if os.path.exists(to):
            raise _NotFilled("another file appeared there meanwhile")
        try:
            os.rename(tmp, to)
        except OSError:
            raise _NotFilled("the copy could not be given its name") from None
    finally:
        with contextlib.suppress(OSError):
            os.unlink(tmp)


def _z_mark(fn: str, file: Optional[str], sha: str, reason: str, review: str, reviewed_sha: Optional[str]) -> Dict[str, Any]:
    """The mark of a copy that a review adds to Z:."""
    from .dw_io import _written_with

    root = _state._get("rootFolder")
    run = os.environ.get("CSO_RUN_DIR", "")
    return {"what": "copied to Z: by a reviewer", "reason": reason, "copied_by": _current_user(), "copied_at": _now_iso(),
            "dw_mode": _str(_state._get("dw_mode")), "agent": os.environ.get("CLAUDE_CODE_CHILD_SESSION") == "1",
            "copied_from": "Teams folder", "file": file, "sha256": sha, "review": review, "reviewed_sha256": reviewed_sha,
            "code_commit": _git_info(os.path.join(str(root) if root else os.getcwd(), ".git"))["commit"],
            "run": os.path.basename(run.rstrip("/\\")) or None, "method": fn, "written_with": _written_with()}


def _z_check(fn: str, path: Any, review: str, reviewed_sha: Optional[str], fill: str) -> Dict[str, Optional[str]]:
    """Look at a file's place on Z:, and add the file if it is not there.

    ``review`` is ``"same"`` or ``"same rows"``, or ``"not reproduced"`` for a
    file that the run only read, ``reviewed_sha`` the SHA-256 of the
    reviewer's own file, if there is one, and ``fill`` what ``_fill_z()`` gives.
    Returns ``status`` (one of ``_Z_STATUSES``) and ``filled_by``, who put the
    copy there, or ``None``.  Never raises for a copy that fails.
    """
    from .dw_io import _fits_record, _is_workbook, _json_add, _rel_under, _same_record, _two_places

    def out(status: str, by: Optional[str] = None) -> Dict[str, Optional[str]]:
        return {"status": status, "filled_by": by}

    because = ("the run only read the file, and dw_fill_z is all" if review == "not reproduced" else
               "the run reproduces the file")
    at = _two_places(str(path))
    if at["z_state"] == "none" or at["teams"] is None:
        return out("no Z:")
    if at["z_state"] != "here":
        return out("not checked")
    if at["z"] is None:
        return out("no Z:")
    teams, z = str(at["teams"]), str(at["z"])

    def digest(p: str) -> Optional[str]:
        try:
            return _sha256_file(p).lower()
        except OSError:
            return None

    def raw(p: str) -> Optional[bytes]:
        try:
            return Path(p).read_bytes()
        except OSError:
            return None

    name = at["key"] if at["folder"] == "_root" else f"{at['folder']}/{at['key']}"

    def differs(what: str) -> Dict[str, Optional[str]]:
        _warn("REVIEW_Z_DIFFERS", fn, path=z, message=f"{name}: {what}.",
              why="Z: is the mirror of the deposit, and a review replaces nothing there by itself.",
              fix="ask the producer which one is right; saving the file again with overwrite writes both places. "
                  "If the deposit has the newer one, dw_replace_z() replaces the copy on Z:.")
        return out("differs")

    if not os.path.isfile(teams):
        return out("not checked")
    big = os.path.getsize(teams) > _state._get("dw_review_hash_max", _HASH_MAX)
    has, has_side, dep_side = os.path.exists(z), os.path.exists(z + _SIDE), os.path.exists(teams + _SIDE)
    sha: Optional[str] = None
    if has:
        # SharePoint changes the size of an Excel file on upload, and not its content.
        workbook = _is_workbook(z)
        if not os.path.isfile(z) or (os.path.getsize(teams) != os.path.getsize(z) and not workbook):
            return differs("Z: has a different file")
        if big:
            return out("not checked")
        sha, other = digest(teams), digest(z)
        if sha is None or other is None:
            return out("not checked")
        if sha != other and not (workbook and _same_record(teams, z)):
            return differs("Z: has a different file")
        if has_side:
            z_rec = _side(z, made_by_read=True) or {}
            mark = z_rec.get("z_copy")
            ok = (raw(teams + _SIDE) == raw(z + _SIDE) or _same_record(teams + _SIDE, z + _SIDE)) if dep_side else (
                list(z_rec) == ["z_copy"])
            if not ok:
                return differs("Z: has the file with a different record")
            return out("filled", _str(mark.get("copied_by"))) if isinstance(mark, dict) else out("same")
        if not dep_side:
            return out("same")
    elif has_side:
        return differs("Z: has a record of the file but not the file")

    def lacks() -> str:
        return "no record" if os.path.exists(z) else "missing"

    if fill == "none":
        return out(lacks())
    try:
        if big:
            raise _NotFilled("the file is too large to check the copy (_state.dw_review_hash_max = float('inf') allows it)")
        sha = sha or digest(teams)
        if sha is None:
            raise _NotFilled("the deposit's file could not be read")
        rec = raw(teams + _SIDE) if dep_side else b"{\n}\n"
        fits = _fits_record(teams, _side(teams, made_by_read=True) or {}, sha)
        # The review may have trusted the record: the copy is of the file itself.
        if fits == "no" or (review == "same" and str(reviewed_sha).lower() != sha):
            raise _NotFilled("the deposit's file is not the one its record describes")
        rel = _rel_under(teams, _state._get("teamsFolderCanonical"))
        mark_ = _z_mark(fn, rel, sha, "record not found on Z:" if has else "not found on Z:", review, reviewed_sha)
        try:
            new = None if rec is None else _json_add(rec.decode("utf-8"), "z_copy", mark_)
        except UnicodeDecodeError:
            new = None
        if new is None:
            raise _NotFilled("the deposit's record of the file could not be read")
        with tempfile.TemporaryDirectory() as d:
            tmp = os.path.join(d, "record.json")
            Path(tmp).write_bytes(new.encode("utf-8"))
            if not has:
                _z_put(teams, z, sha)
            _z_put(tmp, z + _SIDE, _sha256_file(tmp).lower())
    except _NotFilled as exc:
        _warn("REVIEW_Z_NOT_FILLED", fn, path=z, message=f"{name} is not complete on Z:, and could not be added: {exc}.",
              why=f"{because}; a file is published only when the deposit and Z: both have it and its record.",
              fix="check that Z: can be written to and call again, or ask the producer to save the file again.")
        return out(lacks())
    _warn("REVIEW_Z_FILLED", fn, path=z,
          message=(f"The record of {name} was not on Z:, so this review added the deposit's record." if has else
                   f"{name} was not on Z:, so this review added the deposit's copy and its record."),
          why=f"{because}; a file is published only when the deposit and Z: both have it.",
          fix="nothing; the record on Z: says who added it. Set dw_fill_z to none for a run that must add nothing.")
    return out("filled", _current_user())


def dw_replace_z(path: Union[str, "os.PathLike[str]"], *, no_record: bool = False, dry_run: bool = False,
                 verbose: Optional[bool] = None, debug: Optional[bool] = None) -> Dict[str, Optional[str]]:
    """Replace an old copy on Z: with the deposit's file.

    For a reviewer, when the producer saved a new version of a file and could
    not reach Z:, so that Z: still has the old one.  Replaces the copy of the
    one file that the call names, and its record, with those of the deposit
    (Teams).  A review replaces nothing on Z: by itself; this call is the only
    way, and it never takes a folder.

    The old copy and its record are kept beside it, in ``_superseded``.  The
    new record on Z: is the producer's, with the block ``z_copy``, which says
    who replaced the copy, when and why, and where the old one is.  Nothing is
    written to the deposit.

    The deposit's file must have the producer's record, be the one that this
    record describes, and be newer than the copy on Z:.  The dates are those
    that the toolkit wrote, never those of the files, which copying can
    change:

    - the date in the producer's record on Z:, when that record describes the
      copy;
    - else the date in the mark ``z_copy``, when a reviewer's run put the copy
      there and it has not changed since;
    - else there is no date.  The call stops (``REVIEW_Z_NO_DATE``) and shows
      the size, the time and the SHA-256 of both files.  Compare them, and
      call again with ``no_record=True`` if the deposit has the right one.

    Any other case stops with ``REVIEW_Z_NOT_REPLACED`` and leaves Z: as it
    was, also with ``no_record=True``.  So does a file whose original is kept
    on Z:.

    Parameters
    ----------
    path : str or os.PathLike
        One file, by its path in the sandbox, on Teams or on Z:.
    no_record : bool, default False
        ``True`` replaces a copy that has neither a record nor a mark to
        compare dates with.  It does not let a call replace a copy that is
        newer.
    dry_run : bool, default False
        ``True`` only says what would be done.
    verbose : bool, optional
        Print what is done; ``None`` follows ``dw_verbosity()``.
    debug : bool, optional
        Print internal detail as well; ``None`` follows ``dw_verbosity()``.

    Returns
    -------
    dict
        ``file`` (the path below the deposit's folder), ``status`` (``same``,
        when Z: has the deposit's file and record already, or ``replaced``),
        ``reason`` (why it was replaced), ``deposit_at`` and ``z_at`` (the two
        dates compared) and ``kept_as`` (the old copy, from the file's
        folder).  What does not apply is ``None``.

    Raises
    ------
    PermissionError
        In a session that is not a reviewer's (``WRITE_NOT_ALLOWED``).
    FileNotFoundError
        When the deposit or Z: does not have the file, or Z: lacks only its
        record (``FILE_NOT_FOUND``).
    ValueError
        When the copy is not to be replaced (``REVIEW_Z_NOT_REPLACED``), when
        nothing says how old it is (``REVIEW_Z_NO_DATE``), and when ``path``
        is not one file of the deposit.
    OSError
        When a place cannot be reached, or the copy could not be made.

    Examples
    --------
    >>> import hashlib, json, tempfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_replace_z
    >>> d = Path(tempfile.mkdtemp())
    >>> for root, v, at in (("teams", 2, "2026-12-30T10:00:00Z"), ("z", 1, "2026-12-01T10:00:00Z")):
    ...     f = d / root / "wrk/ed/a.csv"
    ...     f.parent.mkdir(parents=True)
    ...     n = f.write_bytes(f"id,v\\n1,{v}\\n".encode())
    ...     n = Path(f"{f}.provenance.json").write_text(json.dumps(
    ...         {"user": "ana", "written_at": at, "sha256": hashlib.sha256(f.read_bytes()).hexdigest()}))
    >>> _state.configure(dw_mode="reviewer", teamsFolderCanonical=str(d / "teams"), dwZDrive=str(d / "z"), dw_z_available=True,
    ...                  teamsWrkDataCanonical=str(d / "teams/wrk"))
    >>> dw_replace_z(d / "teams/wrk/ed/a.csv", verbose=False)["status"]
    'replaced'
    >>> (d / "z/wrk/ed/a.csv").read_text().split()
    ['id,v', '1,2']

    See Also
    --------
    dw_save, dw_use : their ``fill_z`` adds a file that Z: lacks.
    dw_sync_places : for a producer.
    """
    from .dw_api import _KEPT_DIR, _keep_copy, _keep_folder, _read_record, _record_time
    from .dw_download import _ext
    from .dw_io import _fits_record, _is_workbook, _json_add, _put_copy, _rel_under, _same_record, _two_places

    fn = "dw_replace_z"

    def plain(what: str, why: str, fix: str) -> ValueError:
        return ValueError(f"[cso_toolkit.{fn}] {what}\n Why: {why}\n Fix: {fix}")

    if not isinstance(path, (str, os.PathLike)) or not str(path):
        raise plain("`path` must be one file.", "a copy on Z: is replaced for one file at a time.",
                    'pass the path of the file, such as f"{teamsWrkData}/ed/a.csv".')
    path = os.fspath(path)
    mode = _state._mode(fn)
    if mode != "reviewer":
        raise _stop("WRITE_NOT_ALLOWED", PermissionError,
                    f"[cso_toolkit.{fn}] Only a reviewer's session does this, and "
                    + ("this session has no dw_mode" if mode is None else f"this one is a {mode}'s")
                    + ".\n Why: a producer's save writes both places, and a publisher writes no data.\n"
                      " Fix: as the producer, save the file again with overwrite; else run this in a reviewer's session.")
    v = _state._vd(verbose, debug)[0]

    at = _two_places(path)
    if at["teams"] is None:
        raise plain(f"{path} has no place in the deposit.", "the copy on Z: is replaced with the deposit's file.",
                    "give a file of the raw or the working data, by its path in the sandbox, on Teams or on Z:.")
    if at["z_state"] == "none":
        raise plain("The session names no Z:.", "there is no copy to replace.", "set dwZDrive, and call again.")
    teams, z = str(at["teams"]), at["z"]
    if os.path.isdir(teams) or os.path.isdir(path):
        raise plain(f"{path} is a folder.", "a copy on Z: is replaced for one file at a time, so that each is looked at.",
                    "name the file.")
    if not at["deposit"] or at["z_state"] != "here" or z is None:
        raise _stop("SAVE_PLACE_NOT_REACHED", OSError,
                    f"[cso_toolkit.{fn}] {'Z:' if at['deposit'] else 'The Teams folder'} cannot be reached, so nothing was replaced.\n"
                    " Why: the file on Teams and the copy on Z: are compared first.\n Fix: "
                    + ("connect Z:" if at["deposit"] else "check that the Teams folder is synchronised on this computer")
                    + ", and set up the session again.", path=path)
    name = _rel_under(teams, _state._get("teamsFolderCanonical"))
    if not os.path.isfile(teams):
        raise _stop("FILE_NOT_FOUND", FileNotFoundError,
                    f"[cso_toolkit.{fn}] The deposit does not have {name}.\n Looked in:\n {teams}\n"
                    " Fix: check the name, and that the Teams folder is synchronised on this computer.", path=path)

    def lacks(what: str, fix: str) -> Exception:
        # What Z: lacks is added, not replaced.
        return _stop("FILE_NOT_FOUND", FileNotFoundError,
                     f"[cso_toolkit.{fn}] Z: {what}, so there is no old copy to replace.\n Looked in:\n {z}\n Fix: {fix}", path=path)

    has_side, dep_side = os.path.exists(z + _SIDE), os.path.exists(teams + _SIDE)
    if not os.path.isfile(z):
        if has_side:
            raise lacks(f"has a record of {name} but not the file",
                        "ask the producer to save the file again with overwrite, which writes both places.")
        raise lacks(f"does not have {name}", 'read the file with dw_use(path, fill_z="all"), which adds it to Z: with its record.')

    def no(what: str, why: str, fix: str, kind: Type[Exception] = ValueError) -> Exception:
        return _stop("REVIEW_Z_NOT_REPLACED", kind,
                     f"[cso_toolkit.{fn}] The copy of {name} on Z: was not replaced: {what}.\n Why: {why}\n Fix: {fix}", path=z)

    ask = "ask the producer to save the file again with overwrite, which writes both places."
    sha, z_sha = _sha256_file(teams).lower(), _sha256_file(z).lower()
    rec = _read_record(teams)
    dep_at = _record_time(rec)

    def out(status: str, reason: Optional[str] = None, z_at: Optional[str] = None,
            kept_as: Optional[str] = None) -> Dict[str, Optional[str]]:
        return {"file": name, "status": status, "reason": reason, "deposit_at": dep_at, "z_at": z_at, "kept_as": kept_as}

    def raw(p: str) -> Optional[bytes]:
        return Path(p).read_bytes() if os.path.exists(p) else None

    same_file = sha == z_sha or (_is_workbook(z) and _same_record(teams, z))
    if same_file and dep_side and not has_side:
        raise lacks(f"has the same {name} and lacks only its record",
                    'read the file with dw_use(path, fill_z="all"), which adds the record.')
    if same_file and (raw(teams + _SIDE) == raw(z + _SIDE) or _same_record(teams + _SIDE, z + _SIDE)):
        if v:
            print(f"[cso_toolkit.{fn}] Z: already has the deposit's {name} and its record.")
        return out("same")

    # The deposit's file: the producer's, the one its record describes, dated.
    if rec is None:
        raise no("the deposit has no record of who saved the file there",
                 "without the producer's record nothing says that the deposit's file is the right one.", ask)
    places = rec.get("places")
    said = [k for k, x in places.items() if x == "original"] if isinstance(places, dict) else []
    if said == ["z"] or (not said and (_where(teams, fn=fn) or {}).get("home") == "z"):
        raise no("the project keeps the original of this file on Z:",
                 "the deposit has the copy, so the file on Z: is the one that counts.", ask)
    if _fits_record(teams, rec, sha) not in ("yes", "same content"):
        raise no("the deposit's file is not the one its record describes",
                 "somebody changed it after it was saved, or it was saved without a checksum.", ask)
    t = _parse_iso(dep_at)
    if t is None:
        raise no("the deposit's record does not say when the file was saved",
                 "nothing shows that the deposit's file is the newer one.", ask)

    # How old the copy on Z: is.
    z_rec = _read_record(z)
    mark = (_side(z, made_by_read=True) or {}).get("z_copy")
    z_at = _record_time(z_rec) if _fits_record(z, z_rec or {}, z_sha) in ("yes", "same content") else None
    reason = "older than the deposit's file"
    if _parse_iso(z_at) is None:
        z_at = _str1(mark.get("copied_at")) if isinstance(mark, dict) and str(mark.get("sha256")).lower() == z_sha else None
        reason = "a reviewer's copy, older than the deposit's file"
    z_t = _parse_iso(z_at)
    if z_t is None:
        z_at = None
        reason = "no record to compare with; the reviewer compared the files"
        if not no_record:
            def says(p: str, s: str) -> str:
                return f"{os.path.getsize(p)} bytes, changed {_iso(_dt.datetime.fromtimestamp(os.path.getmtime(p), _dt.timezone.utc))}, SHA-256 {s}"
            raise _stop("REVIEW_Z_NO_DATE", ValueError,
                        f"[cso_toolkit.{fn}] The copy of {name} on Z: has no record that says how old it is, so it was not replaced.\n"
                        f" Teams: {says(teams, sha)}, saved {dep_at}.\n Z: {says(z, z_sha)}.\n"
                        " Why: the copy on Z: may be the newer one, and copying can change the time of a file.\n"
                        " Fix: compare the two files; if the deposit has the right one, call again with no_record=True.", path=z)
    elif t <= z_t:
        raise no(f"it is not older than the deposit's file (Z: {z_at}, Teams {dep_at})",
                 "only an old copy is replaced; the deposit may be the one that is behind.",
                 "ask the producer which one is right; saving the file again with overwrite writes both places.")

    if dry_run:
        if v:
            print(f"[cso_toolkit.{fn}] the copy of {name} on Z: would be replaced ({reason}). Nothing was written (dry_run).")
        return out("replaced", reason, z_at)

    def cannot(_: str, exc: Exception) -> OSError:
        return OSError(str(exc))

    try:
        _keep_folder(z, cannot)
        kept_as = f"{_KEPT_DIR}/{os.path.basename(_keep_copy(z, _ext(os.path.basename(z)), cannot)['kept'])}"
        block = {**_z_mark(fn, name, sha, reason, "not reproduced", None),
                 "replaced_sha256": z_sha, "replaced_at": z_at, "kept_as": kept_as}
        new = _json_add((raw(teams + _SIDE) or b"").decode("utf-8"), "z_copy", block)
        if new is None:
            raise OSError("the deposit's record of the file could not be read")
        with tempfile.TemporaryDirectory() as d:
            tmp = os.path.join(d, "record.json")
            Path(tmp).write_bytes(new.encode("utf-8"))
            if not _put_copy(teams, z, sha, True, tmp):
                raise OSError("the copy could not be made")
    except (OSError, UnicodeDecodeError) as exc:
        raise no(str(exc), "Z: is as it was; a copy that was kept stays in _superseded.",
                 "check that Z: can be written to and that no program has the file open, then call again.", OSError) from exc
    _warn("REVIEW_Z_REPLACED", fn, path=z, message=f"The copy of {name} on Z: was replaced with the deposit's file and record.",
          why=f"{reason}.", fix=f"nothing; the old copy is kept as {kept_as}, and the record on Z: says who replaced it.")
    return out("replaced", reason, z_at, kept_as)


def _dir(fn: str = "dw_save", what: str = "review file") -> Optional[str]:
    """The folder for records: the session's ``dw_records_dir``.

    ``None`` when it is not set.  A value that is not one folder name, or a
    relative one without ``rootFolder``, warns and gives ``None``: the file
    was written already, and a setting must not undo a save.
    """
    x = _state._get("dw_records_dir")
    if x is None:
        return None
    if isinstance(x, os.PathLike):
        x = os.fspath(x)
    if not isinstance(x, str) or not x.strip():
        _warn("REVIEW_NO_FOLDER", fn,
              message=f"`dw_records_dir` must be one folder name; no {what} was written.",
              why=f"the {what} goes to the project's folder for records.",
              fix='set it to one path, such as _state.configure(dw_records_dir="records"), or to None.')
        return None
    x = x.strip()
    if re.match(r"^([A-Za-z]:|/|\\|~)", x):
        # A leading ~ is the user's folder, as R reads it.
        return os.path.expanduser(x)
    root = _state._get("rootFolder")
    if not isinstance(root, (str, os.PathLike)) or not str(root):
        _warn("REVIEW_NO_FOLDER", fn,
              message=f"`dw_records_dir` is a relative folder and `rootFolder` is not set; no {what} was written.",
              why=f"the {what} goes to the project's folder for records.",
              fix="set rootFolder with _state.configure(), or give `dw_records_dir` as a full path.")
        return None
    return f"{str(root).rstrip('/')}/{x}"


def _q(x: Optional[str]) -> str:
    """A string as a double-quoted YAML scalar, or ``null``."""
    if x is None:
        return "null"
    return '"' + x.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _n(x: Optional[int]) -> str:
    """A whole number as YAML, or ``null``."""
    return "null" if x is None else str(int(x))


def _part(key: str) -> str:
    """The part of a folder a file is in.

    Its first subfolder (a vintage, as ``dw_resolve_path()`` writes one:
    ``<sector>/<vintage>/<name>``), or ``"."`` for a file directly in the
    folder.
    """
    return key.split("/", 1)[0] if "/" in key else "."


def _list(name: str, xs: Sequence[str]) -> List[str]:
    """A list of a review file: ``name: []``, or one quoted item a line."""
    if not xs:
        return [f"{name}: []"]
    return [f"{name}:"] + [f"  - {_q(x)}" for x in sorted(xs, key=lambda k: k.encode("utf-8"))]


def _verdict(statuses: Sequence[str], n_not_rerun: int) -> str:
    """The verdict of a review file's entries.

    ``differs`` when a file differs; else ``incomplete`` when a file could
    not be confirmed (not deposited, not checked) or a deposited file of a
    part the review covers was not rerun; else ``reproduces``.  The parts it
    does not cover are listed apart (``not_covered``), and do not change the
    verdict.
    """
    if "differs" in statuses:
        return "differs"
    if not statuses or n_not_rerun > 0 or any(s in ("not deposited", "not checked") for s in statuses):
        return "incomplete"
    return "reproduces"


def _lines(folder: str, files: Dict[str, Dict[str, Any]], not_rerun: Sequence[str],
           covers: Sequence[str] = (), not_covered: Sequence[str] = ()) -> List[str]:
    """The lines of a review file.

    Written by hand, not by a YAML library, so that the file is the same
    bytes whatever wrote it: keys in byte order, every string in double
    quotes, LF line ends.  ``not_rerun``: deposited files with a provenance
    record, in a part the review covers, that have no entry; ``covers``: the
    parts of the folder the entries are in (:func:`_part`); ``not_covered``:
    the deposit's other parts.
    """
    keys = sorted(files, key=lambda k: k.encode("utf-8"))
    out = [f"# Review of {folder}: does a reviewer's run give the deposited files?",
           "# Written by dw_save() in reviewer mode, one entry per file it wrote. Do not edit.",
           f"verdict: {_verdict([files[k]['status'] for k in keys], len(not_rerun))}",
           *_list("covers", covers),
           *_list("not_covered", not_covered),
           "files:" if keys else "files: {}"]
    for k in keys:
        f = files[k]
        out += [f"  {_q(k)}:",
                f"    status: {f['status']}",
                f"    producer: {_q(f['producer'])}",
                f"    reviewer: {_q(f['reviewer'])}",
                f"    deposited: {{sha256: {_q(f['deposited']['sha256'])}, rows: {_n(f['deposited']['rows'])}, "
                f"at: {_q(f['deposited'].get('at'))}}}",
                f"    reviewed: {{sha256: {_q(f['reviewed']['sha256'])}, rows: {_n(f['reviewed']['rows'])}}}"]
        if f.get("rows") is not None:
            r = f["rows"]
            out.append(f"    rows: {{added: {_n(r['added'])}, removed: {_n(r['removed'])}, "
                       f"changed: {_n(r['changed'])}}}")
        if f.get("columns") is not None:
            c = f["columns"]
            out.append(f"    columns: {{added: {_n(c['added'])}, removed: {_n(c['removed'])}}}")
        if f.get("z") is not None:
            out.append(f"    z: {{status: {_q(f['z']['status'])}, filled_by: {_q(f['z']['filled_by'])}}}")
    return out + _list("not_rerun", not_rerun)


def _read(file: str) -> Dict[str, Dict[str, Any]]:
    """The entries of a review file that is there, as :func:`_lines` takes them.

    An entry that does not have the fields of this file's format is dropped:
    the file is rewritten from what can be read.
    """
    if not os.path.isfile(file):
        return {}
    try:
        import yaml

        with open(file, encoding="utf-8") as fh:
            y = yaml.safe_load(fh)
    except Exception:  # noqa: BLE001 - an unreadable file is rewritten
        return {}
    if not isinstance(y, dict) or not isinstance(y.get("files"), dict):
        return {}
    out: Dict[str, Dict[str, Any]] = {}
    for key, f in y["files"].items():
        if not isinstance(f, dict) or f.get("status") not in _STATUSES:
            continue

        def pair(name: str) -> Dict[str, Any]:
            p = f.get(name) if isinstance(f.get(name), dict) else {}
            return {"sha256": _str(p.get("sha256")), "rows": _int(p.get("rows"))}

        rows = None
        if isinstance(f.get("rows"), dict):
            rows = {k: _int(f["rows"].get(k)) for k in ("added", "removed", "changed")}
            if any(v is None for v in rows.values()):
                rows = None
        columns = None
        if isinstance(f.get("columns"), dict):
            columns = {k: _int(f["columns"].get(k)) for k in ("added", "removed")}
            if any(v is None for v in columns.values()):
                columns = None
        z = f.get("z")
        z = ({"status": z["status"], "filled_by": _str(z.get("filled_by"))}
             if isinstance(z, dict) and z.get("status") in _Z_STATUSES else None)
        out[str(key)] = {"status": f["status"], "producer": _str(f.get("producer")),
                         "reviewer": _str(f.get("reviewer")),
                         "deposited": {**pair("deposited"), "at": _str((f.get("deposited") or {}).get("at"))
                                       if isinstance(f.get("deposited"), dict) else None},
                         "reviewed": pair("reviewed"), "rows": rows, "columns": columns, "z": z}
    return out


def _deposited(canon_folder: str, recursive: bool) -> List[str]:
    """The files of a deposit folder that have a provenance record.

    Paths under the folder, with ``/``.  Names that start with a dot are
    left out, folders too, as R's ``list.files()`` leaves them out.
    """
    found: List[str] = []
    if not os.path.isdir(canon_folder):
        return found
    for base, dirs, names in os.walk(canon_folder):
        dirs[:] = [] if not recursive else sorted(d for d in dirs if not d.startswith("."))
        rel = os.path.relpath(base, canon_folder).replace("\\", "/")
        for name in names:
            if name.startswith(".") or not name.endswith(_SIDE):
                continue
            stem = name[: -len(_SIDE)]
            found.append(stem if rel == "." else f"{rel}/{stem}")
    return found


def _write(dir_: str, rec: Dict[str, Any]) -> Optional[str]:
    """Put a check into its folder's review file.

    The entry of the file replaces the one that was there.  Another entry
    stays while its file is in the sandbox; one whose file is gone (an
    output renamed or removed) is dropped, and said, since it no longer
    describes what the run writes.

    The review covers the parts of the folder its entries are in (a
    vintage's subfolder, or ``.`` for the folder's own files): ``covers``.
    A deposited file of a covered part that has a provenance record and no
    entry is listed as not rerun, so a run of some of a part's files cannot
    read as a review of all of them; the deposit's other parts are listed as
    ``not_covered``, so a review of one vintage cannot read as a review of
    the folder.  A dropped entry's deposited file is listed again in one of
    the two.

    Returns the review file's path; ``None`` when the record is not of the
    working data, which is all the review files cover.
    """
    if rec["root"] != "wrk":
        return None
    file = f"{str(dir_).rstrip('/')}/{rec['folder']}/review.yml"
    files = _read(file)
    gone = sorted((k for k in files if k != rec["key"] and not os.path.isfile(f"{rec['sandbox_folder']}/{k}")),
                  key=lambda k: k.encode("utf-8"))
    for k in gone:
        del files[k]
        if _state._vd()[0]:
            shown = k if rec["folder"] == "_root" else f"{rec['folder']}/{k}"
            print(f"[cso_toolkit.dw_save] review: {shown} is no longer in the sandbox, "
                  "so its entry in the review file is dropped")
    files[rec["key"]] = {k: rec[k] for k in ("status", "producer", "reviewer", "deposited", "reviewed", "rows",
                                             "columns", "z")}
    # Under its own folder; for a file at the root, the root's own files only.
    deposited = _deposited(rec["canon_folder"], recursive=rec["folder"] != "_root")
    covers = sorted({_part(k) for k in files})
    # A file whose record a read made is an input that was placed there, not an output.
    not_rerun = [d for d in deposited if _part(d) in covers and d not in files
                 and not _made_by_read(f"{rec['canon_folder']}/{d}{_SIDE}")]
    not_covered = sorted({_part(d) for d in deposited if _part(d) not in covers})
    lines = _lines(rec["folder"], files, not_rerun, covers, not_covered)
    new = ("\n".join(lines) + "\n").encode("utf-8")
    try:
        with open(file, "rb") as fh:
            old: Optional[bytes] = fh.read()
    except OSError:
        old = None
    os.makedirs(os.path.dirname(file), exist_ok=True)
    if old != new:
        with open(file, "wb") as fh:
            fh.write(new)
    text = "\n".join(_report(rec["folder"], files, not_rerun, not_covered, _now_iso(),
                             _reads_read(f"{os.path.dirname(file)}/reads.yml"))) + "\n"
    with open(f"{os.path.dirname(file)}/report_reviewer.md", "wb") as fh:
        fh.write(text.encode("utf-8"))
    return file


def _report(folder: str, files: Dict[str, Dict[str, Any]], not_rerun: Sequence[str],
            not_covered: Sequence[str], now: str,
            reads: Optional[Dict[str, Dict[str, Optional[str]]]] = None) -> List[str]:
    """The lines of the reviewer's report.

    Made from the entries of the folder's review file (:func:`_lines`) and of
    its ``reads.yml`` (:func:`_reads_read`), and nothing else, but for
    ``now``, the time of the review.
    """
    def by(xs: Any) -> List[str]:
        return sorted(xs, key=lambda k: k.encode("utf-8"))

    keys = by(files)
    of = [files[k] for k in keys]
    made = by({f["producer"] for f in of if f["producer"]})
    times = by({f["deposited"]["at"] for f in of if f["deposited"].get("at")})
    seen = by({f["reviewer"] for f in of if f["reviewer"]})
    status = [f["status"] for f in of]
    z = [(f.get("z") or {}).get("status") or "not checked" for f in of]
    filler = [(f.get("z") or {}).get("filled_by") or "" for f in of]

    # Z: is looked at for the files that are reproduced.
    seen_z = [b for a, b in zip(status, z) if a in ("same", "same rows")]
    count = {"same": "in place", "filled": "added by a review", "differs": "different", "missing": "missing",
             "no record": "without its record", "not checked": "not checked"}
    if not seen_z:
        mirror = "not checked (no file is reproduced)"
    elif all(x == "no Z:" for x in seen_z):
        mirror = "the project names no Z:"
    else:
        mirror = ", ".join(f"{seen_z.count(k)} {t}" for k, t in count.items() if k in seen_z)

    def n(f: Dict[str, Any], what: str, k: str) -> str:
        return "" if f.get(what) is None else _n(f[what][k])

    def cell(x: str) -> str:
        return x.replace("|", "\\|")

    out = [f"# Reviewer's report: {folder}", "",
           "> - **Produced by:** " + (", ".join([*made, *times[-1:]]) if made else "not recorded"),
           "> - **Reviewed by:** " + ", ".join([*(seen or ["not recorded"]), now]),
           "> - **Mode:** reviewer", "",
           f"**Verdict:** {_verdict(status, len(not_rerun))}", "",
           f"**Copies on Z:** {mirror}", "",
           "| File | Result | Rows added | Rows removed | Rows changed | In the deposit | On Z: | Added to Z: by |",
           "|---|---|---|---|---|---|---|---|"]
    for k, f, a, b, who in zip(keys, of, status, z, filler):
        cells = [cell(k), a, n(f, "rows", "added"), n(f, "rows", "removed"), n(f, "rows", "changed"),
                 {"not deposited": "no", "not checked": "not checked"}.get(a, "yes"), b, cell(who)]
        out.append(f"| {' | '.join(cells)} |")

    def list_of(title: str, xs: Sequence[str]) -> List[str]:
        return ["", f"## {title}", "", *([f"- {x}" for x in xs] or ["Nothing."])]

    def each(values: Sequence[str], value: str, text: str) -> List[str]:
        return [f"{k}: {text}" for k, v in zip(keys, values) if v == value]

    read = reads or {}

    def only(value: str, text: str) -> List[str]:
        return [f"{k}: {text}" for k in by(read) if read[k]["status"] == value]

    differs = []
    for k, f in zip(keys, of):
        if f["status"] != "differs":
            continue
        text = "the rows were not compared."
        if f.get("rows") is not None:
            text = f"{n(f, 'rows', 'added')} rows added, {n(f, 'rows', 'removed')} removed, {n(f, 'rows', 'changed')} changed"
            text += ("." if f.get("columns") is None else
                     f"; {n(f, 'columns', 'added')} columns added, {n(f, 'columns', 'removed')} removed.")
        differs.append(f"{k}: it differs from the deposit; {text}")
    return [*out,
            *list_of("Not rerun, or not covered",
                     [f"{k}: in the deposit, not rerun." for k in by(not_rerun)]
                     + [("The folder's own files" if p == "." else p) + ": not covered by this review." for p in by(not_covered)]),
            *list_of("Only read, and not complete on Z:",
                     only("missing", "it is not on Z:.") + only("no record", "its record is not on Z:.")
                     + only("differs", "Z: has another file or another record.")),
            *list_of("Added to Z:", [f"{k}: by {who or 'somebody'}." for k, b, who in zip(keys, z, filler) if b == "filled"]
                     + [f"{k}: by {read[k]['filled_by'] or 'somebody'}; only read, not reproduced."
                        for k in by(read) if read[k]["status"] == "filled"]),
            *list_of("Not confirmed", each(status, "not checked", "it could not be compared with the deposit.")),
            *list_of("For the producer to settle", differs
                     + each(status, "not deposited", "it is not in the deposit.")
                     + each(z, "differs", "Z: has another file or another record.")
                     + each(z, "missing", "it is not on Z:.")
                     + each(z, "no record", "its record is not on Z:.")),
            *_reads_section(reads or {}, "reviewer")]


def _after_save(path: Any, x: Any, isid: Optional[Sequence[str]],
                sha: Optional[str] = None, fill_z: str = "none") -> Optional[Dict[str, Any]]:
    """The reviewer's check of ``dw_save()``, with its line and its review file.

    Never stops: the file is written by the time this runs, and a check that
    fails is a warning, not a save undone.
    """
    try:
        rows = len(x) if hasattr(x, "columns") and hasattr(x, "__len__") else None
        rec = _check(path, rows=rows, isid=isid, sha=sha)
        if rec is not None:
            # What reproduces is said like the rest of the session's
            # progress; what does not is said always.
            if rec["status"] not in ("same", "same rows", "not deposited") or _state._vd()[0]:
                print(f"[cso_toolkit.dw_save] {_line(rec)}")
            from .dw_io import _two_places
            from .dw_places import _manifest_look
            _manifest_look("dw_save", _two_places(str(path))["teams"])
            rec["z"] = (_z_check("dw_save", path, rec["status"], rec["reviewed"]["sha256"], fill_z)
                        if rec["status"] in ("same", "same rows") else {"status": "not checked", "filled_by": None})
            dir_ = _dir()
            if dir_ is not None:
                _reads_note(path, "none", dir_)  # the run writes this file, so it is not only read
                _write(dir_, rec)
        return rec
    except Exception as exc:  # noqa: BLE001 - see the docstring
        _warn("REVIEW_CHECK_FAILED", "dw_save", path=str(path),
              message=f"The review check of {os.path.basename(str(path))} failed: {exc}. The file itself was written.",
              why="the deposited file, its record or the review file could not be read or written.",
              fix="compare the file with the deposit yourself (dw_compare()), or save it again.")
        return None


# ---------------------------------------------------------------------------
# The files that were read
# ---------------------------------------------------------------------------
# Every file of the deposit that dw_use() reads in a session with a mode is
# listed in <dw_records_dir>/<folder>/reads.yml: its content, its record, and
# who first read that content in each role. The section "Files read" of the
# folder's report for that role is made from it. Reading a file does not
# confirm it, so a reviewer's read of one that is not complete on Z: only says
# so there; with ``dw_fill_z`` "all" it is added to Z:, and the mark says "not
# reproduced". What the toolkit reads for itself is listed only when it is not
# complete on Z:. A zip that dw_unzip() extracts is listed as a file that was
# read; a file of that zip is then left out, so that one input has one line. The
# same in R (dw_review.R) and Stata (_dw_review.ado); parity cases review_z,
# read_records and unzip_reads.

_READS = ("missing", "no record", "differs", "filled")
_ROLES = ("producer", "reviewer", "publisher")
_READ_FIELDS = ("z", "filled_by", "record", "sha256", *_ROLES)


def _reads_entry(f: Optional[Dict[str, Any]] = None) -> Dict[str, Optional[str]]:
    """An entry of ``reads.yml``; ``status`` is what Z: has."""
    f = f or {}
    return {"status" if k == "z" else k: _str(f.get(k)) for k in _READ_FIELDS}


def _reads_read(file: str) -> Dict[str, Dict[str, Optional[str]]]:
    """The entries of ``reads.yml``, by path below the deposit's root."""
    if not os.path.isfile(file):
        return {}
    try:
        import yaml

        with open(file, encoding="utf-8") as fh:
            y = yaml.safe_load(fh)
    except Exception:  # noqa: BLE001 - an unreadable file is rewritten
        return {}
    if not isinstance(y, dict) or not isinstance(y.get("files"), dict):
        return {}
    return {str(k): _reads_entry(f) for k, f in y["files"].items() if isinstance(f, dict)}


def _reads_lines(folder: str, files: Dict[str, Dict[str, Optional[str]]]) -> List[str]:
    """The lines of ``reads.yml``, written by hand as those of the review file."""
    def line(f: Dict[str, Optional[str]]) -> str:
        return ", ".join(f"{k}: {_q(f['status' if k == 'z' else k])}" for k in _READ_FIELDS)

    return [f"# Files of {folder} that were read, and who first read this content in each role.",
            "# Written by dw_use(), one entry per file. Reading a file does not confirm it. Do not edit.",
            "files:" if files else "files: {}",
            *(f"  {_q(k)}: {{{line(files[k])}}}" for k in sorted(files, key=lambda k: k.encode("utf-8")))]


def _reads_section(files: Dict[str, Dict[str, Optional[str]]], role: str) -> List[str]:
    """The section "Files read" of a report, the last one of each."""
    out = ["", "## Files read", ""]
    keys = sorted((k for k, f in files.items() if f[role] is not None), key=lambda k: k.encode("utf-8"))
    if not keys:
        return [*out, "Nothing."]
    said = {"found": "there", "read": "made by a read", "differs": "of another content", "none": "none"}

    def cell(x: Any) -> str:
        return str(x).replace("|", "\\|")

    return [*out, "Reading a file does not say that it was reproduced or compared.", "",
            "| File | First read by | SHA-256 | Its record |", "|---|---|---|---|",
            *(f"| {cell(k)} | {cell(files[k][role])} | {(files[k]['sha256'] or '')[:12] or 'not known'} "
              f"| {said.get(files[k]['record'] or '', 'not known')} |" for k in keys)]


def _reads_report(base: str, folder: str, files: Dict[str, Dict[str, Optional[str]]], role: str) -> None:
    """Bring the section "Files read" of a role's report up to date.

    The rest of a report that is there stays as it was: it says when the files
    were saved, reviewed or checked, and a read changes nothing of that.
    """
    file = Path(f"{base}/report_{role}.md")
    old = file.read_bytes().decode("utf-8") if file.is_file() else None
    if old is None:
        done = {"producer": "saved", "reviewer": "reviewed", "publisher": "checked"}[role]
        top = [f"# {role.capitalize()}'s report: {folder}", "", f"> - **Mode:** {role}", "",
               f"No file was {done} yet: this report has only the files that were read."]
    else:
        top = old.splitlines()
        if "## Files read" in top:
            top = top[: max(top.index("## Files read") - 1, 0)]
    new = "\n".join([*top, *_reads_section(files, role)]) + "\n"
    if new != old:
        os.makedirs(base, exist_ok=True)
        file.write_bytes(new.encode("utf-8"))


def _reads_key(teams: str) -> str:
    """The name of a file in ``reads.yml``: its path below the deposit's root."""
    from .dw_io import _place_name, _rel_under
    return str(_rel_under(teams, _state._get("teamsFolderCanonical")) or _place_name(teams))


def _reads_by_zip(rec: Any, teams: Optional[str], mode: str) -> bool:
    """Whether ``reads.yml`` has the zip that a file was extracted from.

    Then the file needs no line of its own.  The zip has to be listed for the
    same role, with the content the file's record names.  A file that was read
    and not extracted by that role keeps its line, since nothing else names it.
    ``rec`` is the record of the file, which is the file it describes.
    """
    from .dw_io import _two_places

    meta = rec.get("metadata") if isinstance(rec, dict) else None
    if not isinstance(meta, dict) or teams is None or _state._get("dw_records_dir") in (None, ""):
        return False
    zip_, sha, member = (_str(meta.get(k)) for k in ("zip", "zip_sha256", "zip_member"))
    teams = str(teams).replace("\\", "/")
    if not zip_ or not sha or not member or not teams.endswith(f"/{member}"):
        return False
    # The zip is beside the folder its files are in.
    beside = os.path.dirname(teams[: -len(member) - 1])
    zip_ = f"{beside}/{zip_.rsplit('/', 1)[-1]}"
    with _quiet():
        dir_ = _dir("dw_use", "list of the files read")
    if dir_ is None:
        return False
    e = _reads_read(f"{str(dir_).rstrip('/')}/{_two_places(zip_)['folder']}/reads.yml").get(_reads_key(zip_))
    return e is not None and e["sha256"] == sha.lower() and e[mode] is not None


def _reads_note(path: Any, fill: str, dir_: Optional[str] = None,
                read: Optional[Dict[str, Any]] = None, z_found: Optional[str] = None,
                fn: str = "dw_use") -> Optional[Dict[str, Optional[str]]]:
    """List a file that was read, and look at Z: for it.

    Says nothing of a file outside the deposit.  What Z: has is not looked at
    when Z: is not connected, nor for a file that a reviewer's run writes
    itself (the sandbox has it, and not as a staged copy).  Never stops: the
    file can be read whatever this finds.  ``dir_`` is the folder for records;
    ``None`` looks it up.  ``read`` is what ``dw_use()`` or ``dw_unzip()``
    found (``mode``, ``sha``, ``state``, ``by_zip``, for a file whose zip is
    listed, and ``failed()`` to warn with); ``None`` for a read of the
    toolkit's own and for a save.  ``z_found`` is ``"same"`` or ``"differs"``
    when the read compared the copy on Z: with the deposit's file; ``None`` when
    it did not, and the entry says ``there``.  ``fn`` is the function that read
    the file, for the messages.
    """
    from .dw_io import _rel_under, _swap_root, _two_places

    try:
        at = _two_places(str(path))
        seen = at["z"] is not None and at["z_state"] == "here"
        if at["teams"] is None or not os.path.isfile(at["teams"]) or (read is None and not seen):
            return None
        teams, z_path = str(at["teams"]), str(at["z"])
        own = False
        for k in ("Wrk", "Raw"):
            canon, local = _state._get(f"teams{k}DataCanonical"), _state._get(f"teams{k}Data")
            if not canon or not local or _rel_under(local, canon) == "":
                continue
            mine = _swap_root(teams, canon, local)
            if mine is not None and os.path.isfile(mine) and not os.path.isfile(f"{mine}.staged.json"):
                own = True
        z: Dict[str, Optional[str]] = {"status": "there" if seen else None, "filled_by": None}
        if seen and not os.path.exists(z_path):
            z["status"] = "missing"
        elif seen and os.path.exists(teams + _SIDE) and not os.path.exists(z_path + _SIDE):
            z["status"] = "no record"
        if not own and z["status"] in _READS and fill == "all":
            z = _z_check(fn, teams, "not reproduced", None, fill)
        if z["status"] == "there" and z_found is not None:
            z["status"] = z_found
        if _state._get("dw_records_dir") in (None, ""):
            return None
        if dir_ is None:
            # A folder that cannot be used is said only when there is a file to list.
            with _quiet() if own or z["status"] not in _READS else contextlib.nullcontext():
                dir_ = _dir(fn, "list of the files only read")
        if dir_ is None:
            return None
        file = f"{str(dir_).rstrip('/')}/{at['folder']}/reads.yml"
        files = _reads_read(file)
        key = _reads_key(teams)
        e = files.get(key) or _reads_entry()
        if read is not None:
            # Another content: who read the one before says nothing of this one.
            if e["sha256"] != read["sha"]:
                e = {**_reads_entry(), "status": e["status"], "filled_by": e["filled_by"]}
            if read.get("by_zip"):
                e[read["mode"]] = None
                if all(e[r] is None for r in _ROLES):
                    e["sha256"] = e["record"] = None
            else:
                e["sha256"], e["record"] = read["sha"], read["state"]
                who = _current_user()
                if not (e[read["mode"]] or "").startswith(f"{who}, "):
                    e[read["mode"]] = f"{who}, {_now_iso()}"
        if own:
            e["status"] = e["filled_by"] = None
        elif not (z["status"] in ("same", "there") and e["status"] == "filled"):
            e["status"], e["filled_by"] = z["status"], z["filled_by"]
        # Without a reader, an entry is there only for what Z: lacks.
        if any(e[r] is not None for r in _ROLES) or (not own and e["status"] in _READS):
            files[key] = e
        else:
            files.pop(key, None)
        if not files and not os.path.isfile(file):
            return None
        new = ("\n".join(_reads_lines(at["folder"], files)) + "\n").encode("utf-8")
        if not os.path.isfile(file) or Path(file).read_bytes() != new:
            os.makedirs(os.path.dirname(file), exist_ok=True)
            Path(file).write_bytes(new)
        if read is not None:
            _reads_report(os.path.dirname(file), at["folder"], files, read["mode"])
        return z
    except Exception as exc:  # noqa: BLE001 - see the docstring
        if read is not None:
            read["failed"]("The list of the files read, or the report, with a line", exc)
            return None
        _warn("REVIEW_CHECK_FAILED", fn, path=str(path),
              message=f"The list of the files only read could not be brought up to date with {os.path.basename(str(path))}: "
                      f"{exc}. The file itself was read.",
              why="Z: or the folder for records could not be read or written.",
              fix="check the folder dw_records_dir names, then read the file again.")
        return None


# ---------------------------------------------------------------------------
# The producer's report
# ---------------------------------------------------------------------------
# When the session sets ``dw_records_dir``, a producer's dw_save() of a file of
# the working data puts an entry into <dw_records_dir>/<folder>/produced.yml:
# what was saved, by whom, whether it changed since the last deposit, whether
# it is in the deposit and on Z:, the codes of the warnings of that save, and
# the inputs its record names.  The producer's report, report_producer.md, is
# made from the entries, beside it.  The same in R (dw_review.R) and Stata
# (_dw_review.ado); parity case produced_report.

_PRODUCED = ("saved_by", "saved_at", "saved_with", "sha256", "keys", "vintage", "changed", "deposit", "z", "codes")


def _produced_before(path: Any, start: int) -> Optional[Dict[str, Any]]:
    """What a producer's save must know before the file is written; ``None``
    when no entry is to be written.  ``start``: how many warnings and notes
    the session had when the save began."""
    from .dw_io import _two_places
    if _state._get("dw_records_dir") in (None, ""):
        return None
    at = _two_places(str(path))
    if at["teams"] is None or not at["wrk"]:
        return None
    was = _str((_side(at["teams"]) or {}).get("sha256"))
    return {"at": at, "was": was.lower() if was else None, "there": os.path.isfile(at["teams"]), "start": start}


def _produced_place(path: str, copy: Optional[str], state: str) -> str:
    """How a copy of the file just saved stands: ``in place``, ``missing``,
    ``different``, ``no record``, ``not connected`` or ``no Z:``."""
    if state != "here":
        return "no Z:" if state == "none" else "not connected"
    if copy is None or not os.path.isfile(copy):
        return "missing"
    if os.path.getsize(path) != os.path.getsize(copy):
        return "different"
    if not os.path.isfile(path + _SIDE):
        return "in place"
    if not os.path.isfile(copy + _SIDE):
        return "no record"
    return "in place" if os.path.getsize(path + _SIDE) == os.path.getsize(copy + _SIDE) else "different"


def _produced_after(path: Any, before: Dict[str, Any], x: Any, isid: Optional[Sequence[str]],
                    sha: Optional[str]) -> Optional[str]:
    """Put a producer's save into the folder's ``produced.yml``, and write its
    report.  Never stops: the file is saved by the time this runs."""
    from .dw_io import _written_with
    path = str(path).replace("\\", "/")
    try:
        at = before["at"]
        codes = sorted({str(r["code"]) for r in _LOG[before["start"]:]})
        dir_ = _dir("dw_save", "producer's report")
        if dir_ is None:
            return None
        # The record beside the file is of an earlier save when this one wrote none.
        rec = (_side(path) or {}) if sha is not None else {}
        sha = (_str(sha) or _sha256_file(path)).lower()
        meta = rec.get("metadata") if isinstance(rec.get("metadata"), dict) else {}
        inputs = []
        for i in meta.get("inputs") if isinstance(meta.get("inputs"), list) else []:
            i = i if isinstance(i, dict) else {"file": i}
            if _str(i.get("file")):
                inputs.append({"file": i["file"], "sha256": _str(i.get("sha256"))})
        by = _written_with()
        place = at["teams"]
        entry: Dict[str, Any] = {
            "saved_by": _str(rec.get("user")) or _str(_current_user()),
            "saved_at": _str(rec.get("written_at")) or _now_iso(),
            "saved_with": f"{by['language']} {by['version']}, cso-toolkit {by['toolkit']}",
            "sha256": sha, "rows": _int(len(x)) if hasattr(x, "columns") and hasattr(x, "__len__") else None,
            "keys": ", ".join(_keys_of(isid)) or None,
            "vintage": _str(rec.get("vintage")) or _str(meta.get("vintage")),
            "changed": ("first deposit" if not before["there"] else "not known" if before["was"] is None
                        else "no" if before["was"] == sha else "yes"),
            "deposit": _produced_place(path, place, "here" if at["deposit"] else "away"),
            "z": _produced_place(path, at["z"], at["z_state"]),
            "codes": " ".join(codes) or None, "inputs": inputs}
        base = f"{str(dir_).rstrip('/')}/{at['folder']}"
        file = f"{base}/produced.yml"
        files = _produced_read(file)
        files[at["key"]] = entry
        # An entry stays while its file is beside the one saved, or in the deposit.
        ups = [p[: len(p) - len(at["key"])] for p in (path, place)]
        files = {k: f for k, f in files.items() if k == at["key"] or any(os.path.isfile(u + k) for u in ups)}
        os.makedirs(base, exist_ok=True)
        for to, lines in ((file, _produced_lines(at["folder"], files)),
                          (f"{base}/report_producer.md", _produced_report(at["folder"], files, _reads_read(f"{base}/reads.yml")))):
            with open(to, "wb") as fh:
                fh.write(("\n".join(lines) + "\n").encode("utf-8"))
        return file
    except Exception as exc:  # noqa: BLE001 - see the docstring
        _warn("REPORT_NOT_WRITTEN", "dw_save", path=path,
              message=f"The producer's report could not be brought up to date with {os.path.basename(path)}: {exc}. "
                      "The file itself was saved.",
              why="the folder for records could not be read or written to.",
              fix="check the folder `dw_records_dir` names, then save the file again.")
        return None


def _produced_read(file: str) -> Dict[str, Dict[str, Any]]:
    """The entries of ``produced.yml``; one without the format's fields is dropped."""
    if not os.path.isfile(file):
        return {}
    try:
        import yaml

        with open(file, encoding="utf-8") as fh:
            y = yaml.safe_load(fh)
    except Exception:  # noqa: BLE001 - an unreadable file is rewritten
        return {}
    if not isinstance(y, dict) or not isinstance(y.get("files"), dict):
        return {}
    out: Dict[str, Dict[str, Any]] = {}
    for key, f in y["files"].items():
        if not isinstance(f, dict) or _str(f.get("sha256")) is None:
            continue
        inputs = [{"file": i["file"], "sha256": _str(i.get("sha256"))}
                  for i in (f.get("inputs") if isinstance(f.get("inputs"), list) else [])
                  if isinstance(i, dict) and _str(i.get("file"))]
        out[str(key)] = {**{k: _str(f.get(k)) for k in _PRODUCED}, "rows": _int(f.get("rows")), "inputs": inputs}
    return out


def _produced_lines(folder: str, files: Dict[str, Dict[str, Any]]) -> List[str]:
    """The lines of ``produced.yml``, written by hand as those of the review file."""
    out = [f"# What was saved in {folder}, and where it is.",
           "# Written by dw_save() in producer mode, one entry per file it saved. Do not edit.", "files:"]
    for k in sorted(files, key=lambda k: k.encode("utf-8")):
        f = files[k]
        out.append(f"  {_q(k)}:")
        for x in _PRODUCED:
            out.append(f"    {x}: {_q(f[x])}")
            if x == "sha256":
                out.append(f"    rows: {_n(f['rows'])}")
        if f["inputs"]:
            out += ["    inputs:"] + [f"      - {{file: {_q(i['file'])}, sha256: {_q(i['sha256'])}}}" for i in f["inputs"]]
        else:
            out.append("    inputs: []")
    return out


def _produced_report(folder: str, files: Dict[str, Dict[str, Any]],
                     reads: Optional[Dict[str, Dict[str, Optional[str]]]] = None) -> List[str]:
    """The lines of the producer's report, from the entries and nothing else."""
    def by(xs: Any) -> List[str]:
        return sorted(xs, key=lambda k: k.encode("utf-8"))

    def some(k: str) -> List[str]:
        return by({f[k] for f in files.values() if f[k]})

    def cell(x: Optional[str]) -> str:
        return (x or "").replace("|", "\\|")

    def list_of(title: str, xs: Sequence[str]) -> List[str]:
        return ["", f"## {title}", "", *([f"- {x}" for x in xs] or ["Nothing."])]

    keys = by(files)
    fine = ("in place", "no Z:")
    left = [k for k in keys if files[k]["deposit"] != "in place" or files[k]["z"] not in fine]
    no_z = all(f["z"] == "no Z:" for f in files.values())
    places = "in the deposit (the project names no Z:)" if no_z else "in the deposit and on Z:"
    out = [f"# Producer's report: {folder}", "",
           "> - **Produced by:** " + ", ".join(some("saved_by") + some("saved_at")[-1:] + some("saved_with")),
           "> - **Mode:** producer", "",
           f"**Files:** {len(keys)} saved; {len(keys) - len(left)} in place {places}, {len(left)} not", "",
           "| File | Rows | Keys | Vintage | Changed since the last deposit | In the deposit | On Z: |",
           "|---|---|---|---|---|---|---|"]
    for k in keys:
        f = files[k]
        out.append(f"| {cell(k)} | {'' if f['rows'] is None else f['rows']} | {cell(f['keys'])} | {cell(f['vintage'])} | "
                   f"{f['changed'] or ''} | {f['deposit'] or ''} | {f['z'] or ''} |")
    sources = [f"{k}: from {i['file']}" + (f", SHA-256 {i['sha256'][:12]}" if i["sha256"] else "") + "."
               for k in keys for i in files[k]["inputs"]]
    return [*out,
            *list_of("Sources, as the files' records name them", sources),
            *list_of("Warnings", [f"{k}: {files[k]['codes'].replace(' ', ', ')}." for k in keys if files[k]["codes"]]),
            *list_of("Left for somebody",
                     [f"{k}: in the deposit it is {files[k]['deposit']}." for k in keys if files[k]["deposit"] != "in place"]
                     + [f"{k}: on Z: it is {files[k]['z']}." for k in keys if files[k]["z"] not in fine]),
            *_reads_section(reads or {}, "producer")]
