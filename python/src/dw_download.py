"""dw_download -- save original source files, as published, in the raw data folder.

Python port of ``r/R/dw_download.R``. Some sources are files published at a
web address that a project keeps as they are: a statistical office's bulk
files, for example.

* :func:`dw_download_raw` downloads one file, checks it, and saves it with
  its provenance;
* :func:`dw_download_files` downloads a list of files, and leaves a manifest
  of the download in the records of the runs.

Neither is part of a pipeline run: they are called by hand, when a source
publishes a new edition. A run reads the raw data folder and never the
network.

Mode contract: the file goes to ``teamsRawData``. In a producer session that
is the deposit, and the file is also copied to the Z: drive when it is
available. In a reviewer session it is the reviewer's sandbox: a reviewer
may download, to check that the deposited files are still the publisher's,
but never into the deposit or onto Z:. This is the one place where a
reviewer session reaches the network; ``dw_use(<url>)`` and
``dw_api_fetch()`` do not.

Which addresses: only those the session lists in ``dw_url_allowlist``, the
rule ``dw_use(<url>)`` has.

Provenance: ``<file>.provenance.json`` has the fields :func:`dw_save`
writes, so :func:`dw_provenance_read` reads it. ``metadata["downloads"]``
has one entry for every completed download, oldest first, also when the file
had not changed.

Standard library only for the network (``urllib``). Parity case:
``conformance/cases/download_raw.json``.
"""
from __future__ import annotations

import base64
import binascii
import datetime as _dt
import gzip
import hashlib
import json
import os
import re
import shutil
import tempfile
import urllib.error
import urllib.request
import zipfile
import zlib
from typing import Any, Dict, Iterable, List, Mapping, Optional, Union

import pandas as pd

from . import _state
from ._deprecation import RENAMED_ARG, args_renamed, not_publisher, reviewer_no_overwrite
from .dw_api import _KEPT_DIR, _keep_copy, _keep_folder
from .dw_io import (_content_sha256, _dw_path_is_under_z, _fill_z, _dw_remote_mirrors, _is_allowlisted_url, _is_workbook,
                    _normalize, _place_name, _places_made, _places_say, _read_keep, _record_reads,
                    _rel_under, _resolve_for_read, _run_fetch, _run_input, _save_at, _save_not_in_git, _sha256_file, _sha_once, _swap_root, _text_places, _use_at, _written_with, dw_is_canonical,
                    dw_toolkit_version)
from .dw_project import _base_key, _base_set, _current_user, _git_info, _now_iso, _where
from .dw_warnings import _made_by_read, _record_of, _stop, _warn

__all__ = ["dw_download_files", "dw_download_raw", "dw_unzip"]

#: The types of file that can be checked after a download.
_TYPES = ("gz", "zip", "xlsx")
_COLUMNS = ["file", "status", "bytes", "sha256", "last_modified", "same_as_deposit", "z", "z_filled_by"]


def _say(fn: str, v: bool, *parts: str) -> None:
    if v:
        print(f"[cso_toolkit.{fn}] " + "".join(parts))


def _envelope(fn: str, what: str, why: str, fix: str) -> str:
    return f"[cso_toolkit.{fn}] {what}\n  Why: {why}\n  Fix: {fix}"


def _one(x: Any) -> bool:
    return isinstance(x, str) and bool(x)


def _fetch(url: str, path: str) -> Dict[str, Any]:
    """Save an address to a file, and return what the server says about it.

    The one place that reaches the network, so that the tests and the parity
    case can stand in for it. Returns ``bytes``, ``md5`` (hex) and
    ``last_modified``; ``None`` for what the server does not say.
    """
    request = urllib.request.Request(url, headers={"User-Agent": "cso-toolkit"})
    try:
        with urllib.request.urlopen(request, timeout=1800) as response, open(path, "wb") as out:
            shutil.copyfileobj(response, out, 1 << 20)
            headers = response.headers
    except urllib.error.HTTPError as exc:
        raise OSError(f"the server answered {exc.code}") from exc
    except urllib.error.URLError as exc:
        raise OSError(str(exc.reason)) from exc
    # A body that the server encoded for the transfer has another size and
    # checksum than the file.
    encoded = headers.get("Content-Encoding")
    size = headers.get("Content-Length")
    md5 = headers.get("Content-MD5")
    if md5:
        try:
            md5 = binascii.hexlify(base64.b64decode(md5, validate=True)).decode("ascii")
        except (binascii.Error, ValueError):
            md5 = None
    return {"bytes": int(size) if size and size.isdigit() and not encoded else None,
            "md5": md5 if md5 and not encoded else None,
            "last_modified": headers.get("Last-Modified") or None}


def _md5_file(path: str) -> str:
    h = hashlib.md5()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(65536), b""):
            h.update(block)
    return h.hexdigest()


def _problem(path: str, kind: str, said: Dict[str, Any]) -> Optional[str]:
    """Why a downloaded file cannot be kept, or ``None`` when it can.

    The size and checksum the server gave, then the content: a gzip file
    must read to its end, and a zip or Excel file must list its contents.
    The first bytes are read first, because an error page saved under the
    file's name opens as text without complaint.
    """
    size = os.path.getsize(path) if os.path.exists(path) else 0
    if size == 0:
        return "nothing was received"
    expected = said.get("bytes")
    if expected is not None and size != expected:
        return f"the download is incomplete ({size} bytes of {expected})"
    if said.get("md5") and said["md5"].lower() != _md5_file(path):
        return "the download is damaged (its checksum is not the server's)"
    with open(path, "rb") as f:
        starts = f.read(2)
    if kind == "gz":
        if starts != b"\x1f\x8b":
            return "what the server sent is not a gzip file"
        # gzip.open reads every member of the file, checks the checksum and
        # the size each one gives for its content, and raises when the file
        # ends before a member does. So a file of several members passes
        # (the UN publishes such files), and a file cut short does not.
        try:
            with gzip.open(path, "rb") as g:
                while g.read(1 << 24):
                    pass
        except (OSError, EOFError, zlib.error):
            return "the gzip file cannot be read to its end"
        return None
    what = "an Excel file" if kind == "xlsx" else "a zip file"
    if starts != b"PK":
        return f"what the server sent is not {what}"
    try:
        with zipfile.ZipFile(path) as z:
            inside = z.namelist()
    except (zipfile.BadZipFile, OSError, ValueError, NotImplementedError):
        inside = []
    if not inside:
        return f"the {what.split(' ', 1)[1]} cannot be opened"
    if kind == "xlsx" and "[Content_Types].xml" not in inside:
        return "what the server sent is not an Excel file"
    return None


def _record(side: str) -> Dict[str, Any]:
    """The provenance of a file that is already there (``{}`` when none).

    Raises when it cannot be used, so that a record of earlier downloads is
    repaired and not lost.
    """
    if not os.path.exists(side):
        return {}
    try:
        with open(side, encoding="utf-8") as f:
            old = json.load(f)
        if old is None or _made_by_read(old):       # a read's record is replaced
            old = {}
        if not isinstance(old, dict) or not isinstance(old.get("metadata") or {}, dict):
            raise ValueError("it is not a provenance record")
        done = (old.get("metadata") or {}).get("downloads")
        if isinstance(done, dict):          # one download, not in a list
            done = [done]
        if not (done is None or (isinstance(done, list) and all(isinstance(x, dict) for x in done))):
            raise ValueError("its downloads cannot be read")
        if done:
            old["metadata"]["downloads"] = done
        return old
    except (OSError, ValueError) as exc:
        reason = "it is not JSON" if isinstance(exc, json.JSONDecodeError) else str(exc)
        raise _stop("RECORD_NOT_READABLE", ValueError, _envelope(
            "dw_download_raw",
            f"The provenance file cannot be read: {side} ({reason}). Nothing was saved.",
            "it holds the record of the earlier downloads of this file, which a new record would replace.",
            "repair it, or move it away to start a new record; then call again."), path=side[:-len(".provenance.json")]) from exc


def _put(source: str, to: str) -> None:
    """Copy a file beside its target, then rename it, so that a copy that
    stops half way never has the file's name."""
    part = to + ".part"
    try:
        os.makedirs(os.path.dirname(to), exist_ok=True)
        shutil.copyfile(source, part)
        if os.path.getsize(part) != os.path.getsize(source):
            raise OSError("the copy is incomplete")
        os.replace(part, to)
    except OSError as exc:
        if os.path.isfile(part):
            os.unlink(part)
        raise OSError(f"could not write {to}") from exc


def _ext(name: str) -> str:
    """The end of a download's name: ``csv.gz`` for ``population.csv.gz``."""
    m = re.search(r"(?<=.)((?:\.[A-Za-z][A-Za-z0-9]{0,4})?\.[Gg][Zz])$", name)
    return m.group(1)[1:] if m else name.rsplit(".", 1)[-1]


def _sha_there(path: str, sha: str, content: Optional[str] = None) -> Optional[str]:
    """The SHA-256 of a file that is there; ``sha`` when only SharePoint changed it.

    SharePoint changes the bytes of an Excel file on upload, so a workbook with
    the same content is the same file (issue 679).  ``sha`` and ``content`` are
    of the file it is compared with; ``content`` is ``None`` when that is no
    workbook.  ``None`` when there is no file.
    """
    if not os.path.exists(path):
        return None
    own = _sha256_file(path).lower()
    return sha if own != sha and content is not None and _content_sha256(path) == content else own


def _rec_is_of(rec: Mapping[str, Any], shas: Iterable[Optional[str]], content: Optional[str]) -> bool:
    """Whether a record is that of a file that is there: by its SHA-256, or, for a workbook, its content."""
    return ((_text(rec.get("sha256")) or "").lower() in {x for x in shas if x}
            or (content is not None and _text(rec.get("content_sha256")) == content))


#: The place of the original, as the messages of a download name it.
_HOME_LABEL = {"repo": "the repository", "teams": "the deposit", "z": "Z:"}
_COPIES = {"the deposit": "teams", "Z:": "z"}


def _text(x: Any) -> Optional[str]:
    return None if x is None or x == "" else str(x)


def dw_download_raw(url: str, rel_path: str, vintage: Optional[str] = None, overwrite: bool = False,
                    fill_z: Optional[str] = None, verbose: Optional[bool] = None, debug: Optional[bool] = None, *,
                    replace: Any = RENAMED_ARG) -> pd.DataFrame:
    """Download an original source file into the raw data folder.

    Saves a file that a source publishes at a web address, unchanged, under
    ``teamsRawData``, with a provenance record beside it. For files a
    project keeps as published, such as a statistical office's bulk files.
    It is called by hand when there is a new edition, never by a pipeline
    run.

    The download goes to a temporary file first and is checked there: its
    size and checksum, when the server gives them, and its content (a gzip
    file must read to its end; a zip or Excel file must list its contents).
    A download that fails a check never reaches the folder.

    A file that is already there with the same content is kept, and the
    download is added to its record. One with a different content stops the
    call, unless ``overwrite=True``. Only a producer may ask for that.

    The file that ``overwrite=True`` replaces is never lost. It is kept
    first, with its record, in the folder ``_superseded`` beside it, in each
    place that is overwritten, as
    ``<name>__<fetch time>__<start of its SHA-256>.<ext>``. The call shows
    the note ``DOWNLOAD_REPLACED``, which says where and how large it is (see
    :func:`dw_warnings`). A file that cannot be kept is not replaced: in the
    raw data folder the call stops, and in the deposit or on Z: it warns. The
    toolkit never deletes a kept file.

    In a producer session the file is saved in the deposit and copied to the
    Z: drive when it is available. Each place gets the file and then, at
    once, its record. When only the copy fails, the call warns and the file
    stays saved; the next call completes the copy. In a reviewer session
    ``teamsRawData`` is the reviewer's sandbox, and the call stops if it is
    the deposit: a reviewer may download, to check that the deposited files
    are still the publisher's, but never into the deposit.

    In a project whose ``cso_project.yml`` sets ``places`` (from v0.23.0), a
    producer's download is kept in the repository, on Teams and on Z:, as
    :func:`dw_save` keeps a file. The call stops when the copy on Teams cannot
    be made (``SAVE_COPY_FAILED``); the original and its record stay. An Excel
    workbook is compared by its content, in every project, since SharePoint
    changes the rest of a file that is uploaded.

    The record, ``<file>.provenance.json``, has the fields :func:`dw_save`
    writes (``path``, ``format``, ``written_at``, ``user``, ``dw_mode``,
    ``vintage``, ``sha256``), so :func:`dw_provenance_read` reads it. Under
    ``metadata`` it has the address (``url``), the size (``bytes``), the
    time of the last download (``fetched_at``) and ``downloads``: one entry
    for every completed download, oldest first, with its time, user, size,
    checksum, status, the date of the file on the server
    (``last_modified``) and, when the download replaced a file, the checksum
    of that file (``replaced_sha256``) and the name it is kept under
    (``kept_as``). ``written_at``, ``user`` and
    ``dw_mode`` say who saved the file that is there now; they are empty for
    a file that was placed by hand.

    Parameters
    ----------
    url
        The address of the file: ``http://``, ``https://`` or ``file://``.
        It must match ``dw_url_allowlist``.
    rel_path
        Where to save it, relative to ``teamsRawData`` and inside it: no
        ``..``, drive or root. The name ends in ``.gz``, ``.zip`` or
        ``.xlsx``, the types that can be checked.
    vintage
        The edition, such as ``"2024"``.
    overwrite
        Replace a file whose content is different, and keep the one it
        replaces. A reviewer session stops.
    verbose, debug
        ``None`` follows the session (:func:`dw_verbosity`).
    fill_z
        Reviewer mode only: whether a file that equals the deposit's and is
        not on Z: is added there, as in :func:`cso_toolkit.dw_save`.
        ``None`` (the default) takes the session's ``dw_fill_z``.
    replace
        Renamed ``overwrite`` in v0.21.0; using it raises an error.

    Returns
    -------
    pandas.DataFrame
        One row: ``file`` (``rel_path``), ``status`` (``"new"``, ``"same"``
        or ``"replaced"``), ``bytes``, ``sha256``, ``last_modified`` (the
        date of the file on the server, ``None`` when it gives none) and
        ``same_as_deposit`` (does the file equal the one at the same place
        under ``teamsRawDataCanonical``; ``None`` when the deposit does not
        have it), and ``z`` and ``z_filled_by`` (in a reviewer session, for a
        file equal to the deposit's: what Z: has at its place, and who put it
        there if a review did; else ``None``).

    Raises
    ------
    ValueError
        An argument that cannot be used, a place outside the raw data
        folder, a type of file that cannot be checked, or a provenance file
        that cannot be read.
    PermissionError
        An address that is not in ``dw_url_allowlist``, or a reviewer
        session that passes ``overwrite=True`` or whose raw data folder is
        the deposit.
    FileExistsError
        The file is different from the one already there, without
        ``overwrite=True``.
    OSError
        The download failed, did not pass a check, or could not be written.

    Examples
    --------
    A source file, here a local one, stands for the publisher's site:

    >>> import gzip, tempfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_download_raw
    >>> site, raw = Path(tempfile.mkdtemp()), tempfile.mkdtemp()
    >>> with gzip.open(site / "population.csv.gz", "wb") as f:
    ...     _ = f.write(b"area,value\\nBFA,22\\n")
    >>> _state.configure(teamsRawData=raw, teamsRawDataCanonical=raw, dw_url_allowlist=["^file://"])
    >>> address = (site / "population.csv.gz").as_uri()
    >>> r = dw_download_raw(address, "census/2024/population.csv.gz", vintage="2024", verbose=False)
    >>> r["status"].tolist()
    ['new']

    A second download finds the same file, and adds itself to the record:

    >>> dw_download_raw(address, "census/2024/population.csv.gz", vintage="2024", verbose=False)["status"].tolist()
    ['same']
    """
    args_renamed("dw_download_raw", {"replace": "overwrite"}, {"replace": replace})
    v, d = _state._vd(verbose, debug)
    return _frame([_download(url, rel_path, vintage, overwrite, fill_z, v, d)])


def _frame(rows: List[Dict[str, Any]], key: bool = False) -> pd.DataFrame:
    """The rows as the data frame both functions return."""
    cols = (["key"] if key else []) + _COLUMNS
    out = pd.DataFrame({c: pd.Series([r[c] for r in rows], dtype=object) for c in cols}, columns=cols)
    return out.astype({"bytes": "int64"})


def _download(url: Any, rel_path: Any, vintage: Any, overwrite: Any, fill_z: Any, v: bool, d: bool) -> Dict[str, Any]:
    """One download, as :func:`dw_download_raw` documents it; returns the row."""
    fn = "dw_download_raw"
    if not _one(url) or not re.match(r"^(https?|file)://", url):
        raise ValueError(_envelope(fn, "`url` must be one address that starts with http://, https:// or file://.",
                                   "it is where the file is published.", "pass the full address of one file."))
    if isinstance(rel_path, os.PathLike):
        rel_path = os.fspath(rel_path)
    if not _one(rel_path):
        raise ValueError(_envelope(fn, "`rel_path` must be one path.",
                                   "it says where the file is saved, under teamsRawData.",
                                   'pass a path from the raw data folder, such as "source/2024/file.csv.gz".'))
    if vintage is not None and not _one(vintage):
        raise ValueError(_envelope(fn, "`vintage` must be one string, or None.",
                                   "it names the edition in the file's record.",
                                   'pass the edition, such as vintage="2024", or leave it out.'))
    if not isinstance(overwrite, bool):
        raise ValueError(_envelope(fn, "`overwrite` must be True or False.",
                                   "it says whether a file with a different content may be replaced.",
                                   "pass overwrite=True only after finding out what changed."))
    not_publisher(fn, "downloads nothing")
    fill_z = _fill_z(fn, fill_z)
    reviewer_no_overwrite(fn, "a downloaded file", overwrite)
    rel = rel_path.replace("\\", "/")
    if re.match(r"^([A-Za-z]:|/|~)", rel) or ".." in rel.split("/"):
        raise ValueError(_envelope(fn, f"The place must be inside the raw data folder: {rel_path}",
                                   'a path with "..", a drive or a root would save the file somewhere else.',
                                   'give a path from the raw data folder, without "..".'))
    name = rel.rsplit("/", 1)[-1]
    kind = name.rsplit(".", 1)[-1].lower() if "." in name else ""
    if kind not in _TYPES:
        raise _stop("FORMAT_NOT_SUPPORTED", ValueError, _envelope(fn, f"{name}: a file of this type cannot be checked, so it is not downloaded.",
                                   "a download is kept only when its content can be checked: .gz, .zip and .xlsx files.",
                                   "download the compressed file the source publishes, or place this file by hand."))
    if not _is_allowlisted_url(url):
        allow = _state._get("dw_url_allowlist", ())
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError, _envelope(
            fn, f"This address is not in `dw_url_allowlist`: {url}",
            "the toolkit fetches only from the sites the session lists (now: "
            f"{', '.join(allow) if allow else '<empty>'}).",
            "add the site to dw_url_allowlist with _state.configure()."))
    raw_root = _state._get("teamsRawData")
    if isinstance(raw_root, os.PathLike):
        raw_root = os.fspath(raw_root)
    if not _one(raw_root):
        raise ValueError(_envelope(fn, "The session is not configured: `teamsRawData` is not set, so nothing was downloaded.",
                                   "the file is saved under the raw data folder that the session sets.",
                                   "set it with _state.configure(teamsRawData=...), then call again."))
    dest = f"{raw_root.rstrip('/')}/{rel}"
    mode = _state._mode(fn) or "unknown"
    if mode == "reviewer" and (dw_is_canonical(dest) or _dw_path_is_under_z(dest)):
        raise _stop("WRITE_NOT_ALLOWED", PermissionError, _envelope(fn, f"A reviewer session does not download into the deposit: {dest}",
                                        "only a producer session writes to the deposit and to Z:.",
                                        "use the session's reviewer mode, where teamsRawData is your sandbox."), path=dest)
    # The places: the raw data folder and, for a producer only, the copies
    # that dw_save() also makes.
    # In a project that sets `places`, the original's place first.
    at = _save_at(dest, compare=False) if mode == "producer" else None
    first = "the raw data folder"
    if at is not None:
        dest, first = at["path"], _HOME_LABEL[at["home"]]
    places: Dict[str, str] = {first: dest}
    if mode == "producer":
        mirrors = _dw_remote_mirrors(dest) if at is None else {"teams": at["teams_copy"], "z": at["z_copy"]}
        for label, key in (("the deposit", "teams"), ("Z:", "z")):
            m = mirrors.get(key)
            if m and _normalize(m) != _normalize(dest):
                places[label] = str(m)
    sides = {k: p + ".provenance.json" for k, p in places.items()}
    records = {k: _record(s) for k, s in sides.items()}     # read before anything is written
    if d:
        _say(fn, True, "places: ", " | ".join(places.values()))

    _say(fn, v, "Downloading ", name)
    work = tempfile.mkdtemp(prefix="dw_download_")
    try:
        tmp = os.path.join(work, name)
        try:
            said = _fetch(url, tmp)
        except Exception as exc:  # noqa: BLE001 - every failure of the download is reported the same way
            text = _envelope(fn, f"{name} could not be downloaded: {exc}. Nothing was saved.",
                             f"the address is {url}",
                             "check the address and the connection, then call again.")
            if str(exc).startswith("the server answered"):
                raise _stop("SOURCE_REFUSED", OSError, text) from exc
            raise _stop("SOURCE_NO_ANSWER", OSError, text) from exc
        problem = _problem(tmp, kind, said)
        if problem is not None:
            raise _stop("COPY_DAMAGED", OSError, _envelope(fn, f"{name}: {problem}. Nothing was saved.",
                                    "a file that is incomplete or of another type would be read as the source's.",
                                    "call again; if it happens again, open the address in a browser to see what the site sends."))
        size = os.path.getsize(tmp)
        sha = _sha256_file(tmp).lower()

        # Every place is looked at before any of them is written to.
        content = _content_sha256(tmp) if _is_workbook(tmp) else None
        was = {k: _sha_there(p, sha, content) for k, p in places.items()}
        same = {k: w == sha for k, w in was.items()}
        different = [k for k, w in was.items() if w is not None and w != sha]
        if different and not overwrite:
            raise _stop("FILE_DIFFERS", FileExistsError, _envelope(
                fn, f"{name} is different from the file already in {' and '.join(different)}. Nothing was saved.\n  "
                + "\n  ".join(places[k] for k in different),
                "a file that is there is never replaced unless asked: the source may have corrected it, "
                "or the file there may be another one.",
                "find out what changed. A reviewer session does not replace the file: delete the sandbox copy, then call again."
                if mode == "reviewer" else "find out what changed; then call again with overwrite=True."), path=places[different[0]])
        # With `places`, a file that a colleague already saved is not new.
        first_same = same[first] if at is None else any(same.values()) and not different
        status = "replaced" if different else "same" if first_same else "new"

        # Each file that is about to be replaced is kept first, where it is
        # (#601). Where that cannot be done, the file is not replaced: in the
        # raw data folder the call stops, and elsewhere it warns, as for a
        # failed copy.
        kept: Dict[str, str] = {}
        not_kept: Dict[str, OSError] = {}
        for k in different:
            try:
                _keep_folder(places[k], fail=lambda _, exc: exc)
                kept[k] = _keep_copy(places[k], ext=_ext(name), fail=lambda _, exc: exc)["kept"]
            except OSError as exc:
                if k == first:
                    raise OSError(_envelope(
                        fn, f"The file that would be replaced could not be kept: {places[k]} ({exc}). Nothing was replaced.",
                        "an overwrite never drops a file that a result may have been made from.",
                        f"check that you can write to the {_KEPT_DIR} folder beside it, then call again.")) from exc
                not_kept[k] = exc
        kept_as = {k: f"{_KEPT_DIR}/{os.path.basename(p)}" for k, p in kept.items()}

        now = _now_iso()
        user = _current_user()

        # The earlier downloads recorded in any place, once each, oldest first.
        history: List[Dict[str, Any]] = []
        for r in records.values():
            for entry in (r.get("metadata") or {}).get("downloads") or []:
                if entry not in history:
                    history.append(entry)
        history.sort(key=lambda x: _text(x.get("fetched_at")) or "")

        # A file that stays is described as it is: a workbook with the same
        # content can have other bytes than the ones that came now. Its record
        # is the first that describes it: the one of the repository can be that
        # of an earlier file.
        own_sha, own_size, source, own = sha, size, tmp, None
        if first_same:
            there = places[first if same[first] else next(k for k, x in same.items() if x)]
            its_sha = _sha256_file(there).lower()
            own = next((r for r in records.values() if _rec_is_of(r, (sha, its_sha), content)), None)
            own_sha = its_sha if own is None else str(own["sha256"]).lower()
            if own_sha != sha:
                own_size, source = os.path.getsize(there), there
                was_size = ((own or {}).get("metadata") or {}).get("bytes")
                if own_sha != its_sha and isinstance(was_size, (int, float)):
                    own_size = int(was_size)

        # Fields that this function does not set, such as a note, are kept.
        prov = dict(own or next((r for r in records.values() if r), {}))
        had = prov.get("places") if own is not None else None
        prov.pop("content_sha256", None)   # of the earlier file
        prov.pop("z_copy", None)   # the mark of a copy that a review put on Z: this is the producer's file
        # Who saved these bytes, and when. Not known for a file placed by hand.
        # What saved them: a record from before v0.21.0 does not say (#600).
        written_with = None
        if not first_same:
            saved = (now, user, mode)
            written_with = _written_with()
        elif own is not None:
            saved = tuple(_text(prov.get(k)) for k in ("written_at", "user", "dw_mode"))
            if isinstance(prov.get("written_with"), dict):
                written_with = prov["written_with"]
        else:
            saved = (None, None, None)
        meta = dict(prov.get("metadata") or {})
        prov.update({"path": dest if at is None else at["name"], "format": kind, "written_at": saved[0], "user": saved[1], "dw_mode": saved[2],
                     "written_with": written_with, "vintage": _text(vintage), "sha256": own_sha})
        meta.update({"url": url, "bytes": own_size, "fetched_at": now})
        meta["downloads"] = history + [{
            "fetched_at": now, "user": user, "last_modified": _text(said.get("last_modified")),
            "bytes": size, "sha256": sha, "status": status,
            "replaced_sha256": was[different[0]] if different else None,
            "kept_as": kept_as.get(different[0]) if different else None}]
        prov.pop("metadata", None)
        prov.pop("places", None)
        if content is not None:
            prov["content_sha256"] = content
        if at is not None:
            prov["places"] = dict(at["pending"])
        prov["metadata"] = meta
        side_tmp = os.path.join(work, "provenance.json")

        def record() -> None:
            with open(side_tmp, "w", encoding="utf-8", newline="\n") as f:
                json.dump(prov, f, indent=2, ensure_ascii=False)
                f.write("\n")

        record()

        def save_in(place: str) -> None:
            if place in not_kept:
                raise OSError(f"the file there could not be kept: {not_kept[place]}")
            if not same[place]:
                _put(source, places[place])
            _put(side_tmp, sides[place])

        try:
            save_in(first)
        except OSError as exc:
            raise OSError(_envelope(fn, f"{name}: {exc}",
                                    "the file or its record could not be written in the raw data folder.",
                                    "close the file if it is open, check the folder, then call again.")) from exc
        written = [first]
        for place in list(places)[1:]:
            try:
                save_in(place)
                written.append(place)
            except OSError as exc:
                kept_as.pop(place, None)
                _warn("DOWNLOAD_COPY_FAILED", fn, path=places[first],
                      message=f"{name} is saved in the raw data folder, but the copy to {place} failed: {exc}",
                      why=f"{place} has an earlier version of the file, or none, or not its record.",
                      fix=f"when {place} can be reached, call again; the call completes the copy.")
        if at is not None:
            made = _places_made(at, [_COPIES[k] for k in written if k in _COPIES], had)
            prov["places"] = made
            record()
            for side in [sides[k] for k in written] + ([f"{at['repo']}.provenance.json"] if at["home"] != "repo" else []):
                _put(side_tmp, side)
    finally:
        shutil.rmtree(work, ignore_errors=True)

    if kept_as:
        names: Dict[str, List[str]] = {}
        for k, x in kept_as.items():
            names.setdefault(x, []).append(k)
        copies = ", ".join(f"{x} ({os.path.getsize(kept[ks[0]])} bytes)" + (f" in {' and '.join(ks)}" if len(names) > 1 else "")
                           for x, ks in names.items())
        _warn("DOWNLOAD_REPLACED", fn, f"{name} was replaced in {' and '.join(kept_as)} by a file that is different.",
              why="overwrite was given, and what the address sends now is not the file that was there.",
              fix=f"nothing, if you meant to bring the new file. The earlier one is kept beside it: {copies}.",
              path=places[next(iter(kept_as))])

    _say(fn, v, name, ": ", status, f" (in {' and '.join(kept_as)})" if kept_as else "")
    _run_fetch(fn, dest, status, url=url, rec=prov)
    if at is not None:
        _places_say(at, made, fn, name)
        _base_set(at["root"], at["name"], _base_key(at["path"]))
    canonical = _state._get("teamsRawDataCanonical")
    deposit = f"{os.fspath(canonical).rstrip('/')}/{rel}" if isinstance(canonical, (str, os.PathLike)) and str(canonical) else None
    same_as_deposit = (_sha_there(deposit, sha, content) == sha) if deposit and os.path.exists(deposit) else None
    z: Dict[str, Optional[str]] = {"status": None, "filled_by": None}
    if mode == "reviewer" and same_as_deposit:
        # A reviewer's download that gives the deposit's file again also looks
        # at the file's place on Z: (dw_review.py).
        from .dw_review import _z_check

        z = _z_check(fn, dest, "same" if _sha256_file(str(deposit)).lower() == sha else "same rows", sha, fill_z)
    return {"file": rel, "status": status, "bytes": size, "sha256": sha,
            "last_modified": _text(said.get("last_modified")), "same_as_deposit": same_as_deposit,
            "z": z["status"], "z_filled_by": z["filled_by"]}


# ---------------------------------------------------------------------------
# dw_download_files
# ---------------------------------------------------------------------------

def _safe_name(s: str) -> str:
    s = re.sub(r"[^A-Za-z0-9._-]+", "-", s).strip("-")
    return s or "unknown"


def _is_abs(x: str) -> bool:
    return bool(re.match(r"^([A-Za-z]:|/|\\|~)", x))


def _records_dir() -> Optional[str]:
    """The folder of the records of the runs: the session's ``dw_records_dir``.

    ``None`` when it is not set, or is a relative folder and ``rootFolder``
    is not set.
    """
    x = _state._get("dw_records_dir")
    if isinstance(x, os.PathLike):
        x = os.fspath(x)
    if x is None:
        return None
    if not isinstance(x, str) or not x.strip():
        raise ValueError(_envelope(
            "dw_download_files", "`dw_records_dir` must be one folder name; nothing was downloaded.",
            "it names the folder that keeps the records of the runs, one sub-folder per sector.",
            'set it to one path, such as _state.configure(dw_records_dir="records"), or to None.'))
    x = x.strip()
    if _is_abs(x):
        return os.path.expanduser(x)
    root = _state._get("rootFolder")
    if not isinstance(root, (str, os.PathLike)) or not str(root) or not os.path.isdir(root):
        return None
    return f"{os.fspath(root).rstrip('/')}/{x}"


def _run_folder(records_dir: str, sector: str, mode: str, user: str) -> str:
    """The folder of this download: the time (UTC), the mode and the user,
    as a run's folder is named; ``_2``, ``_3`` when it is taken."""
    stem = "{}_{}_{}".format(_dt.datetime.now(_dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ"),
                             _safe_name(mode), _safe_name(user))
    base = f"{records_dir}/{_safe_name(sector)}/runs"
    folder, k = f"{base}/{stem}", 1
    while os.path.exists(folder):
        k += 1
        folder = f"{base}/{stem}_{k}"
    return folder


def _records_mirrors(records_dir: str) -> Dict[str, str]:
    """Where the shared stores keep the records: the same path from their
    own root as ``records_dir`` has from ``rootFolder``."""
    root = _state._get("rootFolder")
    if _state._get("dw_records_mirror") is False or not isinstance(root, (str, os.PathLike)) or not str(root):
        return {}
    rel = _rel_under(records_dir, root)
    if not rel:
        return {}
    roots = {"teams": _state._get("teamsFolderCanonical"),
             "z": _state._get("dwZDrive") if _state._get("dw_z_available") is True else None}
    return {k: f"{os.fspath(r).rstrip('/')}/{rel}" for k, r in roots.items()
            if isinstance(r, (str, os.PathLike)) and str(r) and _rel_under(r, root) != ""}


def _mirror(records_dir: str, folder: str, v: bool) -> None:
    """Copy the folder of a download to the shared stores, if they lack it.

    Add-only, as for the folder of a run: a folder that a store has is never
    written into. Under another name first, then renamed. A copy that fails
    warns and stops nothing.
    """
    sector = os.path.basename(os.path.dirname(os.path.dirname(folder)))
    for store in _records_mirrors(records_dir).values():
        dest = f"{store}/{sector}/runs/{os.path.basename(folder)}"
        if os.path.isdir(dest):
            continue
        tmp = f"{os.path.dirname(dest)}/.{os.path.basename(folder)}.copying"
        try:
            shutil.rmtree(tmp, ignore_errors=True)
            shutil.copytree(folder, tmp)
            os.rename(tmp, dest)
        except OSError as exc:
            shutil.rmtree(tmp, ignore_errors=True)
            if os.path.isdir(dest):
                continue
            _warn("DOWNLOAD_RECORD_NOT_COPIED", "dw_download_files",
                  message=f"The record of this download was not copied to {store}: {exc}",
                  why="the folder for records there cannot be written to; the download itself is not affected.",
                  fix=f"copy the folder {folder} there by hand.")
            continue
        _say("dw_download_files", v, "Record copied to ", dest)


def dw_download_files(files: Union[pd.DataFrame, Iterable[Dict[str, str]]], sector: str,
                      vintage: Optional[str] = None, overwrite: Iterable[str] = (),
                      fill_z: Optional[str] = None, verbose: Optional[bool] = None, debug: Optional[bool] = None, *,
                      replace: Any = RENAMED_ARG) -> pd.DataFrame:
    """Download a list of source files, and keep a manifest of the download.

    Calls :func:`dw_download_raw` for each file of a list, such as the files
    of one edition of a source. A file that fails does not stop the others:
    the errors come together at the end.

    When the session sets ``dw_records_dir``, the download leaves
    ``download.json`` in a folder of its own beside the folders of the runs:
    ``<dw_records_dir>/<sector>/runs/<run>/``, where ``<run>`` is the time
    the download began (UTC), the mode and the user. It says who downloaded,
    when, in which mode and from which commit, and has one entry for every
    file of the list, also for one that failed: its ``key``, ``file``,
    ``url``, ``status`` (``new``, ``same``, ``replaced`` or ``failed``),
    ``bytes``, ``sha256``, ``last_modified``, ``same_as_deposit``, ``z``,
    ``z_filled_by``, and the ``error`` of a file that failed. It is written before the errors stop
    the call. A producer's download copies the folder to the shared stores,
    where it is added and never replaced; a reviewer's stays on the
    reviewer's computer. Without ``dw_records_dir`` no manifest is written,
    and the call says so.

    Parameters
    ----------
    files
        One row per file, with the columns ``key`` (a short name, different
        for each file), ``url`` and ``rel_path``, as :func:`dw_download_raw`
        takes them: a data frame, or a list of dictionaries.
    sector
        The sector the files belong to: the manifest goes to its folder of
        the records.
    vintage
        The edition, written to each file's record and to the manifest.
    overwrite
        The ``key`` of each file that may replace a file with a different
        content. None by default; a reviewer session stops.
    verbose, debug
        ``None`` follows the session (:func:`dw_verbosity`).
    fill_z
        Reviewer mode only: whether a file that equals the deposit's and is
        not on Z: is added there, as in :func:`cso_toolkit.dw_save`.
        ``None`` (the default) takes the session's ``dw_fill_z``.
    replace
        Renamed ``overwrite`` in v0.21.0; using it raises an error.

    Returns
    -------
    pandas.DataFrame
        One row per file that was downloaded, as :func:`dw_download_raw`
        returns them, with ``key`` first. ``.attrs["record"]`` is the path
        of the manifest, or ``None`` when none was written.

    Raises
    ------
    ValueError
        A list, sector, vintage or ``overwrite`` that cannot be used.
    PermissionError
        A reviewer session that passes ``overwrite``.
    RuntimeError
        One or more files failed; the message lists each error, and the
        manifest when one was written.

    Examples
    --------
    Two source files, here local ones, stand for the publisher's site:

    >>> import gzip, tempfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_download_files
    >>> site, raw = Path(tempfile.mkdtemp()), tempfile.mkdtemp()
    >>> for name in ("population", "births"):
    ...     with gzip.open(site / f"{name}.csv.gz", "wb") as f:
    ...         _ = f.write(b"area,value\\nBFA,22\\n")
    >>> files = [{"key": "pop", "url": (site / "population.csv.gz").as_uri(),
    ...           "rel_path": "census/2024/population.csv.gz"},
    ...          {"key": "births", "url": (site / "births.csv.gz").as_uri(),
    ...           "rel_path": "census/2024/births.csv.gz"}]
    >>> _state.configure(teamsRawData=raw, teamsRawDataCanonical=raw, dw_url_allowlist=["^file://"])
    >>> r = dw_download_files(files, sector="census", vintage="2024", verbose=False)
    >>> r[["key", "status"]].values.tolist()
    [['pop', 'new'], ['births', 'new']]
    """
    fn = "dw_download_files"
    args_renamed(fn, {"replace": "overwrite"}, {"replace": replace})
    v, d = _state._vd(verbose, debug)
    cols = ["key", "url", "rel_path"]
    if not isinstance(files, pd.DataFrame):
        try:
            files = pd.DataFrame(list(files))
        except (TypeError, ValueError):
            files = pd.DataFrame()
    if not all(c in files.columns for c in cols) or not len(files):
        raise ValueError(_envelope(fn, "`files` must have at least one row and the columns key, url and rel_path.",
                                   "it lists the files to download: a short name, the address and the place of each.",
                                   "pass one row per file, for example read from a CSV file kept with the project's metadata."))
    rows = files[cols].to_dict("records")
    if (any(not _one(x[c]) for x in rows for c in cols)
            or len({x["key"] for x in rows}) < len(rows) or len({x["rel_path"] for x in rows}) < len(rows)):
        raise ValueError(_envelope(fn, "`files` has an empty value, or the same key or rel_path twice.",
                                   "each file is named by its key and saved in a place of its own.",
                                   "give every row a key, an address and a place, each key and place once."))
    if not _one(sector) or sector != _safe_name(sector):
        raise ValueError(_envelope(fn, "`sector` must be one name, of letters, digits, dots, dashes and underscores.",
                                   "the manifest of the download goes to the sector's folder of the records.",
                                   'pass the sector\'s short name, such as sector="census".'))
    if vintage is not None and not _one(vintage):
        raise ValueError(_envelope(fn, "`vintage` must be one string, or None.", "it names the edition in the records.",
                                   'pass the edition, such as vintage="2024", or leave it out.'))
    overwrite = [overwrite] if isinstance(overwrite, str) else list(overwrite)
    not_publisher(fn, "downloads nothing")
    fill_z = _fill_z(fn, fill_z)
    reviewer_no_overwrite(fn, "a downloaded file", overwrite)
    keys = [x["key"] for x in rows]
    unknown = [k for k in overwrite if k not in keys]
    if unknown:
        raise ValueError(_envelope(fn, f"`overwrite` names a file that is not in the list: {', '.join(map(str, unknown))}",
                                   f"it takes the keys of the files that may replace a different file (the keys are: {', '.join(keys)}).",
                                   "name the files by their key."))

    mode = _state._mode(fn) or "local"
    user = _current_user()
    records_dir = _records_dir()
    run_dir = _run_folder(records_dir, sector, mode, user or "unknown") if records_dir else None
    record = f"{run_dir}/download.json" if run_dir else None
    if record is None:
        _say(fn, v, "No manifest of this download is written: the session does not set dw_records_dir.")

    started = _now_iso()

    failed: List[str] = []
    done: List[Dict[str, Any]] = []
    listed: List[Dict[str, Any]] = []
    for x in rows:
        entry: Dict[str, Any] = {"key": x["key"], "file": x["rel_path"].replace("\\", "/"), "url": x["url"]}
        try:
            row = _download(x["url"], x["rel_path"], vintage, x["key"] in overwrite, fill_z, v, d)
        except Exception as exc:  # noqa: BLE001 - one file that fails does not stop the others
            failed.append(f"{x['key']}: {exc}")
            listed.append({**entry, "status": "failed", "error": str(exc)})
            continue
        done.append({"key": x["key"], **row})
        listed.append({**entry, **{k: row[k] for k in _COLUMNS if k != "file"}})
    result = _frame(done, key=True)

    if record is not None:
        try:
            root = _state._get("rootFolder")
            git = _git_info(f"{os.fspath(root)}/.git") if isinstance(root, (str, os.PathLike)) and str(root) else {}
            commit = git.get("commit")
            out = {"format": "dw_download.record/1", "run": os.path.basename(run_dir), "started": started,
                   "finished": _now_iso(), "sector": sector, "vintage": vintage, "mode": mode, "user": user,
                   "branch": git.get("branch"), "commit": commit[:7] if commit else None,
                   "toolkit": dw_toolkit_version(), "files_listed": len(rows), "files_failed": len(failed),
                   "files": listed}
            os.makedirs(run_dir, exist_ok=True)
            with open(record, "w", encoding="utf-8", newline="\n") as f:
                json.dump(out, f, indent=2, ensure_ascii=False)
                f.write("\n")
        except OSError as exc:
            _warn("DOWNLOAD_NO_MANIFEST", fn,
                  message=f"The manifest of this download could not be written: {exc}",
                  why="the records folder cannot be written to; the files themselves are not affected.",
                  fix=f"check the records folder ({run_dir}), then call again.")
            record = None
        else:
            _say(fn, v, "Manifest: ", record)
            if mode == "producer":
                _mirror(records_dir, run_dir, v)
    if failed:
        raise RuntimeError(_envelope(
            fn, "{} of {} files failed:\n  {}{}".format(
                len(failed), len(rows), "\n  ".join(x.replace("\n", "\n    ") for x in failed),
                f"\n  Manifest: {record}" if record else ""),
            "the other files were downloaded; each error above says what stopped its file.",
            "deal with each error, then call again: a file that is already there is kept."))
    result.attrs["record"] = record
    return result


# ---------------------------------------------------------------------------
# dw_unzip
# ---------------------------------------------------------------------------
# The files of a zip, beside it: raw/x/pop.zip gives the folder raw/x/pop. Each
# file has a record that names the zip and its SHA-256, and unzip_manifest.json
# lists them. dw_use() then reads them as any other file. The same in R
# (dw_download.R) and Stata (dw_unzip.ado); parity case unzip.

_UNZIP_LIST = "unzip_manifest.json"
_UNZIP_COLUMNS = ["file", "status", "bytes", "sha256", "same_as_deposit", "path"]


def _unzip_names(names: List[str]) -> Optional[str]:
    """Why the names of files in a zip cannot be used, or ``None``.

    A name with ``..``, a drive or a root would save the file somewhere else,
    and two names that differ only in case are one file on Windows.
    """
    for n in names:
        if re.match(r"^([A-Za-z]:|/|~)", n) or {"..", ".", ""} & set(n.split("/")) or re.search(r'[:*?"<>|]', n):
            return f'the name "{n}" would save it outside the zip\'s folder, or cannot be a file\'s name'
    seen = set()
    for n in names:
        if n.lower() in seen:
            return f'two files have the same name, "{n}"'
        seen.add(n.lower())
    for n in names:
        if (os.path.basename(n).lower() == _UNZIP_LIST or n.lower().endswith(".provenance.json")
                or _KEPT_DIR in n.split("/")):
            return f'the toolkit keeps the name "{n}" for its own files'
    return None


def dw_unzip(path: str, files: Optional[Iterable[str]] = None, overwrite: bool = False,
             verbose: Optional[bool] = None, debug: Optional[bool] = None) -> pd.DataFrame:
    """Extract a zip file of the raw data folder, with a record of each file.

    Saves the files of a zip that a source publishes in a folder beside it,
    with the zip's name: ``census/pop.zip`` gives ``census/pop/``. The zip
    stays as the source sent it. Call it in the step that brings the data in,
    after :func:`dw_download_raw` or for a zip that is in the deposit already,
    and read the files with :func:`dw_use`. A file such as ``.csv.gz`` needs
    none of this: :func:`dw_use` reads it as it is.

    A file that is there with the same content is kept. One with a different
    content stops the call, unless ``overwrite=True``, which only a producer
    may ask for; the file it replaces is kept first, with its record, in the
    folder ``_superseded`` beside it, and the call shows the note
    ``DOWNLOAD_REPLACED``. Nothing is saved before every file has been
    extracted and looked at.

    In a producer session the files go to the deposit, and to the Z: drive
    when it is available. In a reviewer session they go to the reviewer's
    sandbox, and ``same_as_deposit`` says whether the deposit has the same
    files. A publisher's session stops.

    In a project whose ``cso_project.yml`` sets ``places`` (from v0.23.0), a
    producer's zip is read by the rule of :func:`dw_use`, and its files are
    kept in the repository, on Teams and on Z:, or where the folder's home is.

    Each file has a record, ``<file>.provenance.json``, with the fields
    :func:`dw_save` writes. Its ``metadata`` names the zip (``zip``), the
    zip's SHA-256 (``zip_sha256``) and the file's name in it
    (``zip_member``), and has the address and the time of the download
    (``url``, ``fetched_at``) when the zip's own record has them. The folder's
    ``unzip_manifest.json`` lists every file, with its size, its SHA-256 and
    that of the zip it came from.

    When the zip has been replaced since, its SHA-256 is not the manifest's:
    the next call says which files are still of the earlier zip, with the code
    ``UNZIP_FILES_OLD``.

    The zip is a file that was read, so a session with a ``dw_mode`` keeps what
    :func:`dw_use` keeps: a line in the ``reads.yml`` of its folder and in the
    section "Files read" of the report, and a record when the zip has none. A
    file of that zip then gets no line of its own. ``dw_record_reads`` set to
    ``False`` turns this off, and ``dw_fill_z`` says what a reviewer's call
    does with a zip that Z: lacks.

    Parameters
    ----------
    path
        The zip: a path from ``teamsRawData``, or a full path inside the raw
        data folder or the deposit's.
    files
        The files to extract, by their names in the zip, folders included.
        ``None`` (the default) extracts all of them.
    overwrite
        Replace files whose content is different, and keep the ones it
        replaces. A reviewer session stops.
    verbose, debug
        ``None`` follows the session (:func:`dw_verbosity`).

    Returns
    -------
    pandas.DataFrame
        One row for each file, in the order of their names: ``file`` (its path
        from ``teamsRawData``), ``status`` (``"new"``, ``"same"`` or
        ``"replaced"``), ``bytes``, ``sha256``, ``same_as_deposit`` (``None``
        when the deposit does not have it) and ``path``, the full path to give
        to :func:`dw_use`.

    Raises
    ------
    ValueError
        An argument that cannot be used, a file that is not a ``.zip``, a zip
        outside the raw data folder, or a name in it that cannot be used.
    PermissionError
        A publisher's session, or a reviewer session that passes
        ``overwrite=True`` or whose raw data folder is the deposit.
    FileNotFoundError
        The zip is not there, or has no file with a name in ``files``.
    FileExistsError
        A file is different from the one already there, without
        ``overwrite=True``.
    OSError
        The zip is damaged, or a file could not be written.

    Examples
    --------
    >>> import tempfile, zipfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_unzip, dw_use
    >>> raw = tempfile.mkdtemp()
    >>> with zipfile.ZipFile(Path(raw) / "census.zip", "w") as z:
    ...     z.writestr("population.csv", "area,value\\nBFA,22\\n")
    >>> _state.configure(teamsRawData=raw, teamsRawDataCanonical=raw)
    >>> got = dw_unzip("census.zip", verbose=False)
    >>> got["file"].tolist()
    ['census/population.csv']
    >>> int(dw_use(got["path"][0])["value"][0])
    22
    """
    fn = "dw_unzip"
    v, d = _state._vd(verbose, debug)
    if isinstance(path, os.PathLike):
        path = os.fspath(path)
    if not _one(path):
        raise ValueError(_envelope(fn, "`path` must be one path.", "it says which zip file to extract.",
                                   'pass a path from the raw data folder, such as "source/2024/file.zip".'))
    if files is not None:
        files = [files] if isinstance(files, str) else list(files)
        if not files or not all(_one(f) for f in files):
            raise ValueError(_envelope(fn, "`files` must be names of files in the zip, or None.", "None extracts all of them.",
                                       "pass the names as the zip has them, folders included, or leave it out."))
    if not isinstance(overwrite, bool):
        raise ValueError(_envelope(fn, "`overwrite` must be True or False.",
                                   "it says whether a file with a different content may be replaced.",
                                   "pass overwrite=True only after finding out what changed."))
    not_publisher(fn, "extracts nothing")
    reviewer_no_overwrite(fn, "an extracted file", overwrite)
    record, fill_z = _record_reads(fn=fn), _fill_z(fn)

    def root(name: str) -> Optional[str]:
        x = _state._get(name)
        return os.fspath(x).rstrip("/") if isinstance(x, (str, os.PathLike)) and str(x) else None

    raw_root, canonical = root("teamsRawData"), root("teamsRawDataCanonical")
    if raw_root is None:
        raise ValueError(_envelope(fn, "The session is not configured: `teamsRawData` is not set, so nothing was extracted.",
                                   "the files are saved under the raw data folder that the session sets.",
                                   "set it with _state.configure(teamsRawData=...), then call again."))

    # The zip's path from the raw data folder, whichever of its places was given.
    rel: Optional[str] = path.replace("\\", "/")
    if re.match(r"^([A-Za-z]:|/|~)", str(rel)):
        teams_root, z_root = root("teamsFolderCanonical"), root("dwZDrive")
        on_z = _swap_root(canonical, teams_root, z_root) if canonical and teams_root and z_root else None
        rel = next((r for r in (_rel_under(str(rel), x) for x in (raw_root, canonical, on_z) if x) if r), None)
        if rel is None and _state._mode(fn) == "producer":      # its place in the repository, with `places`
            named = (_where(path, fn=fn) or {}).get("name", "")
            rel = named[4:] if named.startswith("raw/") else None
    if rel is None or ".." in rel.split("/"):
        raise ValueError(_envelope(fn, f"The zip must be inside the raw data folder: {path}",
                                   "its files are saved beside it, in the raw data folder.",
                                   'give a path from the raw data folder, without "..".'))
    name = rel.rsplit("/", 1)[-1]
    if not name.lower().endswith(".zip"):
        raise _stop("FORMAT_NOT_SUPPORTED", ValueError, _envelope(fn, f"{name} is not a zip file.", "only .zip files are extracted.",
                    "read a .csv.gz or an Excel file with dw_use(), as it is."))
    mode = _state._mode(fn)
    reviewer = mode == "reviewer"
    folder = f"{raw_root}/{rel[:-4]}"
    if reviewer and (dw_is_canonical(folder) or _dw_path_is_under_z(folder)):
        raise _stop("WRITE_NOT_ALLOWED", PermissionError, _envelope(fn, f"A reviewer session does not extract into the deposit: {folder}",
                    "only a producer session writes to the deposit and to Z:.",
                    "use the session's reviewer mode, where teamsRawData is your sandbox."), path=folder)
    here = _use_at(f"{raw_root}/{rel}")
    zip_ = _resolve_for_read(f"{raw_root}/{rel}", fallback_canonical=True) if here is None else here["path"]
    if d:
        _say(fn, True, "zip=", zip_, " folder=", folder)
    _run_input(zip_, fn)
    zip_sha = _sha_once(zip_)
    # What is known of the zip. A record of another content says nothing of this one.
    rec = _record_of(zip_)
    changed = bool(_text(rec.get("sha256"))) and str(rec["sha256"]).lower() != zip_sha
    if changed:
        _warn("USE_FILE_CHANGED", fn, path=zip_,
              message=f"{name} is not the file its record describes: the SHA-256 differs. Its files were extracted.",
              why="the zip was changed after its record was written.",
              fix="find out who changed it; the producer can download it again.")
        rec = {}
    meta = rec["metadata"] if isinstance(rec.get("metadata"), dict) else {}

    def damaged(what: str) -> Exception:
        return _stop("COPY_DAMAGED", OSError, _envelope(fn, f"{name}: {what}. Nothing was saved.",
                     "a zip that is damaged, or protected with a password, does not give the files the source sent.",
                     "download it again, or extract it by hand to see what is wrong."), path=zip_)

    work = tempfile.mkdtemp(prefix="dw_unzip_")
    try:
        try:
            inside = zipfile.ZipFile(zip_)
        except (OSError, ValueError, zipfile.BadZipFile) as exc:
            raise damaged("the zip file cannot be opened") from exc
        with inside:
            members = [(i.filename.replace("\\", "/"), i) for i in inside.infolist()]
            members = [(n, i) for n, i in members if not n.endswith("/")]
            if not members:
                raise damaged("the zip file has no files")

            def order(xs: Iterable[str]) -> List[str]:
                return sorted(set(xs), key=lambda x: x.encode("utf-8", "surrogateescape"))

            has = order(n for n, _ in members)
            want = has if files is None else order(f.replace("\\", "/") for f in files)
            absent = [f for f in (files or []) if f.replace("\\", "/") not in has]
            if absent:
                raise _stop("FILE_NOT_FOUND", FileNotFoundError, _envelope(
                    fn, f'{name} has no file "{absent[0]}". Nothing was saved.',
                    f"it has: {', '.join(has[:10] + (['...'] if len(members) > 10 else []))}.",
                    "give the name as the zip has it, folders included."), path=zip_)
            problem = _unzip_names([n for n, _ in members if n in set(want)])
            if problem is not None:
                raise ValueError(_envelope(fn, f"{name}: {problem}. Nothing was saved.",
                                           "each file is saved under the name it has in the zip.",
                                           "name in `files` only the files you need, or extract the zip by hand."))
            _say(fn, v, f"Extracting {len(want)} of {len(members)} file(s) of {name}")
            info = dict(members)
            got = {f: os.path.join(work, "files", *f.split("/")) for f in want}
            for f in want:
                try:
                    os.makedirs(os.path.dirname(got[f]), exist_ok=True)
                    with inside.open(info[f]) as src, open(got[f], "wb") as out:     # reads to the end, so its CRC is checked
                        shutil.copyfileobj(src, out)
                except (OSError, ValueError, RuntimeError, EOFError, zlib.error, zipfile.BadZipFile) as exc:
                    raise damaged(f'the file "{f}" cannot be extracted') from exc
        sha = {f: _sha256_file(got[f]).lower() for f in want}
        size = {f: os.path.getsize(got[f]) for f in want}

        # The places of the folder: the raw data folder and, for a producer
        # only, the copies that dw_save() also makes. All are looked at before
        # any is written to.
        # In a project that sets `places`, the original's place first: the
        # folder's, for all of its files.
        of = _where(f"{folder}/{_UNZIP_LIST}", fn=fn) if mode == "producer" else None
        at = None if of is None else _save_at(f"{folder}/{want[0]}", of["home"], compare=False)
        if at is not None and at["home"] == "repo":
            _save_not_in_git(at["repo"], [f"{at['repo'][:-len(want[0]) - 1]}/{f}" for f in want[1:]])

        def above(p: Optional[str]) -> Optional[str]:
            return None if p is None else str(p)[:-len(want[0]) - 1]

        first = "the raw data folder"
        if at is not None:
            folder, first = str(above(at["path"])), _HOME_LABEL[at["home"]]
        places: Dict[str, str] = {first: folder}
        if mode == "producer":
            mirrors = _dw_remote_mirrors(folder) if at is None else {k: above(at[f"{k}_copy"]) for k in ("teams", "z")}
            for label, key in (("the deposit", "teams"), ("Z:", "z")):
                m = mirrors.get(key)
                if m and _normalize(m) != _normalize(folder):
                    places[label] = str(m)
        content = {f: _content_sha256(got[f]) if _is_workbook(got[f]) else None for f in want}
        was = {k: {f: _sha_there(f"{p}/{f}", sha[f], content[f]) for f in want} for k, p in places.items()}
        different = {k: [f for f in want if w[f] is not None and w[f] != sha[f]] for k, w in was.items()}
        odd = [f for f in want if any(f in x for x in different.values())]
        lists = [f"{p}/{_UNZIP_LIST}" for p in places.values()]
        try:
            with open(next((x for x in lists if at is not None and os.path.exists(x)), lists[0]), encoding="utf-8") as fh:
                manifest = json.load(fh)
        except (OSError, ValueError):
            manifest = None
        if not isinstance(manifest, dict):
            manifest = None
        listed_files = (manifest or {}).get("files")
        old = {e["file"]: e for e in (listed_files if isinstance(listed_files, list) else [])
               if isinstance(e, dict) and _one(e.get("file"))}
        if odd and not overwrite:
            where = [k for k, x in different.items() if x]
            raise _stop("FILE_DIFFERS", FileExistsError, _envelope(
                fn, f"{len(odd)} of the {len(want)} files are different from those already in {' and '.join(where)}. "
                    "Nothing was saved.\n  " + "\n  ".join(odd[:10]),
                "the zip was replaced since they were extracted." if manifest is not None and manifest.get("zip_sha256") != zip_sha
                else "a file that is there is never replaced unless asked: it may have been changed by hand.",
                "find out what changed. A reviewer session does not replace the files: delete the sandbox copies, then call again."
                if reviewer else "find out what changed; then call again with overwrite=True."),
                path=f"{places[where[0]]}/{different[where[0]][0]}")
        # With `places`, a file that a colleague already saved is not new.
        status = {f: "replaced" if f in odd else "new" if all(w[f] is None for k, w in was.items() if at is not None or k == first)
                  else "same" for f in want}

        now, user = _now_iso(), _current_user()
        zip_name = _place_name(f"{raw_root}/{rel}")
        url, fetched_at = _text(meta.get("url")), _text(meta.get("fetched_at"))

        def text(x: Any) -> bytes:
            return (json.dumps(x, indent=2, ensure_ascii=False) + "\n").encode("utf-8")

        records: Dict[str, bytes] = {}
        source: Dict[str, str] = {}
        sha_rec, size_rec = dict(sha), dict(size)
        had: Dict[str, Any] = {}
        for f in want:
            has_it = [f"{p}/{f}" for p in places.values()]
            source[f] = got[f]
            has_rec, there, known = has_it[0], {}, False
            if status[f] == "same":
                # The file that stays is described as it is, by the first
                # record that is its own, as in dw_download_raw().
                stays = next(f"{p}/{f}" for k, p in places.items() if was[k][f] is not None)
                its_sha = _sha256_file(stays).lower()
                for x in has_it if at is not None else has_it[:1]:
                    there = _record_of(x)
                    if _rec_is_of(there, (sha[f], its_sha), content[f]):
                        has_rec, known = x, True
                        break
                own_sha = str(there["sha256"]).lower() if known else its_sha
                if own_sha != sha[f]:
                    was_size = (there.get("metadata") or {}).get("bytes") if known and own_sha != its_sha else None
                    sha_rec[f], source[f] = own_sha, stays
                    size_rec[f] = int(was_size) if isinstance(was_size, (int, float)) else os.path.getsize(stays)
            if known and isinstance(there.get("places"), dict):
                had[f] = there["places"]
            was_meta = there.get("metadata")
            if known and isinstance(was_meta, dict) and was_meta.get("zip_sha256") == zip_sha \
                    and (at is None) == ("places" not in there):
                # The same file of the same zip: its record stays as it was.
                with open(f"{has_rec}.provenance.json", "rb") as fh:
                    records[f] = fh.read()
                continue
            # Who saved these bytes. Not known for a file that was placed by hand.
            saved: Dict[str, Any] = {k: there.get(k) if known else None for k in ("written_at", "user", "dw_mode", "written_with")}
            if status[f] != "same":
                saved = {"written_at": now, "user": user, "dw_mode": mode or "unknown", "written_with": _written_with()}
            records[f] = text({
                "path": _place_name(f"{folder}/{f}"),
                "format": os.path.splitext(re.sub(r"\.gz$", "", f, flags=re.I))[1].lower().lstrip("."),
                **saved, "vintage": _text(rec.get("vintage")), "sha256": sha_rec[f],
                **({} if content[f] is None else {"content_sha256": content[f]}),
                **({} if at is None else {"places": dict(at["pending"])}),
                "metadata": {"zip": zip_name, "zip_sha256": zip_sha, "zip_member": f, "bytes": size_rec[f], "url": url,
                             "fetched_at": fetched_at}})
        # Files of earlier calls stay in the list, each with the zip it came from.
        entries = {**old, **{f: {"file": f, "bytes": size_rec[f], "sha256": sha_rec[f], "zip_sha256": zip_sha} for f in want}}
        listed: Dict[str, Any] = {
            "format": "dw_unzip.manifest/1", "zip": zip_name, "zip_sha256": zip_sha, "zip_bytes": os.path.getsize(zip_),
            "url": url, "fetched_at": fetched_at, "unzipped_at": now, "unzipped_by": user, "written_with": _written_with(),
            "files": [entries[f] for f in order(entries)]}
        if manifest is not None and all(k in manifest and manifest[k] == listed[k] for k in ("zip_sha256", "url", "fetched_at", "files")):
            listed = manifest

        def put(to: str, data: bytes) -> None:
            tmp = os.path.join(work, "record")
            with open(tmp, "wb") as fh:
                fh.write(data)
            _put(tmp, to)

        def save_in(place: str) -> None:
            to, swap = places[place], different[place]
            # Every file that is about to be replaced is kept first (#601).
            for f in swap:
                _keep_folder(f"{to}/{f}", fail=lambda _, exc: exc)
                _keep_copy(f"{to}/{f}", ext=_ext(os.path.basename(f)), fail=lambda _, exc: exc)
            for f in want:
                if was[place][f] is None or f in swap:
                    _put(source[f], f"{to}/{f}")
                put(f"{to}/{f}.provenance.json", records[f])
            put(f"{to}/{_UNZIP_LIST}", text(listed))
            if swap:
                _warn("DOWNLOAD_REPLACED", fn, path=f"{to}/{swap[0]}",
                      message=f"{len(swap)} of the files of {name} were replaced in {place} by files that are different.",
                      why="overwrite was given, and what the zip has now is not what was there.",
                      fix="nothing, if you meant to bring the new files. The earlier ones are kept beside them, "
                          f"in {_KEPT_DIR}.")

        try:
            save_in(first)
        except OSError as exc:
            raise OSError(_envelope(fn, f"{name}: {exc}",
                                    "a file, its record or the copy of the file it replaces could not be written in the raw data folder.",
                                    "close the file if it is open, check the folder, then call again.")) from exc
        written = [first]
        for place in list(places)[1:]:
            try:
                save_in(place)
                written.append(place)
            except OSError as exc:
                _warn("DOWNLOAD_COPY_FAILED", fn, path=folder,
                      message=f"The files of {name} are saved in the raw data folder, but the copy to {place} failed: {exc}",
                      why=f"{place} has earlier versions of the files, or not all of them.",
                      fix=f"when {place} can be reached, call again; the call completes the copy.")
        if at is not None:
            copied = [_COPIES[k] for k in written if k in _COPIES]
            each = {f: _places_made(at, copied, had.get(f)) for f in want}
            # What is said is true of every file: "copy" only when all have one.
            made = next((x for x in each.values() if x["z"] == "not connected"), each[want[0]])
            for f in want:
                records[f] = _text_places(records[f], each[f])
                for p in [places[k] for k in written] + ([str(above(at["repo"]))] if at["home"] != "repo" else []):
                    put(f"{p}/{f}.provenance.json", records[f])
            _places_say(at, made, fn, f"the content of {name}")
            for f in want:
                _base_set(at["root"], f"{above(at['name'])}/{f}", _base_key(f"{folder}/{f}"))
    finally:
        shutil.rmtree(work, ignore_errors=True)

    left = [f for f in order(entries) if entries[f].get("zip_sha256") != zip_sha]
    if left:
        _warn("UNZIP_FILES_OLD", fn, path=folder,
              message=f"{len(left)} file(s) in the folder of {name} are of an earlier zip: "
                      f"{', '.join(left[:10] + (['...'] if len(left) > 10 else []))}.",
              why="the zip was replaced since they were extracted, and this call did not extract them again.",
              fix="call again with these files, or with none named, and overwrite=True; or stop reading them if the zip "
                  "no longer has them.")
    # The zip is a file that was read, as one that dw_use() reads.
    _read_keep(zip_, None, None, False, fill_z, record, warned=changed, fn=fn)
    counts = [(s, sum(x == s for x in status.values())) for s in ("new", "same", "replaced")]
    _say(fn, v, name, ": ", ", ".join(f"{n} {s}" for s, n in counts if n), ", in ", folder)

    rows = []
    for f in want:
        dep = f"{canonical}/{rel[:-4]}/{f}" if canonical else None
        rows.append({"file": f"{rel[:-4]}/{f}", "status": status[f], "bytes": size[f], "sha256": sha[f],
                     "same_as_deposit": (_sha_there(dep, sha[f], content[f]) == sha[f]) if dep and os.path.exists(dep) else None,
                     "path": f"{folder}/{f}"})
    result = pd.DataFrame({c: pd.Series([r[c] for r in rows], dtype=object) for c in _UNZIP_COLUMNS}, columns=_UNZIP_COLUMNS)
    return result.astype({"bytes": "int64"})
