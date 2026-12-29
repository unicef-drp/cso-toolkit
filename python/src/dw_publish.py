"""dw_publish -- submit an existing artifact to the UNICEF Helix platform (dry run only).

Port of R's ``dw_publish()``. Ships the signature and the dry-run
validation path; a live submission (``dry_run=False``) raises the error
envelope until the Helix endpoint contract is agreed (issue #15).

Scope boundary, as in R: :func:`dw_save` writes to the Teams folder and the
Z: mirror (the filesystem); :func:`dw_publish` submits a file that already
exists to Helix (an API).

By mode (#604): a publisher's session checks that the deposit and Z: hold the
same file and the same record, keeps the record of the publication and may
submit; a producer's session, or one with no mode, gets the same problems as
warnings and may only do the dry run; a reviewer session is refused before
any file is read.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple, Union

from . import _state
from .dw_api import _read_record
from .dw_io import (_TOOLKIT_VERSION, _dw_remote_mirrors, _normalize, _rel_under, _same_record, _swap_root, _written_with,
                    dw_is_canonical)
from .dw_project import _current_user, _iso, _now_iso, _parse_iso, _sha256_file, _str1
from .dw_review import _dir, _read
from .dw_warnings import _quiet, _stop, _warn

__all__ = ["dw_publish"]

_ENDPOINTS = ("helix",)


def dw_publish(path: Optional[Union[str, os.PathLike]] = None,
               indicator: Optional[str] = None,
               vintage: Optional[str] = None,
               sector: Optional[str] = None,
               endpoint: str = "helix",
               dry_run: bool = True,
               verbose: Optional[bool] = None,
               debug: Optional[bool] = None,
               **kwargs: Any) -> Dict[str, Any]:
    """Validate a Helix submission for an existing file; submit nothing yet.

    A file is ready to be published when the deposit and Z: both hold it and
    its record (``<file>.provenance.json``), and the two copies are the same:
    the files byte for byte, the records apart from the mark of a copy that a
    review added to Z: (``z_copy``). The script that made the file is not run
    again, and nothing is copied. The codes are ``PUBLISH_NOT_CHECKED``,
    ``PUBLISH_FILE_MISSING``, ``PUBLISH_RECORD_MISSING`` and
    ``PUBLISH_COPIES_DIFFER``. A session that names no Z: is checked in the
    deposit only, and the report says so.

    In a publisher's session a problem stops. When ``dw_records_dir`` is set,
    each check is kept, also when it stops, in
    ``<dw_records_dir>/<folder>/publish/<file>.json``, and
    ``report_publisher.md`` in the same folder is written from all of them.
    In a producer's session, or one with no mode, the same problems are
    warnings, nothing is written, and only the dry run is allowed.

    Parameters
    ----------
    path
        The file: in the working or raw data folder, in the deposit or on
        Z:, typically the output of :func:`dw_save`. In a publisher's
        session the deposit's copy is the one described.
    indicator, vintage, sector
        Indicator code (``"U5MR"``), vintage tag (``"2025"``) and sector code
        (``"hva"``). All required, each a non-empty string.
    endpoint
        Only ``"helix"`` is recognised.
    dry_run
        ``True`` (default): validate the arguments, build the payload the
        live submission will send, and return it without any network call.
        ``False`` raises the error envelope: live submission is not
        implemented yet (#15).
    verbose, debug
        Progress messages and troubleshooting detail. ``None`` follows the
        session switch set by :func:`dw_verbosity`; debug implies verbose.
    **kwargs
        Reserved for the live submission; unused.

    Returns
    -------
    dict
        ``submission_id`` (``None`` in a dry run), ``status``
        (``"dry_run"``), ``response_body`` (the payload: ``path``,
        ``indicator``, ``vintage``, ``sector``, ``endpoint``, ``sha256``,
        ``bytes``, ``built_at`` in UTC, ``built_by``, ``toolkit``),
        ``idempotent`` (``None`` in a dry run), ``decision`` (``"ready"``, or
        ``"stopped"`` when a publisher's session would stop), ``codes`` (of
        the problems found) and ``report`` (the publisher's report, or
        ``None`` when none was written).

    Raises
    ------
    PermissionError
        Reviewer mode, or ``dry_run=False`` outside publisher mode.
    RuntimeError
        A publisher's session, and the check of the two places found a
        problem.
    ValueError
        A required argument is missing, empty or not a single string, or
        the endpoint is not ``"helix"``.
    FileNotFoundError
        ``path`` does not exist or is a folder.
    NotImplementedError
        ``dry_run=False`` in publisher mode.

    Examples
    --------
    A dry run checks the file and returns the submission it would send:

    >>> import tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import dw_publish
    >>> f = Path(tempfile.mkdtemp()) / "dw_hva_u5mr.csv"
    >>> pd.DataFrame({"REF_AREA": ["AAA"], "OBS_VALUE": [1.0]}).to_csv(f, index=False)
    >>> import warnings
    >>> with warnings.catch_warnings():    # this file has no place in a deposit
    ...     warnings.simplefilter("ignore")
    ...     out = dw_publish(str(f), indicator="U5MR", vintage="2025", sector="hva", verbose=False)
    >>> out["status"]
    'dry_run'
    """
    mode = _state._mode("dw_publish")
    publisher = mode == "publisher"
    if mode == "reviewer":
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_publish] Reviewer mode forbids API submissions to '{endpoint}'.\n"
            "  Why: publishing is a step of its own, after the review: a publisher session checks "
            "what was deposited and submits it.\n"
            "  Fix: run this in a publisher session (set dw_mode to publisher in your user_config.yml).")

    args = {"path": path, "indicator": indicator, "vintage": vintage, "sector": sector}
    missing = [k for k, x in args.items() if x is None]
    if missing:
        raise ValueError(
            f"[cso_toolkit.dw_publish] Missing required argument(s): {', '.join(missing)}\n"
            "  Fix: pass non-empty single-string values for path, indicator, vintage, and sector.")
    if isinstance(path, os.PathLike):
        path = os.fspath(path)
        args["path"] = path
    shape = [k for k, x in args.items() if not isinstance(x, str)]
    if shape:
        raise ValueError(
            f"[cso_toolkit.dw_publish] Argument(s) must be single strings: {', '.join(shape)}\n"
            "  Fix: pass one string for each of path, indicator, vintage, sector -- not a list.")
    empty = [k for k, x in args.items() if x == ""]
    if empty:
        raise ValueError(
            f"[cso_toolkit.dw_publish] Empty required argument(s): {', '.join(empty)}\n"
            "  Fix: pass non-empty single-string values for path, indicator, vintage, and sector.")
    # For a publisher, a file with a place in the deposit is looked for there, by the check.
    at = _places(path)
    if not os.path.isfile(path) and not (publisher and at["teams"] is not None):
        raise _stop("FILE_NOT_FOUND", FileNotFoundError,
            f"[cso_toolkit.dw_publish] Local artifact not found at path: {path}\n"
            "  Why: dw_publish() submits an EXISTING file -- it does not write one. Call "
            "dw_save() first if the artifact has not been deposited yet.\n"
            "  Fix: confirm the path, OR call dw_save(...) first to produce the file.", path=path)
    if endpoint not in _ENDPOINTS:
        raise ValueError(
            f"[cso_toolkit.dw_publish] Unsupported endpoint '{endpoint}'.\n"
            "  Supported: 'helix' (only).\n"
            "  Fix: drop the endpoint argument to take the default, or pass 'helix' explicitly.")
    if not dry_run and not publisher:
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_publish] Only a publisher session submits to '{endpoint}'.\n"
            "  Why: publishing is a step of its own, after the review: it checks the deposit and Z: and "
            "keeps the record of the publication.\n"
            "  Fix: pass dry_run=True (the default) here, or run this in a publisher session (set dw_mode to "
            "publisher in your user_config.yml).")

    # The deposit and Z: hold the same file and the same record
    check = _look(path)
    report = None
    if publisher:
        report = _keep_check(check, {"indicator": indicator, "vintage": vintage, "sector": sector,
                                     "endpoint": endpoint, "dry_run": bool(dry_run)})
    _say_check(check, path, publisher, report)
    source = at["teams"] if publisher else path

    v, d = _state._vd(verbose, debug)
    if v:
        print(f"[cso_toolkit.dw_publish] preparing {endpoint} submission for {indicator} ({vintage})")
    if d:
        print(f"[cso_toolkit.dw_publish:debug] path={path} sector={sector} dry_run={dry_run}")
    user = _current_user()
    payload = {
        "path": path,
        "indicator": indicator,
        "vintage": vintage,
        "sector": sector,
        "endpoint": endpoint,
        "sha256": _sha256_file(source),
        "bytes": os.path.getsize(source),
        "built_at": _now_iso(),
        "built_by": user or None,
        "toolkit": _TOOLKIT_VERSION,
    }
    if dry_run:
        if v:
            print(f"[cso_toolkit.dw_publish] DRY RUN -- payload validated, nothing submitted "
                  f"(sha256 {payload['sha256'][:12]})")
        return {"submission_id": None, "status": "dry_run", "response_body": payload, "idempotent": None,
                "decision": check["decision"], "codes": check["codes"], "report": report}
    raise NotImplementedError(
        f"[cso_toolkit.dw_publish] Live submission not yet implemented (endpoint = '{endpoint}').\n"
        "  Why: the Helix endpoint contract is still being negotiated with sector leads (see "
        "issue #15). dw_publish is a dry-run stub until then, so call sites can be wired today "
        "and the live branch lights up when #15 lands.\n"
        "  Fix: pass dry_run=True (the default) to validate the payload now. Track live-submission "
        "progress at https://github.com/unicef-drp/cso-toolkit/issues/15.")


# ---------------------------------------------------------------------------
# The publisher's check (#604)
# ---------------------------------------------------------------------------
# A file may be published when the deposit and Z: both have it and its record
# (<file>.provenance.json), and the two copies are the same: the files byte
# for byte, the records apart from the mark of a copy that a review added to
# Z: (z_copy). The script that made the file is not run again. Nothing is
# copied. In a publisher's session each check is kept in
# <dw_records_dir>/<folder>/publish/<file>.json, also when it stops, and
# <dw_records_dir>/<folder>/report_publisher.md is made from those files.
# The same in R (dw_publish.R) and Stata (_dw_publish_check.ado); parity
# cases publish_check and publish_report.

#: The order of the codes: the one that stops the call is the first.
_ORDER = ("PUBLISH_NOT_CHECKED", "PUBLISH_FILE_MISSING", "PUBLISH_RECORD_MISSING", "PUBLISH_COPIES_DIFFER")
_FORMAT = "dw_publish.record/1"


def _places(path: str) -> Dict[str, Any]:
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


def _hash(path: str) -> Optional[str]:
    try:
        return _sha256_file(path).lower()
    except OSError:
        return None


def _look(path: str) -> Dict[str, Any]:
    """Look at the two places of a file: the fields of the publication
    record, and ``problems``, each with ``code``, ``text`` and ``who`` (who
    can settle it)."""
    at = _places(path)
    problems: List[Dict[str, str]] = []

    def add(code: str, text: str, who: str) -> None:
        problems.append({"code": code, "text": text, "who": who})

    def side(p: str) -> str:
        return f"{p}.provenance.json"

    def there(p: str) -> str:
        return "found" if os.path.exists(p) else "missing"

    file = at["key"] if at["folder"] == "_root" else f"{at['folder']}/{at['key']}"
    teams = {"file": "not checked", "record": "not checked"}
    z = dict(teams) if at["z_state"] != "none" else {"file": "no Z:", "record": "no Z:"}

    if at["teams"] is None:
        add("PUBLISH_NOT_CHECKED", f"{file} has no place in the deposit", "the producer")
    elif not at["deposit"]:
        add("PUBLISH_NOT_CHECKED", "the deposit's folder is not on this computer",
            "whoever publishes: connect it and call again")
    else:
        teams = {"file": there(at["teams"]), "record": there(side(at["teams"]))}
    if at["teams"] is not None and at["z_state"] != "none":
        if at["z_state"] == "unreachable":
            add("PUBLISH_NOT_CHECKED", "Z: cannot be reached", "whoever publishes: connect it and call again")
        elif at["z"] is None:
            add("PUBLISH_NOT_CHECKED", f"{file} has no place on Z:", "the producer")
        else:
            z = {"file": there(at["z"]), "record": there(side(at["z"]))}
    on_z = "a reviewer's run, or the producer"
    if teams["file"] == "missing":
        add("PUBLISH_FILE_MISSING", f"{file} is not in the deposit", "the producer")
    if z["file"] == "missing":
        add("PUBLISH_FILE_MISSING", f"{file} is not on Z:", on_z)
    if teams["record"] == "missing":
        add("PUBLISH_RECORD_MISSING", f"the record of {file} is not in the deposit", "the producer")
    if z["record"] == "missing":
        add("PUBLISH_RECORD_MISSING", f"the record of {file} is not on Z:", on_z)

    busy = "whoever publishes: call again when the file is free"
    sha = None
    if teams["file"] == "found":
        sha = _hash(at["teams"])
        if sha is None:
            add("PUBLISH_NOT_CHECKED", f"{file} could not be read in the deposit", busy)
    same = "no Z:" if at["z_state"] == "none" else "not checked"
    if teams["file"] == z["file"] == "found" and sha is not None:
        other = _hash(at["z"])
        if other is None:
            add("PUBLISH_NOT_CHECKED", f"{file} could not be read on Z:", busy)
        else:
            same = "yes" if other == sha else "no"
            if same == "no":
                add("PUBLISH_COPIES_DIFFER", f"the deposit and Z: hold different versions of {file}", "the producer")
    if teams["record"] == z["record"] == "found":
        a, b = side(at["teams"]), side(at["z"])
        if _hash(a) != _hash(b) and not _same_record(a, b):
            same = "no" if same == "yes" else same
            add("PUBLISH_COPIES_DIFFER", f"the deposit and Z: hold different records of {file}", "the producer")
    elif same == "yes":
        same = "not checked"

    rec = (_read_record(at["teams"]) if at["teams"] else None) or {}
    made = rec.get("written_with") if isinstance(rec.get("written_with"), dict) else {}
    language = " ".join(x for x in (_str1(made.get("language")), _str1(made.get("version"))) if x)
    kit = _str1(made.get("toolkit"))
    written = _parse_iso(_str1(rec.get("written_at")))
    rec_sha = _str1(rec.get("sha256"))
    found = {p["code"] for p in problems}
    review, reviewer = _review_of(at, sha)
    return {
        "file": at["key"], "folder": at["folder"], "decision": "stopped" if problems else "ready",
        "codes": [c for c in _ORDER if c in found], "sha256": sha,
        "record_describes_file": ("not known" if sha is None or rec_sha is None
                                  else "yes" if rec_sha.lower() == sha else "no"),
        "produced_by": _str1(rec.get("user")),
        "produced_at": _iso(written) if written else _str1(rec.get("written_at")),
        "produced_with": ", ".join(x for x in (language, f"cso-toolkit {kit}" if kit else "") if x) or None,
        "review": review, "reviewed_by": reviewer,
        "teams": teams, "z": z, "same": same, "problems": problems}


def _review_of(at: Dict[str, Any], sha: Optional[str]) -> Tuple[str, Optional[str]]:
    """What the review file says about the file: its status, and by whom."""
    if at["wrk"]:
        with _quiet():
            root = _dir("dw_publish", "publication record")
        entry = _read(f"{root}/{at['folder']}/review.yml").get(at["key"]) if root else None
        if entry is not None:
            was = (entry["deposited"]["sha256"] or "").lower()
            return ("of another version" if sha is not None and was != sha else entry["status"]), entry["reviewer"]
    return "no review found", None


def _keep_check(check: Dict[str, Any], call: Dict[str, Any]) -> Optional[str]:
    """Keep the check, and write the folder's report from all that are kept.

    The report's path, or ``None`` without a folder for records.
    """
    root = _dir("dw_publish", "publication record")
    if root is None:
        return None
    record: Dict[str, Any] = {"format": _FORMAT}
    record.update({k: check[k] for k in ("file", "folder", "decision", "codes")})
    record.update(call)
    record.update({"submitted": False, "checked_by": _current_user(), "checked_at": _now_iso(),
                   "written_with": _written_with()})
    record.update({k: check[k] for k in ("sha256", "record_describes_file", "produced_by", "produced_at", "produced_with",
                                         "review", "reviewed_by", "teams", "z", "same", "problems")})
    base = Path(root) / check["folder"]

    def put(file: Path, text: str) -> None:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(text.encode("utf-8"))

    put(base / "publish" / f"{check['file']}.json", json.dumps(record, indent=2, ensure_ascii=False) + "\n")
    kept = sorted((f.relative_to(base / "publish").as_posix(), f) for f in (base / "publish").rglob("*.json"))
    records = []
    for _, f in kept:
        try:
            r = json.loads(f.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if isinstance(r, dict) and r.get("format") == _FORMAT:
            records.append(r)
    report = base / "report_publisher.md"
    put(report, "\n".join(_report(check["folder"], records)) + "\n")
    return f"{root}/{check['folder']}/report_publisher.md"


def _report(folder: str, records: List[Dict[str, Any]]) -> List[str]:
    """The lines of the publisher's report, from the publication records of a
    folder and nothing else."""
    def s(r: Any, k: str) -> str:
        return (_str1(r.get(k)) or "") if isinstance(r, dict) else ""

    def some(k: str) -> List[str]:
        return sorted({s(r, k) for r in records} - {""})

    def who(names: str, times: Optional[str], none: str) -> str:
        if not some(names):
            return none
        return ", ".join([", ".join(some(names))] + (some(times)[-1:] if times else []))

    found = {c for r in records for c in r.get("codes") or []}
    stopped = [c for c in _ORDER if c in found]
    out = [f"# Publisher's report: {folder}", "",
           "> - **Produced by:** " + ", ".join([who("produced_by", "produced_at", "not recorded")] + some("produced_with")),
           "> - **Reviewed by:** " + who("reviewed_by", None, "no review found"),
           "> - **Checked by:** " + who("checked_by", "checked_at", "not recorded"),
           "> - **Mode:** publisher", "",
           "**Decision:** " + (f"stopped: {', '.join(stopped)}" if stopped else "ready"), "",
           "**Script rerun:** no (the check reads the two places)", "",
           "| File | Checksum | File on Teams | Record on Teams | File on Z: | Record on Z: | Same |",
           "|---|---|---|---|---|---|---|"]
    for r in records:
        cells = [s(r, "file").replace("|", "\\|"), s(r, "sha256")[:12] or "not known", s(r.get("teams"), "file"),
                 s(r.get("teams"), "record"), s(r.get("z"), "file"), s(r.get("z"), "record"), s(r, "same")]
        out.append(f"| {' | '.join(cells)} |")
    out += ["", "## Review", ""]
    out += [f"- {s(r, 'file')}: {s(r, 'review')}" + (f", by {s(r, 'reviewed_by')}" if s(r, "reviewed_by") else "")
            for r in records]
    odd = [r for r in records if s(r, "record_describes_file") == "no"]
    if odd:
        out += ["", "## Records that do not describe their file", ""]
        out += [f"- {s(r, 'file')}: its record has another SHA-256, so the file was changed after it was saved."
                for r in odd]
    out += ["", "## Submitted", ""]
    for r in records:
        state = ("submitted" if r.get("submitted") is True else
                 "not submitted (dry run)" if s(r, "decision") == "ready" else "not submitted (stopped)")
        out.append(f"- {s(r, 'file')}: {state}; indicator {s(r, 'indicator')}, vintage {s(r, 'vintage')}, "
                   f"sector {s(r, 'sector')}, endpoint {s(r, 'endpoint')}")
    out += ["", "## What stops it, and who can settle it", ""]
    left = [f"- {s(p, 'code')}: {s(p, 'text')}. Who can settle it: {s(p, 'who')}."
            for r in records for p in r.get("problems") or []]
    return out + (left or ["Nothing."])


def _say_check(check: Dict[str, Any], path: str, publisher: bool, report: Optional[str]) -> None:
    """Say what the check found: a stop for a publisher, warnings for a producer."""
    why = "a file is published only when the deposit and Z: hold the same file and the same record."
    for code in check["codes"]:
        # A publisher's stop names everything, so that one call is enough.
        problems = [p for p in check["problems"] if publisher or p["code"] == code]
        text = "; ".join(p["text"] for p in problems) + "."
        fix = "; ".join(dict.fromkeys(p["who"] for p in problems)) + " can settle it."
        if report:
            fix += f" The report is {report}."
        if publisher:
            raise _stop(code, RuntimeError,
                        f"[cso_toolkit.dw_publish] Not published: {text}\n  Why: {why}\n  Fix: {fix}", path=path)
        _warn(code, "dw_publish", f"A publisher's session would stop here: {text}", why=why, fix=fix, path=path)
