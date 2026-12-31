"""dw_sync_places and dw_commit_manifests -- the places of a file, and its record in Git.

For a project whose ``cso_project.yml`` sets ``places`` (from v0.23.0): the
original of each data file is in the repository, on Teams or on Z:, with
copies in the others, and the record (``<file>.provenance.json``) is in all
three.  :func:`dw_save` keeps them together one file at a time.
:func:`dw_sync_places` does it for a folder: files saved while Z: was not
connected, files that were in the deposit before the project set ``places``,
and files somebody placed by hand (issue 680).  :func:`dw_commit_manifests`
commits the records.

The same in R (dw_places.R) and Stata (dw_sync_places.ado,
dw_commit_manifests.ado); parity cases places_sync, places_commit and
places_publish.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Mapping, Optional, Sequence, Tuple, Union

import pandas as pd

from . import _state
from .dw_api import _keep_copy, _keep_folder
from .dw_download import _ext
from .dw_io import (_content_sha256, _fits_record, _git_ignored, _is_workbook, _json_add, _normalize, _put_copy,
                    _save_not_in_git, _text_places, _written_with)
from .dw_project import (_base_get, _base_key, _base_set, _current_user, _find_project_file, _git_info, _git_settled,
                         _git_timeout, _iso, _now_iso, _read_project, _sha256_file, _str1, _where)
from .dw_warnings import _made_by_read, _record_of, _stop, _warn

__all__ = ["dw_sync_places", "dw_commit_manifests"]

_EXT = ".provenance.json"
_STATUS = ("same", "copied", "replaced", "differs", "deleted", "changed", "only here", "failed")
#: Files that are nobody's data: records, kept copies, hidden and unfinished files.
_NOT_DATA = re.compile(r"(^|/)([.]|~[$])|(^|/)_superseded/|[.]provenance[.]json$|[.](tmp|part)$|(^|/)(Thumbs[.]db|desktop[.]ini)$",
                       re.IGNORECASE)
_OFFICE = re.compile(r"[.](xls[xmb]?|doc[xm]?|ppt[xm]?)$", re.IGNORECASE)


def dw_sync_places(path: Union[str, "os.PathLike[str]"], *, by_hand: Optional[str] = None, takeover: bool = False,
                   dry_run: bool = False, verbose: Optional[bool] = None, debug: Optional[bool] = None) -> pd.DataFrame:
    """Bring the places of a file or a folder in step.

    In a project that sets ``places`` in ``cso_project.yml``, looks at each
    file of a folder in the repository, on Teams and on Z:, makes the copies
    that are missing, checks each by its SHA-256, and brings the record of
    the file (``.provenance.json``) into every place, the repository
    included.  The record then says where the original and the copies are.

    Nothing that differs is replaced: such a file is listed, with the warning
    ``PLACES_DIFFER``.  Two workbooks with the same content count as the same
    file.  A second call changes nothing.

    A file that somebody deleted from the deposit since this copy of the
    repository last read or saved it is not put back when ``path`` is a
    folder.  Name the file itself to put it back.

    A file that no function of the toolkit wrote has no record.  It is copied
    to the places that lack it, and the note ``PLACES_NO_RECORD`` says so.
    ``by_hand`` says where the producer placed it, and writes the record:
    who, when, the SHA-256, and ``record_origin: "by hand"``.  When ``path``
    is one file, ``by_hand`` also settles a difference: the file of that
    place replaces the others, which are kept in ``_superseded``.  It stops
    when that would replace a file of the deposit that was never read here,
    unless ``takeover=True``, which the record keeps.

    Parameters
    ----------
    path : str or os.PathLike
        A folder or a file of the raw or the working data, by its path in the
        repository, on Teams or on Z:.
    by_hand : {"repo", "teams", "z"}, optional
        Where the producer placed the file.
    takeover : bool, default False
        With ``by_hand`` and one file: replace a file of the deposit that was
        never read here.
    dry_run : bool, default False
        ``True`` only says what would be done.
    verbose : bool, optional
        Print what is done; ``None`` follows ``dw_verbosity()``.
    debug : bool, optional
        Print internal detail as well; ``None`` follows ``dw_verbosity()``.

    Returns
    -------
    pandas.DataFrame
        One row per file: ``file`` (its name in the project, such as
        ``raw/ed/a.csv``), ``status``, ``record``, ``made`` (the places that
        got the file) and ``bytes``.  ``status`` is ``same``, ``copied``,
        ``replaced``, ``differs``, ``deleted`` (from the deposit),
        ``changed`` (the file is not the one its record describes),
        ``only here`` (in the repository, although its folder keeps its files
        on Teams or Z:) or ``failed``.  ``record`` is ``same``, ``updated``, ``by hand``,
        ``none`` or ``not checked`` (of a file that was left alone).

    Raises
    ------
    PermissionError
        In a session that is not a producer's (``WRITE_NOT_ALLOWED``), when
        Git would track the data (``SAVE_FILE_IN_GIT``), or when the file of
        ``by_hand`` would replace one that was never read here
        (``FILE_DIFFERS``).
    FileNotFoundError
        When the folder or the file is in none of the places.
    OSError
        When Teams cannot be reached, or a copy could not be made.
    ValueError
        When the project does not set ``places``, or ``path`` is not of its
        data.

    Examples
    --------
    >>> import tempfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_sync_places
    >>> root = Path(tempfile.mkdtemp())
    >>> (root / "repo").mkdir()
    >>> _ = (root / "repo/cso_project.yml").write_text(
    ...     "schema: cso_project/1\\nplaces:\\n  default: repo\\n  repo_raw: raw\\n  repo_wrk: wrk\\n")
    >>> _state.configure(dw_mode="producer", rootFolder=str(root / "repo"), teamsFolderCanonical=str(root / "teams"),
    ...                  teamsRawDataCanonical=str(root / "teams/raw"), teamsWrkDataCanonical=str(root / "teams/wrk"))
    >>> (root / "teams/raw/ed").mkdir(parents=True)
    >>> _ = (root / "teams/raw/ed/targets.csv").write_text("id,v\\n1,2\\n")   # somebody placed it by hand
    >>> x = dw_sync_places(root / "teams/raw/ed", by_hand="teams", verbose=False)
    >>> x[["file", "status", "record", "made"]].values.tolist()
    [['raw/ed/targets.csv', 'copied', 'by hand', 'repo']]

    See Also
    --------
    dw_commit_manifests : Commit the records.
    dw_save : Save one file in its places.
    """
    fn = "dw_sync_places"
    if not isinstance(path, (str, os.PathLike)) or not str(path):
        raise ValueError(f"[cso_toolkit.{fn}] `path` must be one folder or one file.\n Fix: pass one path, such as teamsWrkData + \"/ed\".")
    if by_hand not in (None, "repo", "teams", "z"):
        raise ValueError(f'[cso_toolkit.{fn}] `by_hand` must be "repo", "teams" or "z".\n'
                         " Why: it says where the file was placed, and that file is the one that counts.\n"
                         " Fix: name the place, or leave it out.")
    _producer(fn)
    found = _files(fn, os.fspath(path))
    if found["z_root"] and not found["z_here"]:
        _warn("SAVE_NO_Z_COPY", fn, path=str(path), message="Z: is not connected, so nothing was compared with it or copied to it.",
              why="Z: may have an earlier version of a file, or none, and dw_publish() does not accept a file that Z: lacks.",
              fix="connect Z:, load the profile again, and call again.")
    rows = [_one(fn, name, found, by_hand, bool(takeover), bool(dry_run)) for name in found["files"]]
    out = pd.DataFrame({k: [r[k] for r in rows] for k in ("file", "status", "record", "made", "bytes")})
    _say(fn, out, str(path), [w for r in rows for w in r["why"]], bool(dry_run), _state._vd(verbose, debug)[0])
    return out


def _producer(fn: str) -> None:
    """Only a producer synchronises and commits."""
    mode = _state._mode(fn)
    if mode == "producer":
        return
    raise _stop("WRITE_NOT_ALLOWED", PermissionError,
                f"[cso_toolkit.{fn}] Only a producer's session does this"
                + (", and this session has no dw_mode" if mode is None else f", and this one is a {mode}'s")
                + ".\n Why: it writes in the places that keep a project's data, or commits their records.\n"
                  " Fix: ask the producer, or run it in a producer session.")


def _none(fn: str, what: str) -> ValueError:
    return ValueError(
        f"[cso_toolkit.{fn}] {what}\n"
        " Why: the block `places` in cso_project.yml says where the original of each data file is kept, and this is for those files.\n"
        " Fix: give a folder or a file of the raw or the working data; templates/cso_project.yml has an example of the block.")


def _canon(name: str) -> str:
    return str(_state._get("teamsRawDataCanonical" if name.startswith("raw/") else "teamsWrkDataCanonical") or "")


def _files(fn: str, path: str) -> Dict[str, Any]:
    """The files of a folder in the three places, by their project names.

    ``files``, ``one`` (whether ``path`` is one file), ``z_here`` and
    ``z_root``.  Left out: records, kept copies (``_superseded``), files whose
    name starts with a dot or ``~$``, and unfinished ones.
    """
    path = _normalize(path).rstrip("/")
    probe = _where(f"{path}/x", fn=fn)
    if probe is None:
        raise _none(fn, f"{path} is not in the raw or the working data of a project that sets `places`.")
    at = {k: os.path.dirname(probe[k]) if probe[k] else None for k in ("repo", "teams", "z")}
    name = os.path.dirname(probe["name"])
    canon = _canon(probe["name"])
    if not canon or not os.path.isdir(canon):
        raise _stop("SAVE_PLACE_NOT_REACHED", OSError,
                    f"[cso_toolkit.{fn}] The Teams folder cannot be reached, so nothing was synchronised.\n"
                    " Why: without it nobody can tell which files are missing or different.\n"
                    " Fix: check that the Teams folder is synchronised on this computer and that the profile points to it, "
                    "and load the profile again.", path=path)
    z_root = str(_state._get("dwZDrive") or "")
    z_here = at["z"] is not None and bool(z_root) and os.path.isdir(z_root)
    places = [p for k, p in at.items() if p and (k != "z" or z_here)]
    out: Dict[str, Any] = {"files": [name], "one": True, "z_here": z_here, "z_root": z_root}
    if any(os.path.isfile(p) for p in places):
        return out
    if not any(os.path.isdir(p) for p in places):
        looked = "\n ".join(places)
        raise _stop("FILE_NOT_FOUND", FileNotFoundError,
                    f"[cso_toolkit.{fn}] {name} was not found.\n Looked in:\n {looked}\n"
                    " Fix: check the name, and that the Teams folder is synchronised on this computer.", path=path)
    names = {f.relative_to(p).as_posix() for p in places for f in Path(p).rglob("*") if f.is_file()}
    out.update(files=[f"{name}/{f}" for f in sorted((f for f in names if not _NOT_DATA.search(f)), key=lambda f: f.encode("utf-8"))], one=False)
    return out


def _one(fn: str, name: str, found: Mapping[str, Any], by_hand: Optional[str], takeover: bool, dry: bool) -> Dict[str, Any]:
    """Synchronise one file: the row of the answer."""
    at = _where(f"{_canon(name)}/{name[4:]}", fn=fn)
    assert at is not None
    if not found["z_here"]:
        at["z"] = None
    # The record says where the original is; else the file's folder does.
    for p in (at["repo"], at["teams"], at["z"]):
        said = _record_of(p).get("places") if p else None
        own = [k for k in ("repo", "teams", "z") if isinstance(said, dict) and said.get(k) == "original"]
        if len(own) == 1:
            at["home"] = own[0]
            break
    home = at["home"]
    every: Dict[str, str] = {k: at[k] for k in ("repo", "teams", "z") if at[k]}
    try:
        key = {k: _base_key(p) for k, p in every.items()}
    except Exception as exc:  # noqa: BLE001 - a file that cannot be read is one failed file, not the end of the folder
        said_why = re.sub(r"^\[cso_toolkit[^]]*\] ", "", str(exc).split("\n")[0])
        return {"file": name, "status": "failed", "record": "not checked", "made": "", "bytes": 0, "why": [said_why]}
    # The data of a file kept on Teams or Z: are not in the repository.
    if home != "repo" and by_hand != "repo":
        key["repo"] = ""
    has = [k for k in every if key[k]]
    base = _base_get(at["root"], name)
    deposit = "z" if home == "z" and at["z"] else "teams"
    why: List[str] = []

    def row(status: str, record: str = "same", made: Sequence[str] = (), source: Optional[str] = None) -> Dict[str, Any]:
        return {"file": name, "status": status, "record": record, "made": " ".join(made),
                "bytes": os.path.getsize(every[source]) if source else 0, "why": why}

    # Only the repository has it, and its folder keeps its files elsewhere.
    if not has:
        return row("deleted" if base and not found["one"] else "only here", "not checked")
    hand = by_hand in has
    if by_hand is not None and not hand and found["one"]:
        raise _stop("FILE_NOT_FOUND", FileNotFoundError,
                    f"[cso_toolkit.{fn}] {name} is not in the place that `by_hand` names ({by_hand}).\n"
                    f" Fix: name the place where the file is: {', '.join(has)}.", path=name)
    if hand and home == "z" and not at["z"]:
        if found["one"]:
            raise _stop("SAVE_PLACE_NOT_REACHED", OSError,
                        f"[cso_toolkit.{fn}] The original of {name} is on Z:, which is not connected, so nothing was written.\n"
                        " Why: the record would describe a file that Z: does not have.\n"
                        " Fix: connect Z:, load the profile again, and call again.", path=name)
        hand = False
    # Only for one file does by_hand settle anything.
    says = hand and found["one"]
    # The deposit decides, then the repository, then the other shared place.
    source = str(by_hand) if hand else next(k for k in (deposit, "repo", "teams", "z") if k in has)
    odd = [k for k in has if key[k] != key[source]]
    if odd and not says:
        return row("differs", "not checked", source=source)
    if not key[deposit] and base and not found["one"]:
        return row("deleted", "not checked", source=source)
    overrode = None
    if deposit in odd and key[deposit] != base:
        if not takeover:
            raise _stop("FILE_DIFFERS", PermissionError,
                        f"[cso_toolkit.{fn}] {name} was not replaced: {'Z:' if deposit == 'z' else 'the deposit'} has a file that "
                        "this copy of the repository has not read.\n Why: it may be a colleague's newer version.\n"
                        " Fix: compare the two files; if the one placed by hand is right, pass `takeover=True`, which the record keeps.",
                        path=every[deposit])
        overrode = "deposit_changed" if base else "never_read"

    # The record that describes the file, the deposit's first.
    sha = _sha256_file(every[source]).lower()
    txt, other = None, False
    for k in dict.fromkeys((deposit, "repo", *every)):
        rec = _record_of(every[k])
        if not rec:
            continue
        # Without a checksum of the content nobody can tell for an Office file;
        # then the producer who placed the file by hand decides.
        fits = _fits_record(every[source], rec, sha)
        if says and fits == "not known":
            continue
        if fits == "no" and not (not says and _OFFICE.search(name) and not _str1(rec.get("content_sha256"))):
            other = True
            continue
        txt = _text(every[k] + _EXT)
        break
    record = "none" if txt is None else "same"
    if txt is None and not says and other:
        return row("changed", "not checked", source=source)

    want = [k for k in ("repo", "teams", "z") if k in every and (k != "repo" or home == "repo")]
    make = [k for k in want if k != source and (k not in has or k in odd)]
    status = "replaced" if odd else "copied" if make else "same"
    if txt is None and hand:
        record = "by hand"
    if dry:
        return row(status, record, make, source)
    if "repo" in want:
        _save_not_in_git(at["repo"])

    failed: List[str] = []
    for k in make:
        try:
            if k in odd:
                _keep_folder(every[k], fail=lambda _, exc: exc)
                _keep_copy(every[k], ext=_ext(name), fail=lambda _, exc: exc)
            if not _put_copy(every[source], every[k], _sha256_file(every[source]), False):
                raise OSError("the copy could not be made")
        except OSError as exc:
            failed.append(k)
            why.append(f"{every[k]}: {exc}")
    good = [k for k in every if (k in has or k in make) and k not in failed]

    places = {"repo": "original" if home == "repo" else "manifest only", "teams": "copy" if "teams" in good else "failed",
              "z": "not used" if not found["z_root"] else "not connected" if not found["z_here"] else "copy" if "z" in good else "failed"}
    if home != "repo":
        places[home] = "original"
    if places["z"] == "not connected" and txt is not None:
        had = json.loads(txt).get("places")
        if isinstance(had, dict) and had.get("z") in ("copy", "original"):
            places["z"] = had["z"]
    if record == "by hand":
        txt = _by_hand_record(name, every[source], sha, str(by_hand), overrode)
    elif txt is not None and overrode is not None:
        txt = _with_takeover(txt, overrode)
    if txt is not None:
        for k, p in every.items():
            if k not in good and not (k == "repo" and home != "repo"):
                continue
            f = Path(p + _EXT)
            now = f.read_bytes() if f.exists() else None
            mine = _text(str(f)) if now is not None else None
            # The same record keeps its bytes, and on Z: the mark of a reviewer's copy.
            keep = mine is not None and record != "by hand" and _same_text(mine, txt)
            new = _with_places(mine if keep and mine is not None else txt, name, places)
            if new == now:
                continue
            try:
                f.parent.mkdir(parents=True, exist_ok=True)
                f.write_bytes(new)
            except OSError:
                if k not in failed:
                    failed.append(k)
                why.append(f"{f}: the record could not be written")
                continue
            record = "updated" if record == "same" else record
    # What this clone knows now: the file it has, placed or was told of.  A
    # colleague's file that stays on Teams or Z: was not read by this.
    if not failed and (says or record == "by hand" or "repo" in good or deposit in make):
        _base_set(at["root"], name, key[source])
    return row("failed" if failed else status, record, [k for k in make if k not in failed], source)


def _text(f: str) -> Optional[str]:
    """A record's text, with LF, or ``None``."""
    try:
        return Path(f).read_bytes().decode("utf-8").replace("\r\n", "\n")
    except (OSError, UnicodeDecodeError):
        return None


def _same_text(a: Optional[str], b: Optional[str]) -> bool:
    """Whether two records say the same apart from ``places``, ``path`` and ``z_copy``."""
    def read(x: Optional[str]) -> Optional[Dict[str, Any]]:
        try:
            r = json.loads(x or "")
        except ValueError:
            return None
        return {k: v for k, v in r.items() if k not in ("places", "path", "z_copy")} if isinstance(r, dict) else None
    one = read(a)
    return bool(one) and one == read(b)


def _with_takeover(txt: str, overrode: str) -> str:
    """A record's text with the block ``takeover``, instead of an earlier one."""
    def q(x: Any) -> str:
        return json.dumps(x, ensure_ascii=False)
    new = f'"takeover": {{"user": {q(_current_user() or None)}, "at": {q(_now_iso())}, "overrode": [{q(overrode)}]}}'
    out, n = re.subn(r'"takeover"\s*:\s*\{[^}]*\}', lambda _: new, txt, count=1)
    if n:
        return out
    end = txt.rindex("}")
    return f"{txt[:end].rstrip()},\n  {new}\n{txt[end:]}"


def _with_places(txt: str, name: str, places: Mapping[str, str]) -> bytes:
    """A record's text with the file's project name and the block ``places``."""
    said = json.dumps(name, ensure_ascii=False)
    txt = re.sub(r'"path"\s*:\s*"(\\.|[^"\\])*"', lambda _: f'"path": {said}', txt, count=1)
    if re.search(r'"places": \{[^}]*\}', txt):
        return _text_places(txt.encode("utf-8"), places)
    return (_json_add(txt, "places", places) or txt).encode("utf-8")


def _by_hand_record(name: str, file: str, sha: str, place: str, overrode: Optional[str]) -> str:
    """The record of a file placed by hand."""
    def q(x: Any) -> str:
        return json.dumps(x, ensure_ascii=False)
    made, now, who = _written_with(), _now_iso(), _current_user() or None
    content = _content_sha256(file) if _is_workbook(name) else None
    stat = os.stat(file)
    lines = ["{", f'  "path": {q(name)},', f'  "format": {q(Path(re.sub("[.]gz$", "", name, flags=re.I)).suffix.lstrip(".").lower())},',
             '  "record_origin": "by hand",', f'  "written_at": {q(now)},', f'  "user": {q(who)},', '  "dw_mode": "producer",',
             f'  "written_with": {{"language": {q(made["language"])}, "version": {q(made["version"])}, "toolkit": {q(made["toolkit"])}}},',
             '  "vintage": null,', f'  "sha256": {q(sha)},']
    if content is not None:
        lines.append(f'  "content_sha256": {q(content)},')
    lines.append('  "places": {},')
    if overrode is not None:
        lines.append(f'  "takeover": {{"user": {q(who)}, "at": {q(now)}, "overrode": [{q(overrode)}]}},')
    lines += ['  "metadata": {', f'    "placed_in": {q(place)},', f'    "file_time": {q(_mtime(stat.st_mtime))},',
              f'    "bytes": {stat.st_size}', "  }", "}"]
    return "\n".join(lines) + "\n"


def _mtime(t: float) -> str:
    import datetime as dt
    return _iso(dt.datetime.fromtimestamp(int(t), dt.timezone.utc))


def _some(x: Sequence[str]) -> str:
    return ", ".join(x[:5]) + (f" and {len(x) - 5} more" if len(x) > 5 else "")


def _say(fn: str, out: pd.DataFrame, path: str, why: Sequence[str], dry: bool, v: bool) -> None:
    """Say what was done, and stop when a copy could not be made."""
    def of(*status: str) -> List[str]:
        return list(out.loc[out["status"].isin(status), "file"])
    n = {s: len(of(s)) for s in _STATUS}
    size = sum(b * len(m.split()) for b, m in zip(out["bytes"], out["made"]))
    counts = ", ".join(f"{v} {k}" for k, v in n.items() if v)
    if v:
        print(f"[cso_toolkit.{fn}] {len(out)} file(s) in {path}{f': {counts}' if counts else ''}"
              f"{f'; {size / 1e6:.1f} MB of copies' if size else ''}{'. Nothing was written (dry_run).' if dry else '.'}")
    odd = of("differs", "changed")
    if odd:
        _warn("PLACES_DIFFER", fn, path=odd[0],
              message=f"{len(odd)} file(s) are not the same in every place, or are not the ones their records describe, and were left as "
                      f"they are: {_some(odd)}.",
              why="nothing here says which version is right.",
              fix="read the file with dw_use(), which brings the deposit's newer version here; or name the one file and where the right "
                  'version is: dw_sync_places(<file>, by_hand="teams").')
    here = of("only here")
    if here:
        _warn("PLACES_DIFFER", fn, path=here[0],
              message=f"{len(here)} file(s) are only in the repository, although their folder keeps its files on Teams or Z:, and were left "
                      f"there: {_some(here)}.",
              why="a function of the toolkit would have saved them there, so something else wrote them.",
              fix="save them with dw_save(), or name each file and say that the one in the repository is right: "
                  'dw_sync_places(<file>, by_hand="repo").')
    gone = of("deleted")
    if gone:
        _warn("USE_LOCAL_COPY", fn, path=gone[0],
              message=f"{len(gone)} file(s) were deleted from the deposit since they were last read or saved here, and were not put back: "
                      f"{_some(gone)}.",
              why="somebody may have meant to delete them.", fix="to put one back, name the file itself: dw_sync_places(<file>).")
    bare = list(out.loc[(out["record"] == "none") & (out["status"] != "failed"), "file"])
    if bare:
        _warn("PLACES_NO_RECORD", fn, path=bare[0], message=f"{len(bare)} file(s) have no record of who saved them: {_some(bare)}.",
              why="no function of the toolkit wrote them, so nothing says where they come from, and dw_publish() stops on them.",
              fix='if you placed them, say where, and their records are written: by_hand="teams".')
    bad = of("failed")
    if bad:
        raise _stop("SAVE_COPY_FAILED", OSError,
                    f"[cso_toolkit.{fn}] {len(bad)} file(s) could not be copied to every place, or their record could not be written: "
                    f"{_some(bad)}.\n Why: {'; '.join(why[:3])}.\n"
                    " Fix: check that the folder can be written to, that no program has the file open and that the disk has room, "
                    "then call again: what was done stays.", path=bad[0])


def dw_commit_manifests(message: Optional[str] = None, *, dry_run: bool = False, verbose: Optional[bool] = None,
                        debug: Optional[bool] = None) -> Dict[str, Any]:
    """Commit the manifests of the data files, and nothing else.

    In a project that sets ``places``, the repository has the record of each
    data file (``.provenance.json``) and not the data.  This commits the
    records that are new or changed under the raw and the working data, in
    one commit.  Other work is not touched: what was staged stays staged.  It
    never pushes.

    A record that ``.gitignore`` leaves out is not committed.  In a public
    repository the template leaves out the records of the working data until
    publication, because a checksum and a number of rows can confirm a figure
    that is not published yet.

    A record whose copies are not finished, because Teams does not have the
    file, is left out with the warning ``MANIFEST_NOT_FINISHED``.

    Parameters
    ----------
    message : str, optional
        The commit's message.  Left out, it names the number of records and
        their folders.
    dry_run : bool, default False
        ``True`` only lists the records.
    verbose : bool, optional
        Print what is done; ``None`` follows ``dw_verbosity()``.
    debug : bool, optional
        Print internal detail as well; ``None`` follows ``dw_verbosity()``.

    Returns
    -------
    dict
        ``files`` (the records, from the project's folder), ``left_out``,
        ``branch``, and ``commit`` (``None`` when nothing was committed).

    Raises
    ------
    PermissionError
        In a session that is not a producer's (``WRITE_NOT_ALLOWED``).
    RuntimeError
        When git refuses, a merge is not finished, or the repository is not on
        a branch that has a commit (``MANIFEST_NOT_COMMITTED``).
    ValueError
        When the project does not set ``places``.

    Examples
    --------
    >>> import subprocess, tempfile
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_commit_manifests
    >>> root = Path(tempfile.mkdtemp())
    >>> _ = subprocess.run(["git", "init", "-q", str(root)], check=True)
    >>> _ = (root / "cso_project.yml").write_text(
    ...     "schema: cso_project/1\\nplaces:\\n  default: repo\\n  repo_raw: raw\\n  repo_wrk: wrk\\n")
    >>> (root / "wrk").mkdir()
    >>> _ = (root / "wrk/t.csv.provenance.json").write_text('{"user": "ana"}')
    >>> _state.configure(dw_mode="producer", rootFolder=str(root))
    >>> dw_commit_manifests(dry_run=True, verbose=False)["files"]
    ['wrk/t.csv.provenance.json']
    >>> dw_commit_manifests("Manifests of the 2026 round")  # doctest: +SKIP

    See Also
    --------
    dw_sync_places : Bring the places of the files in step.
    """
    fn = "dw_commit_manifests"
    if message is not None and not (isinstance(message, str) and message.strip()):
        raise ValueError(f"[cso_toolkit.{fn}] `message` must be one text.\n Fix: pass one, or leave it out.")
    _producer(fn)
    v = _state._vd(verbose, debug)[0]
    found = _changed(fn)
    left = [f for f, _, ready in found["records"] if not ready]
    files = [f for f, _, ready in found["records"] if ready]
    if left:
        _warn("MANIFEST_NOT_FINISHED", fn, path=left[0], message=f"{len(left)} record(s) were left out: {', '.join(left[:5])}.",
              why="their copies are not finished: Teams does not have the file, so nobody else could find what the record describes.",
              fix="run dw_sync_places() on the folder, then call again.")
    root, branch = found["root"], found["branch"]
    out: Dict[str, Any] = {"files": files, "left_out": left, "branch": branch, "commit": None}
    if not files:
        if v:
            print(f"[cso_toolkit.{fn}] no record is new or changed.")
        return out
    if dry_run:
        if v:
            print(f"[cso_toolkit.{fn}] {len(files)} record(s) would be committed on {branch}: {', '.join(files)}")
        return out

    def fail(what: str, fix: str) -> Exception:
        return _stop("MANIFEST_NOT_COMMITTED", RuntimeError,
                     f"[cso_toolkit.{fn}] Nothing was committed: {what}\n"
                     f" Why: a commit here has the records of the data and nothing else, on a branch that keeps it.\n Fix: {fix}")
    if branch in (None, "HEAD"):
        raise fail("the repository is not on a branch, or has no commit yet.",
                   "switch to the branch of your work, or make the first commit, and call again.")
    if (any(_git(root, "rev-parse", "-q", "--verify", x)[0] for x in ("MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD"))
            or _git(root, "ls-files", "-u")[1]):
        raise fail("a merge is not finished in this repository.", "finish it or abort it, and call again.")
    if message is None:
        at = sorted({"/".join(n.split("/")[:-1][:2]) for _, n, ready in found["records"] if ready}, key=lambda x: x.encode("utf-8"))
        message = f"Provenance manifests: {len(files)} file(s) in {', '.join(at)}"
    tracked = set(_git(root, "-c", "core.quotePath=false", "ls-files")[1])
    new = [f for f in files if f not in tracked]
    with tempfile.TemporaryDirectory(prefix="dw_manifests_") as tmp:
        these, said, added = Path(tmp) / "files", Path(tmp) / "message", Path(tmp) / "new"
        these.write_bytes(("\n".join(files) + "\n").encode("utf-8"))
        said.write_bytes((message + "\n").encode("utf-8"))
        added.write_bytes(("\n".join(new) + "\n").encode("utf-8"))
        # Only what Git does not track goes into the index first: the commit takes
        # the others from the folder, and the index stays as it was if it fails.
        ok, lines = _git(root, "--literal-pathspecs", "add", f"--pathspec-from-file={added}") if new else (True, [])
        if ok:
            ok, lines = _git(root, "--literal-pathspecs", "commit", "--quiet", "--only", f"--pathspec-from-file={these}", "-F", str(said))
        if not ok and new:
            _git(root, "--literal-pathspecs", "reset", "--quiet", f"--pathspec-from-file={added}")
    if not ok:
        raise fail(f"git says: {' '.join(lines[-5:])}", "settle what git says, and call again.")
    out["commit"] = _git_info(Path(root) / "cso_project.yml")["commit"]
    if v:
        print(f"[cso_toolkit.{fn}] committed {len(files)} record(s) on {branch} ({str(out['commit'])[:8]}). Nothing was pushed.")
    return out


def _git(root: str, *args: str) -> Tuple[bool, List[str]]:
    """One git command in a folder: whether it succeeded, and its lines."""
    try:
        r = subprocess.run(["git", "-C", root, *args], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=max(60, _git_timeout()))
    except (OSError, subprocess.SubprocessError) as exc:
        return False, [f"git could not be run: {exc}"]
    return r.returncode == 0, r.stdout.decode("utf-8", "replace").splitlines()


def _changed(fn: str) -> Dict[str, Any]:
    """The records that are new or changed and that Git would take.

    ``root``, ``branch`` and ``records``: for each its path from the root, its
    project name, and whether its copies are finished.
    """
    file = _find_project_file(str(_state._get("rootFolder") or os.getcwd()))
    places = _read_project(file).get("places") if file else None
    if file is None or places is None:
        raise _none(fn, "This project does not set `places`.")
    root = _normalize(os.path.dirname(str(file)))
    dirs = {"raw": places["repo_raw"], "wrk": places["repo_wrk"]}
    here = [d for d in dirs.values() if os.path.isdir(f"{root}/{d}")]
    files: List[str] = []
    if here:
        quiet = ("-c", "core.quotePath=false")
        # Git tells `Data` from `data`, and Windows does not.
        here = [f":(icase){d}" for d in here]
        ok, lines = _git(root, *quiet, "ls-files", "-m", "-o", "--exclude-standard", "--", *here)
        if not ok:
            raise _stop("MANIFEST_NOT_COMMITTED", RuntimeError,
                        f"[cso_toolkit.{fn}] Nothing was committed: git does not answer in {root}: {' '.join(lines[-3:])}\n"
                        " Why: the records are kept in the project's Git repository.\n"
                        " Fix: check that git is installed and that the folder is a repository.")
        staged, more = _git(root, *quiet, "diff", "--cached", "--name-only", "--relative", "--diff-filter=AMR", "--", *here)
        # One that somebody is taking out of Git stays out, and so does a record
        # that a read left: it says nothing of who saved the file.
        read, gone = _git(root, *quiet, "diff", "--cached", "--name-only", "--relative", "--diff-filter=D", "--", *here)
        files = sorted({f for f in lines + (more if staged else []) if f.endswith(_EXT) and not re.search("(^|/)_superseded/", f)
                        and not (read and f in gone) and os.path.isfile(f"{root}/{f}")
                        and not _made_by_read(f"{root}/{f}")}, key=lambda f: f.encode("utf-8"))

    def name(f: str) -> str:
        for k, d in dirs.items():
            if f.lower().startswith(f"{d.lower()}/"):
                return f"{k}/{f[len(d) + 1:]}"
        return f

    def ready(f: str) -> bool:
        try:
            rec = json.loads(Path(root, f).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return False
        if not isinstance(rec, dict) or not rec:
            return False
        said = rec.get("places")
        return not (isinstance(said, dict) and said.get("teams") in ("pending", "failed"))
    return {"root": root, "branch": _git_info(Path(root) / "cso_project.yml")["branch"], "records": [(f, name(f), ready(f)) for f in files]}


def _manifest_state(path: str, git: bool = True) -> Optional[Dict[str, Any]]:
    """What this branch's manifest says of a file of the deposit.

    ``None`` in a project without ``places``, or for a file of none of its
    data folders.  Else ``status`` (``same``, ``differs``, ``missing``, ``not
    committed``, ``kept out of Git`` when ``.gitignore`` leaves it out and the
    repository does not have it, or ``not known`` when git does not answer),
    ``name``, ``branch`` and ``commit``.
    """
    if not _state._get("rootFolder"):
        return None
    at = _where(path, fn="dw_publish")
    if at is None:
        return None
    mine = at["repo"] + _EXT
    info: Dict[str, Any] = _git_info(Path(at["root"]) / "cso_project.yml") if git else {"branch": None, "commit": None}

    def out(status: str) -> Dict[str, Any]:
        return {"status": status, "name": at["name"], **info}
    if git:
        ignored = _git_ignored(mine)
        if ignored is not False:
            return out("kept out of Git" if ignored else "not known")
    if not os.path.exists(mine):
        return out("missing")
    shared = at["teams"] if at["teams"] and os.path.exists(at["teams"]) else at["z"] or at["teams"]
    theirs = _text(shared + _EXT) if shared else None
    if theirs is None or not _same_text(_text(mine), theirs):
        return out("differs")
    if not git:
        return out("same")
    return out("same" if _git_settled(mine, mine) else "not committed")


def _manifest_look(fn: str, path: Optional[str]) -> None:
    """Say when the deposit has another version than this branch's manifest."""
    if path is None or _str1(_state._get("dw_mode")) not in ("reviewer", "publisher"):
        return
    x = _manifest_state(path, git=False)
    if x is None or x["status"] != "differs":
        return
    at = _where(path, fn=fn)
    if at is not None and _git_ignored(at["repo"] + _EXT):  # one that Git does not have cannot be pulled
        return
    _warn("REVIEW_MANIFEST_DIFFERS", fn, path=path,
          message=f"The deposit has another version of {x['name']} than the manifest of this branch describes.",
          why="the branch is older or newer than the deposit, or the producer has not committed the manifest.",
          fix="pull the branch; if it is up to date, ask the producer to run dw_commit_manifests() and push.")
