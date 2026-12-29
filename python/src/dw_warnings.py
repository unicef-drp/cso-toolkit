"""dw_warnings -- warnings a program can read (#602).

Some of the toolkit's warnings carry a code, so that a script, a check or a
language model can act on them without reading the sentence. The list of codes
is ``conformance/warning_codes.json``; R and Stata have the same table as
``_CODES`` below, and ``conformance/tests/test_warning_codes.py`` compares them.
"""
from __future__ import annotations

import contextlib
import json
import os
import sys
import warnings
from pathlib import Path
from typing import Any, Dict, Iterator, List, Optional, Type

import pandas as pd

from . import _state
from .dw_project import _current_user, _now_iso, _sha256_file, _str1

__all__ = ["DwDeprecationWarning", "DwError", "DwWarning", "dw_warnings"]

# code: level in a producer's session, in a reviewer's, and whether the
# finding is about a file.
_CODES = {
    "AGGREGATE_NO_COUNTRY_COLUMN": ("warning", "warning", False),
    "AGGREGATE_ROWS_DROPPED": ("warning", "warning", False),
    "COMPARE_CURRENT_EMPTY": ("warning", "warning", False),
    "COMPARE_LOG_DIFFERS": ("warning", "warning", False),
    "COMPARE_REFERENCE_EMPTY": ("warning", "warning", False),
    "DOWNLOAD_COPY_FAILED": ("warning", "warning", True),
    "DOWNLOAD_NO_MANIFEST": ("warning", "warning", False),
    "DOWNLOAD_RECORD_NOT_COPIED": ("warning", "warning", False),
    "DOWNLOAD_REPLACED": ("note", "note", True),
    "DRIVE_NOT_MAPPED": ("warning", "warning", False),
    "FETCH_COPY_CHANGED": ("stop", "stop", True),
    "FETCH_COPY_NOT_CHECKED": ("warning", "warning", True),
    "FETCH_METADATA_RESERVED": ("warning", "warning", False),
    "FETCH_METADATA_UNNAMED": ("warning", "warning", False),
    "FETCH_NEW": ("note", "warning", True),
    "FETCH_NOT_DEPOSITED": ("warning", "warning", True),
    "FETCH_NOT_UTF8": ("warning", "warning", False),
    "FETCH_NO_RECORD": ("warning", "warning", True),
    "FETCH_OLD_FORMAT": ("note", "warning", True),
    "FETCH_REPLACED": ("note", "note", True),
    "FETCH_REQUEST_DIFFERS": ("stop", "stop", True),
    "FETCH_REQUEST_NOT_COMPARED": ("note", "warning", True),
    "FETCH_VERSION_IGNORED": ("warning", "warning", False),
    "GROUP_COUNTRY_OUTSIDE": ("warning", "warning", False),
    "GROUP_SEVERAL_NAMES": ("warning", "warning", False),
    "MERGE_HOW_DIFFERS": ("warning", "warning", False),
    "NESTWEIGHT_MISSING_STRATUM": ("warning", "warning", False),
    "PROJECT_RECORD_NOT_UPDATED": ("warning", "warning", True),
    "PROVENANCE_OUTPUT_CHANGED": ("warning", "warning", False),
    "REGISTER_FINDINGS": ("warning", "warning", False),
    "REPORT_COLUMN_NOT_FOUND": ("warning", "warning", False),
    "REVIEW_CHECK_FAILED": ("warning", "warning", True),
    "REVIEW_NO_FOLDER": ("warning", "warning", False),
    "RUN_OUTPUT_EMPTY": ("warning", "warning", False),
    "RUN_RECORD_INCOMPLETE": ("warning", "warning", False),
    "SAVE_ARGUMENT_IGNORED": ("warning", "warning", False),
    "SAVE_MIRROR_FAILED": ("warning", "warning", True),
    "SAVE_RECORD_INCOMPLETE": ("warning", "warning", True),
    "STAGE_SOURCE_CHANGED": ("warning", "warning", True),
    "SYNC_BEHIND_TARGET": ("warning", "warning", False),
    "SYNC_FILES_REMOVED": ("warning", "warning", False),
    "SYNC_NAMES_REMOVED": ("warning", "warning", False),
    "SYNC_NEWER_RELEASE": ("note", "note", False),
    "SYNC_NO_YAML": ("warning", "warning", False),
    "SYNC_PINS_DIFFER": ("warning", "warning", False),
    "SYNC_TAG_MOVED": ("warning", "warning", False),
    "USE_COLS_NOT_MATCHED": ("warning", "warning", True),
    "USE_COPIES_DIFFER": ("warning", "warning", True),
    "USE_FILE_CHANGED": ("warning", "warning", True),
    "USE_FROZEN_ROOT_NOT_SET": ("warning", "warning", False),
    "USE_LOCAL_COPY": ("warning", "warning", True),
}

_FIELDS = ["code", "level", "function", "mode", "user", "language", "toolkit_version", "at",
           "message", "why", "fix", "path", "sha256", "fetched_at", "fetched_by", "fetched_with"]

_LOG: List[Dict[str, Optional[str]]] = []
_muted = False   # set by _quiet()


class DwWarning(UserWarning):
    """A warning of the toolkit that carries a code.

    ``code`` is the code and ``dw`` a dict with every field of
    :func:`dw_warnings`.
    """

    def __init__(self, text: str, dw: Optional[Dict[str, Optional[str]]] = None) -> None:
        super().__init__(text)
        self.dw = dict(dw or {})
        self.code = self.dw.get("code")


class DwDeprecationWarning(DwWarning, DeprecationWarning):
    """A :class:`DwWarning` about an argument that is no longer used.

    It is a ``DeprecationWarning`` too, so a filter for those still finds it.
    """


class DwError(RuntimeError):
    """An error of the toolkit that carries a code.

    ``code`` is the code and ``dw`` a dict with every field of
    :func:`dw_warnings`.
    """

    def __init__(self, text: str, dw: Optional[Dict[str, Optional[str]]] = None) -> None:
        super().__init__(text)
        self.dw = dict(dw or {})
        self.code = self.dw.get("code")


def _warn_file(path: str) -> Dict[str, Optional[str]]:
    """What a warning says about a file, read from the file's record."""
    try:
        with open(f"{path}.provenance.json", encoding="utf-8") as f:
            rec: Any = json.load(f)
    except (OSError, ValueError):
        rec = None
    rec = rec if isinstance(rec, dict) else {}
    meta = rec.get("metadata") if isinstance(rec.get("metadata"), dict) else {}
    written_with = rec.get("written_with") if isinstance(rec.get("written_with"), dict) else {}
    # A copy converted to an open format (dw_api.py) was fetched by whoever
    # wrote the old one.
    source = meta.get("converted_from") if isinstance(meta.get("converted_from"), dict) else {}
    language = _str1(written_with.get("language"))
    if language is None:
        language = {".rds": "R", ".pkl": "Python"}.get(Path(path).suffix.lower())
    try:
        sha: Optional[str] = _sha256_file(path).lower()
    except OSError:
        sha = None
    return {"path": str(path), "sha256": sha,
            "fetched_at": _str1(meta.get("fetched_at")) or _str1(rec.get("written_at")),
            "fetched_by": _str1(source.get("user")) or _str1(rec.get("user")), "fetched_with": language}


@contextlib.contextmanager
def _quiet() -> Iterator[None]:
    """Run one of the toolkit's own inner calls without its warnings.

    What the caller is not shown is not kept either: neither
    :func:`dw_warnings` nor the run's ``warnings.jsonl`` has it. A stop still
    stops.
    """
    global _muted
    was, _muted = _muted, True
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            yield
    finally:
        _muted = was


def _warn(code: str, fn: str, message: str, why: str, fix: str,
          path: Optional[str] = None, category: Type[DwWarning] = DwWarning) -> Dict[str, Optional[str]]:
    """Raise a warning or an error, or show a note, that carries a code.

    Shown at once, whatever ``verbose`` is; kept for :func:`dw_warnings`; and
    added to ``warnings.jsonl`` in the folder ``CSO_RUN_DIR`` names, which a
    run of ``dw_run()`` in R or Stata sets.
    """
    if code not in _CODES:
        raise ValueError(f"[cso_toolkit.{fn}] Unknown warning code {code}.")
    producer, reviewer, _ = _CODES[code]
    mode = _str1(_state._get("dw_mode"))
    level = reviewer if mode == "reviewer" else producer
    if _muted and level != "stop":
        return {}
    from .dw_io import _TOOLKIT_VERSION
    rec: Dict[str, Optional[str]] = dict.fromkeys(_FIELDS)
    rec.update(code=code, level=level, function=fn, mode=mode,
               user=_current_user(), language="Python", toolkit_version=_TOOLKIT_VERSION,
               at=_now_iso(),
               message=message, why=why, fix=fix)
    if path is not None:
        rec.update(_warn_file(str(path)))
    _LOG.append(rec)

    run_dir = os.environ.get("CSO_RUN_DIR", "")
    if run_dir and os.path.isdir(run_dir):
        try:
            with open(os.path.join(run_dir, "warnings.jsonl"), "a", encoding="utf-8", newline="\n") as f:
                f.write(json.dumps(rec, ensure_ascii=False, separators=(",", ":")) + "\n")
        except OSError:
            pass

    known = [p for p in (rec["fetched_at"], rec["fetched_by"] and f"by {rec['fetched_by']}",
                         rec["fetched_with"] and f"with {rec['fetched_with']}") if p]
    text = (f"[cso_toolkit.{fn}] {code}{' (note)' if rec['level'] == 'note' else ''}: {message}"
            + (f"\n  File: {rec['path']}" if rec["path"] else "")
            + (f"\n  Fetched: {' '.join(known)}" if known else "")
            + f"\n  Why: {why}\n  Fix: {fix}")
    if rec["level"] == "stop":
        raise DwError(text, rec)
    if rec["level"] == "note":
        print(text, file=sys.stderr)
    else:
        # The first caller outside the package. A registry of its own: Python
        # otherwise shows a repeated warning only once for each line of code.
        frame = sys._getframe(1)
        while frame.f_back is not None and frame.f_globals.get("__package__") == __package__:
            frame = frame.f_back
        warnings.warn_explicit(category(text, rec), None, frame.f_code.co_filename, frame.f_lineno,
                               module=frame.f_globals.get("__name__"), registry={})
    return rec


def dw_warnings(clear: bool = False) -> pd.DataFrame:
    """The warnings and notes of this session, as a table.

    The codes are the same in R, Python and Stata. Each warning or note is
    shown when it happens, whatever ``verbose`` is, and kept; this function
    returns those kept. A note is not a warning: a producer who fetches a new
    series sees ``FETCH_NEW`` as a note. A stop is an error, a
    :class:`DwError`.

    To act on a warning as it happens, record it with
    ``warnings.catch_warnings(record=True)`` and read ``w.message.code`` and
    ``w.message.dw``; it is a :class:`DwWarning`.

    Parameters
    ----------
    clear
        ``True`` also forgets them, so that the next call returns only what
        came after.

    Returns
    -------
    pandas.DataFrame
        One row per finding, in the order they came; no row when
        there are none. Columns: ``code``, ``level`` (``"warning"``,
        ``"note"`` or ``"stop"``), ``function``, ``mode``, ``user``, ``language``,
        ``toolkit_version``, ``at`` (UTC), ``message``, ``why``, ``fix``, and,
        when it is about a file, ``path``, ``sha256``, ``fetched_at``,
        ``fetched_by`` and ``fetched_with`` (the language). ``None`` where a
        value is not known.

    Examples
    --------
    >>> from cso_toolkit import dw_warnings
    >>> _ = dw_warnings(clear=True)
    >>> len(dw_warnings())
    0
    """
    out = pd.DataFrame(list(_LOG), columns=_FIELDS, dtype=object)
    if clear:
        _LOG.clear()
    return out
