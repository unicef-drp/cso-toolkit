"""Project-level collaboration model (``cso_project.yml``).

Python port of ``r/R/dw_project.R``: same file, same keys, same error
envelopes, same sidecar fields.

Session MODES stay per person: ``dw_mode`` (producer | reviewer | publisher) comes from
each user's ``~/.config/user_config.yml``.  How many people may PRODUCE is a
property of the PROJECT, committed in the repository as ``cso_project.yml``::

    schema: cso_project/1
    collaboration: single-producer | multi-producer
    collaboration_since: 2026-11-20
    members:            # optional, informational
      - jdoe

An absent file means ``single-producer``: the toolkit behaves exactly as it
did before the file existed.  In a ``multi-producer`` project,
:func:`cso_toolkit.dw_save` guards an existing output against out-of-band
changes and concurrent writes, and records the lineage (previous sha256 /
user / time, git branch and commit) in the provenance sidecar.

* :func:`dw_collaboration` resolves (once per session) and returns the model.
* :func:`dw_set_collaboration` writes ``cso_project.yml`` and baselines the
  existing sidecars, in one reviewed commit.

Session state (in :mod:`cso_toolkit._state`, like ``dw_mode``):
``dw_collaboration_model``, ``dw_project_file``, ``dw_session_start``.
"""

from __future__ import annotations

import datetime as _dt
import getpass
import hashlib
import json
import logging
import math
import os
import re
import subprocess
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Union

from . import _state
from ._deprecation import RENAMED_ARG, args_renamed

_log = logging.getLogger(__name__)

_COLLAB_MODELS = ("single-producer", "multi-producer")
_PROJECT_FILE = "cso_project.yml"
_PROJECT_SCHEMA = "cso_project/1"
# A time as every record writes it since v0.21.0 (#614).
_TS_FORMAT = "%Y-%m-%dT%H:%M:%SZ"


# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

def _iso(t: _dt.datetime) -> str:
    """A time with its zone, as a record writes it: ``YYYY-MM-DDTHH:MM:SSZ``."""
    return t.astimezone(_dt.timezone.utc).strftime(_TS_FORMAT)


def _now_iso() -> str:
    """The current time as a record writes it."""
    return _iso(_dt.datetime.now(_dt.timezone.utc))


def _parse_iso(value: Any) -> Optional[_dt.datetime]:
    """Parse a record's time; None when it does not parse.

    ``YYYY-MM-DDTHH:MM:SS`` followed by ``Z``, or by the offset records had
    before v0.21.0 (``+0000``, or a local one).
    """
    if not isinstance(value, str) or not value:
        return None
    try:
        return _dt.datetime.strptime(value, "%Y-%m-%dT%H:%M:%S%z")
    except ValueError:
        return None


def _login() -> str:
    """The login name: the key of a user's block in ``user_config.yml``.

    ``USERNAME`` (Windows), then :func:`getpass.getuser` (``LOGNAME``,
    ``USER``, ``LNAME``, then the password database), then
    :func:`os.getlogin`: the same order as R's ``.dw_login()`` (#178); the
    generated profiles and Stata follow it too (step 4, decision 3). ``""``
    only when nothing answers.
    """
    user = os.environ.get("USERNAME")
    if user:
        return user
    try:
        user = getpass.getuser() or ""
    except (OSError, KeyError, ImportError):  # no env var and no pwd entry
        user = ""
    if user:
        return user
    # Windows has no password database, so getpass.getuser() fails when no
    # variable is set; R then asks the OS (Sys.info()[["user"]]), and
    # os.getlogin() does the same here (#320).
    try:
        return os.getlogin() or ""
    except OSError:
        return ""


def _identity() -> str:
    """The identity a user chose to have recorded (#261), or ``""``.

    The environment variable ``CSO_USER_ID``, trimmed. The generated profile
    sets it from ``dw_user_id`` in the user's block of ``user_config.yml``.
    """
    return os.environ.get("CSO_USER_ID", "").strip()


def _current_user() -> str:
    """The name recorded in every file the toolkit writes.

    The identity when one is set, else the login. Sidecars, the
    multi-producer guards, the pull record, publish payloads, report
    preambles and generated headers all use it. What selects a user's block
    or builds a path uses the login (:func:`_login`).
    """
    return _identity() or _login()


def _report_header(path: Union[str, os.PathLike, None]) -> List[str]:
    """The header of a Markdown report: who produced the data, who reviewed it (#615).

    The producer comes from the record of the file the report is about, the
    reviewer from the session. The lines go in a quote below the title, so
    that they stay apart from the list that may follow, and so that a check
    can take them out: the rest of the report is the same for the same data.
    """
    from .dw_warnings import _record_of

    rec: Any = {} if path is None else _record_of(path)

    def text(d: Any, k: str) -> Optional[str]:
        x = d.get(k) if isinstance(d, dict) else None
        return x if isinstance(x, str) and x != "" else None

    written_with = rec.get("written_with")
    at = text(rec, "written_at")
    t = _parse_iso(at)
    language, version = text(written_with, "language"), text(written_with, "version")
    kit = text(written_with, "toolkit")
    who = [text(rec, "user"), at if t is None else _iso(t),
           " ".join(x for x in (language, version) if x) if language else None,
           f"cso-toolkit {kit}" if kit else None]
    produced = ", ".join(x for x in who if x) or "not recorded"
    sha = text(rec, "sha256")
    if sha and any(who):
        try:
            if _sha256_file(str(path)).lower() != sha.lower():
                produced += " (the file has changed since this record)"
        except OSError:
            pass
    mode = _state._get("dw_mode") or None
    return ([f"> - **Produced by:** {produced}"]
            + ([f"> - **Reviewed by:** {_current_user()}, {_now_iso()}"] if mode == "reviewer" else [])
            + ([f"> - **Checked by:** {_current_user()}, {_now_iso()}"] if mode == "publisher" else [])
            + [f"> - **Mode:** {mode or 'not set'}"])


def dw_current_user() -> str:
    """The name the toolkit records for you.

    The toolkit writes a name into the files it makes: the provenance record
    of each output, the record of a download, the toolkit manifest, reports
    and generated scripts. That name is your login unless you choose another
    one.

    To choose one, add ``dw_user_id`` to your block of
    ``~/.config/user_config.yml``; the project profile copies it into the
    environment variable ``CSO_USER_ID``. Or set ``CSO_USER_ID`` yourself,
    which wins. Spaces around the value are dropped, and an empty value
    counts as not set. Your login still selects your block in
    ``user_config.yml`` and builds the paths.

    Use this function in a script that writes its own records, so that they
    carry the same name.

    In a multi-producer project the guards of :func:`dw_save` compare this
    name. After you set or change it, the first save over a file of yours may
    stop, because the record holds your former name: check that the file is
    yours and save once with ``takeover=True``.

    Returns
    -------
    str
        ``""`` when neither an identity nor a login can be found.

    Examples
    --------
    >>> import os
    >>> os.environ["CSO_USER_ID"] = "Data team"
    >>> dw_current_user()
    'Data team'
    >>> del os.environ["CSO_USER_ID"]
    """
    return _current_user()


def _str1(value: Any) -> Optional[str]:
    """A non-empty string, or None (for sidecar fields that may be missing)."""
    return value if isinstance(value, str) and value else None


def _sha256_file(path: Union[str, Path]) -> str:
    """SHA-256 of a file's bytes, as a lower-case hex digest.

    The one place the Python toolkit hashes a file: dw_io and dw_deposit
    import it from here. It streams 64 KiB blocks through hashlib, so a file
    of any size is hashed without loading it, and it never asks for the
    file's owner (R's digest(file = ) did, through file.info(), and warned on
    the Z: drive). A missing path or a folder raises OSError. Parity case
    file_sha256 holds it to R and to Stata's helper.
    """
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(65536), b""):
            h.update(block)
    return h.hexdigest()


def _session_start() -> str:
    """Session start time (ISO-8601 UTC); set on first use."""
    start = _state._get("dw_session_start")
    if isinstance(start, str) and start:
        return start
    start = _now_iso()
    _state.dw_session_start = start
    return start


def _find_project_file(start: Union[str, Path]) -> Optional[str]:
    """Walk up from ``start`` to the first ``cso_project.yml``.

    Stops at the repository root (the first folder holding ``.git``) so a
    repository without the file never picks up a parent folder's.
    """
    d = Path(start).resolve(strict=False)
    if d.exists() and not d.is_dir():
        d = d.parent
    while True:
        cand = d / _PROJECT_FILE
        if cand.exists():
            return str(cand).replace("\\", "/")
        if (d / ".git").exists():
            return None
        if d.parent == d:
            return None
        d = d.parent


def _check_places(x: Any, file: Union[str, Path], twice: Optional[str] = None) -> Optional[Dict[str, Any]]:
    """Check the ``places`` block: where each folder's original is kept (from v0.23.0).

    ``default`` and the folders under ``raw/`` and ``wrk/`` name a home:
    ``repo``, ``teams`` or ``z``.  ``repo_raw`` and ``repo_wrk`` are the
    repository's own folders, from its root.  A mistake stops: read as
    something else, it would send data to the wrong place.  R
    (``.dw_check_places``) and Stata (``_dw_homes``) apply the same rules.
    """
    if x is None:
        return None

    def bad(what: str, fix: str) -> None:
        raise ValueError(f"[cso_toolkit.places] {file}: {what}\n  Fix: {fix}")

    if not isinstance(x, dict) or not x:
        bad("`places` must be a list of `folder: home` lines.",
            "write one folder per line, indented, as templates/cso_project.yml shows.")
    val = {str(k): "" if v is None else str(v) for k, v in x.items()}
    for k in ("default", "repo_raw", "repo_wrk"):
        if not val.get(k):
            bad(f"`places` has no `{k}`.", "add the line; templates/cso_project.yml has an example.")
    own = ("repo_raw", "repo_wrk")
    for k in own:
        v = re.sub(r"/+$", "", re.sub(r"^(\./)+", "", val[k].replace("\\", "/")))
        if v in ("", ".") or re.match(r"/|~|[A-Za-z]:", v) or ".." in v.split("/"):
            bad(f"`{k}: {val[k]}` is not a folder inside the repository.",
                "give the path from the repository's root, such as 01_dw_prep/011_rawdata.")
        val[k] = v
    a, b = (val[k].lower() + "/" for k in own)
    if a.startswith(b) or b.startswith(a):
        bad("`repo_raw` and `repo_wrk` are the same folder, or one is inside the other.",
            "give the raw and the working data a folder each.")
    homes = {k: v for k, v in val.items() if k not in own}
    for k, v in homes.items():
        if v not in ("repo", "teams", "z"):
            bad(f"`{k}: {v}` is not a home.", "use repo, teams or z.")
    folders: Dict[str, str] = {}
    seen = set()
    for k, v in homes.items():
        if k == "default":
            continue
        k = re.sub(r"/+$", "", k.replace("\\", "/"))
        if not re.match(r"(raw|wrk)/[^/]", k) or ".." in k.split("/"):
            bad(f"`{k}` is not a folder of the raw or the working data.",
                "start it with raw/ or wrk/, such as raw/surveys.")
        if k.lower() in seen:
            twice = twice or k
        seen.add(k.lower())
        folders[k] = v
    if twice:
        bad(f"`{twice}` is there twice.", "keep one line for each folder.")
    return {"default": homes["default"], "repo_raw": val["repo_raw"], "repo_wrk": val["repo_wrk"],
            "folders": folders}


def _repeated_place(file: Union[str, Path]) -> Optional[str]:
    """A key that ``places`` has twice; PyYAML keeps the last one and says nothing."""
    import yaml
    with open(file, encoding="utf-8") as f:
        top = yaml.compose(f, Loader=yaml.SafeLoader)
    for k, v in getattr(top, "value", None) or []:
        if getattr(k, "value", None) == "places" and isinstance(v, yaml.MappingNode):
            keys = [str(n.value) for n, _ in v.value]
            return next((n for i, n in enumerate(keys) if n in keys[:i]), None)
    return None


def _home_of(name: str, places: Optional[Dict[str, Any]]) -> Optional[str]:
    """The home of a file by its project name (``raw/...`` or ``wrk/...``).

    The longest folder that holds it decides, else ``default``.  Upper and
    lower case count as the same, as on Teams and Z:.
    """
    if places is None:
        return None
    hit = [f for f in places["folders"] if (name.lower() + "/").startswith(f.lower() + "/")]
    return places["folders"][max(hit, key=len)] if hit else places["default"]


def _where(path: Union[str, Path], original: Optional[str] = None, fn: str = "dw_save") -> Optional[Dict[str, Any]]:
    """Where a file's original and its copies are, in a project that sets ``places``.

    A path given to ``dw_save()`` or ``dw_use()`` is a name: the same file by
    its path in the repository, on Teams or on Z:.  The name comes from the
    ``*Canonical`` roots and from ``repo_raw`` and ``repo_wrk``, never from
    ``teamsWrkData``: a conductor may point that at a run's own folder.

    ``original`` is ``"teams"`` or ``"z"`` for this call only; a path on Z:
    means ``"z"``.  ``None`` when the project has no ``places``, or the file
    is in none of its data folders: nothing changes for it.  Else ``name``
    (``wrk/ed/a.csv``), ``home`` (``repo``, ``teams`` or ``z``), ``root``, and
    the paths ``repo``, ``teams`` and ``z`` (``None``: not set or not
    connected).
    """
    from .dw_io import _dw_z_mirror_path, _normalize, _rel_under, _swap_root

    def get(name: str) -> Optional[str]:
        x = _state._get(name)
        return str(x) if x not in (None, "") else None

    root = get("rootFolder")
    file = _find_project_file(root or os.getcwd())
    # A project file without the block is not parsed: nothing changes for it.
    has = file is not None and re.search(rb"^[\"']?places[\"']?[ \t]*:", Path(file).read_bytes(), re.M)
    places = _read_project(file).get("places") if file and has else None
    if places is None:
        if original is None:
            return None
        raise ValueError(f'[cso_toolkit.{fn}] `original = "{original}"` needs the block `places` in cso_project.yml, and this project has none.\n'
                         " Fix: add the block (templates/cso_project.yml has an example), or drop `original`.")
    if root is None:
        raise ValueError(f"[cso_toolkit.places] {file} sets `places`, and `rootFolder` is not set.\n"
                         " Why: files are saved in the repository, and the working folder is no safe guide to where that is.\n"
                         " Fix: run the project's profile first, which sets rootFolder.")
    root = _normalize(os.path.dirname(str(file)))
    canon = {"raw": get("teamsRawDataCanonical"), "wrk": get("teamsWrkDataCanonical")}
    repo = {"raw": f"{root}/{places['repo_raw']}", "wrk": f"{root}/{places['repo_wrk']}"}

    def under(p: Optional[Union[str, Path]], roots: Dict[str, Any]) -> Optional[Sequence[str]]:
        for k, r in roots.items():
            rel = _rel_under(p, r) if p and r else None
            if rel:
                return k, rel
        return None

    at = under(path, repo) or under(path, canon)
    on_z = False
    if at is None:
        at = under(_swap_root(path, get("dwZDrive"), get("teamsFolderCanonical")), canon)
        on_z = at is not None
    if at is None:
        return None
    kind, rel = at
    name = f"{kind}/{rel}"
    teams = _swap_root(f"{repo[kind]}/{rel}", repo[kind], canon[kind])
    return {"name": name, "home": original or ("z" if on_z else _home_of(name, places)), "root": root,
            "repo": f"{repo[kind]}/{rel}", "teams": teams, "z": _dw_z_mirror_path(teams) if teams else None}


def _base_decide(base: str, local: str, deposit: Optional[str]) -> Dict[str, str]:
    """What a read and a save do, from the base, the local file and the deposit.

    The base is what this clone last read or saved of a file
    (:func:`_base_get`).  It decides; dates never do.  Each argument is a key
    (:func:`_base_key`), ``""`` when there is none; ``deposit=None``: it
    cannot be reached.  ``read`` is ``local``, ``local_warn``, ``copy``,
    ``copy_keep`` (the local file is kept first), ``stop_unread``,
    ``stop_both`` or ``none``; ``save`` is ``save``, ``stop_unread``,
    ``stop_theirs``, ``stop_both`` or ``stop_cut_off``.  Shared table:
    ``conformance/fixtures/places_decisions.csv`` (parity case ``places_base``).
    """
    if deposit is None:
        return {"read": "local_warn" if local else "none", "save": "stop_cut_off"}
    if local and local == deposit:
        return {"read": "local", "save": "save"}
    mine = bool(local) and local != base
    theirs = deposit != base
    if not deposit:
        read = "local_warn" if local else "none"
    elif not local:
        read = "copy"
    elif not base:
        read = "stop_unread"
    elif mine and theirs:
        read = "stop_both"
    else:
        read = "copy_keep" if theirs else "local_warn"
    if not theirs:
        save = "save"
    elif not base:
        save = "stop_unread"
    else:
        save = "stop_both" if mine else "stop_theirs"
    return {"read": read, "save": save}


def _base_key(path: Union[str, Path], once: bool = False) -> str:
    """What identifies a file's contents in the base.

    Its SHA-256, or for an Excel workbook that of its contents, since
    SharePoint rewrites the rest.  ``""`` when there is no file.  With
    ``once``, for a read, the SHA-256 this session calculated is taken when
    the file's size and time are the same; a save calculates it.
    """
    from .dw_io import _content_sha256, _is_workbook, _sha_once
    p = Path(path)
    if not p.is_file():
        return ""
    key = _content_sha256(p) if _is_workbook(p) else None
    try:
        return (key or (_sha_once(str(p)) if once else _sha256_file(p))).lower()
    except OSError as e:
        raise OSError(f"[cso_toolkit.places] {p} cannot be read, so it cannot be compared.\n"
                      " Fix: close it in other programs, and run again.") from e


def _base_file(root: Union[str, Path], name: str) -> Path:
    """The base of one file: ``.dw_base/<project name>.sha256`` in the repository.

    One small file for each data file, ignored by Git, so two sessions that
    save different files never write the same one.
    """
    return Path(root) / ".dw_base" / f"{name}.sha256"


def _base_get(root: Union[str, Path], name: str) -> str:
    """The base, or ``""``.

    One that cannot be read counts as none: a save then stops instead of
    replacing.
    """
    try:
        x = _base_file(root, name).read_bytes().split(b"\n", 1)[0].strip().decode("ascii")
    except (OSError, UnicodeDecodeError):
        return ""
    return x if re.fullmatch(r"[0-9a-f]{64}", x) else ""


def _base_set(root: Union[str, Path], name: str, key: str) -> Path:
    """Record what this clone now has."""
    f = _base_file(root, name)
    tmp = f.with_name(f"{f.name}.{os.getpid()}.tmp")
    try:
        f.parent.mkdir(parents=True, exist_ok=True)
        tmp.write_bytes(f"{key}\n".encode("ascii"))
        os.replace(tmp, f)
    except OSError as e:
        tmp.unlink(missing_ok=True)
        raise OSError(f"[cso_toolkit.places] {f} cannot be written.\n"
                      " Fix: check that the repository's folder can be written to, and run again.") from e
    return f


def _read_project(file: Union[str, Path]) -> Dict[str, Any]:
    """Read and validate a ``cso_project.yml``."""
    try:
        import yaml
    except ImportError as exc:  # pragma: no cover - PyYAML is an optional dep
        raise ImportError(
            f"[cso_toolkit.dw_collaboration] Reading {file} needs PyYAML.\n"
            "  Fix: `pip install PyYAML` (or `pip install cso-toolkit[yaml]`)."
        ) from exc
    try:
        with open(file, encoding="utf-8") as f:
            proj = yaml.safe_load(f)  # cso-allow: io-yaml
    except yaml.YAMLError as exc:
        raise ValueError(
            f"[cso_toolkit.dw_collaboration] {file} is not valid YAML.\n"
            f"  Parser said: {exc}\n"
            "  Fix: restore the file from version control, or rewrite it "
            "with dw_set_collaboration()."
        ) from exc
    if proj is None:
        proj = {}
    if not isinstance(proj, dict):
        raise ValueError(
            f"[cso_toolkit.dw_collaboration] {file} must be a YAML mapping "
            "(key: value lines).\n"
            "  Fix: start from templates/cso_project.yml, or rewrite it with "
            "dw_set_collaboration()."
        )
    schema = proj.get("schema", _PROJECT_SCHEMA)
    if str(schema) != _PROJECT_SCHEMA:
        raise ValueError(
            f"[cso_toolkit.dw_collaboration] {file} declares schema "
            f"'{schema}'; this toolkit reads '{_PROJECT_SCHEMA}'.\n"
            "  Fix: upgrade cso-toolkit, or correct the `schema:` line."
        )
    collab = proj.get("collaboration", "single-producer")
    if collab is None:
        collab = "single-producer"
    if collab not in _COLLAB_MODELS:
        raise ValueError(
            f"[cso_toolkit.dw_collaboration] {file} sets `collaboration: "
            f"{collab}`; it must be 'single-producer' or 'multi-producer'.\n"
            "  Fix: correct the value, or set it with dw_set_collaboration()."
        )
    proj["schema"] = _PROJECT_SCHEMA
    proj["collaboration"] = collab
    since = proj.get("collaboration_since")
    if since is not None:
        # PyYAML turns an unquoted date into datetime.date; R reads a string.
        proj["collaboration_since"] = (
            since.isoformat() if hasattr(since, "isoformat") else str(since)
        )
    members = proj.get("members")
    if members is not None:
        if isinstance(members, (list, tuple)):
            proj["members"] = [str(x) for x in members]
        else:
            proj["members"] = [str(members)]
    if proj.get("places") is not None:
        proj["places"] = _check_places(proj["places"], file, _repeated_place(file))
    proj["file"] = str(file)
    return proj


# ---------------------------------------------------------------------------
# dw_collaboration — resolve the model once per session
# ---------------------------------------------------------------------------

def dw_collaboration(root: Optional[Union[str, Path]] = None,
                     reload: bool = False, *, refresh: Any = RENAMED_ARG) -> str:
    """Resolve the collaboration model of the current project.

    Returns ``"single-producer"`` or ``"multi-producer"``.  The model is a
    **project** property, committed in ``cso_project.yml`` at the
    repository root, the same for every collaborator; the session **mode**
    (``dw_mode``: producer, reviewer or publisher) stays per person.  An absent file
    means ``"single-producer"``, the toolkit's behaviour before the file
    existed.

    The model is resolved once per session and cached in
    :mod:`cso_toolkit._state` (``dw_collaboration_model``,
    ``dw_project_file``), together with the session start time
    (``dw_session_start``) that :func:`cso_toolkit.dw_save` uses to detect
    concurrent writes.  Discovery walks up from ``root`` (default:
    ``_state.rootFolder``, else the working directory) to the first
    ``cso_project.yml``, stopping at the repository root (the first folder
    holding ``.git``).

    Parameters
    ----------
    root
        Folder to start the search from.  Passing it (or ``reload=True``)
        re-resolves and re-caches the model.
    reload
        Ignore the cached value and read the file again.
    refresh
        Renamed ``reload`` in v0.21.0; using it raises an error.

    Returns
    -------
    str
        ``"single-producer"`` or ``"multi-producer"``.

    Raises
    ------
    ValueError
        ``[cso_toolkit.dw_collaboration]`` envelope when the file is not
        valid YAML, declares another schema, or sets an unknown model.

    Examples
    --------
    A project without ``cso_project.yml`` is single-producer:

    >>> import tempfile
    >>> dw_collaboration(root=tempfile.mkdtemp())
    'single-producer'
    """
    args_renamed("dw_collaboration", {"refresh": "reload"}, {"refresh": refresh})
    cached = _state._get("dw_collaboration_model")
    if root is None and not reload and cached in _COLLAB_MODELS:
        return cached
    start = root or _state._get("rootFolder") or os.getcwd()
    file = _find_project_file(start)
    proj = _read_project(file) if file else None
    model = proj["collaboration"] if proj else "single-producer"
    _state.dw_collaboration_model = model
    _state.dw_project_file = file
    _session_start()
    _log.debug("[dw_collaboration] start=%s file=%s model=%s", start, file, model)
    return model


# ---------------------------------------------------------------------------
# dw_save pre-flight
# ---------------------------------------------------------------------------

def _git_timeout() -> float:
    """Seconds a git call on dw_save's path may take.

    ``CSO_GIT_TIMEOUT`` when it is a positive finite number, rounded up to
    a whole second, otherwise 60. R's ``.dw_git_timeout()`` and Stata's
    helper read the same variable the same way (R must round: its
    ``system2()`` ignores fractions and treats 0 as no timeout). A call that runs out of time counts as failed: no branch or
    commit is recorded, and the output is not "settled", so the
    concurrent-write check still runs (fail closed).
    """
    try:
        v = float(os.environ.get("CSO_GIT_TIMEOUT", ""))
    except ValueError:
        return 60
    return math.ceil(v) if math.isfinite(v) and v > 0 else 60


def _git_info(path: Union[str, Path]) -> Dict[str, Optional[str]]:
    """Best-effort git branch and commit of the folder holding ``path``."""
    folder = str(Path(path).resolve(strict=False).parent)

    def run(*args: str) -> Optional[str]:
        try:
            proc = subprocess.run(["git", "-C", folder, *args],
                                  capture_output=True, text=True,
                                  timeout=_git_timeout())
        except (OSError, subprocess.SubprocessError):
            return None
        out = proc.stdout.strip()
        return out if proc.returncode == 0 and out and "\n" not in out else None

    return {"branch": run("rev-parse", "--abbrev-ref", "HEAD"),
            "commit": run("rev-parse", "HEAD")}


def _git_settled(path: Union[str, Path], sidecar: Union[str, Path]) -> bool:
    """Is an output settled in git (#178)?

    True when ``path`` and its sidecar are both tracked and identical to
    ``HEAD`` (no staged or unstaged change). The previous write then reached
    this session through git (a pull, a merge, a checkout), so it is the
    state this session builds on, not a concurrent write. False outside a
    repository, when git is missing, or when either file is untracked or
    modified.
    """
    folder = str(Path(path).resolve(strict=False).parent)
    files = [Path(path).name, Path(sidecar).name]

    def ok(*args: str) -> bool:
        try:
            proc = subprocess.run(["git", "-C", folder, *args],
                                  capture_output=True, timeout=_git_timeout())
        except (OSError, subprocess.SubprocessError):
            return False
        return proc.returncode == 0

    return (ok("--literal-pathspecs", "ls-files", "--error-unmatch", "--", *files)
            and ok("--literal-pathspecs", "diff", "--quiet", "HEAD", "--", *files))


_EOL_TEXT_EXTS = {"csv", "tsv", "txt", "json", "md", "tex", "yml", "yaml",
                  "xml", "html"}


def _sha256_eol_variants(path: Union[str, Path]) -> List[str]:
    """SHA-256 of a text file with its line endings converted (#178).

    A Windows clone with ``core.autocrlf=true`` checks a tracked output out
    with CRLF line endings, so its bytes no longer match the sidecar written
    with LF (and the other way round). Returns the hashes of the file with
    every CRLF turned into LF and with every lone LF turned into CRLF; an
    empty list for formats that are not line-based text.
    """
    if Path(path).suffix.lower().lstrip(".") not in _EOL_TEXT_EXTS:
        return []
    try:
        data = Path(path).read_bytes()
    except OSError:
        return []
    lf = data.replace(b"\r\n", b"\n")
    crlf = lf.replace(b"\n", b"\r\n") if b"\r" not in data else _lone_lf_to_crlf(data)
    return [hashlib.sha256(lf).hexdigest(), hashlib.sha256(crlf).hexdigest()]


def _lone_lf_to_crlf(data: bytes) -> bytes:
    """Turn every LF not preceded by CR into CRLF, leaving CRLF as is."""
    out = bytearray()
    prev = None
    for byte in data:
        if byte == 0x0A and prev != 0x0D:
            out.append(0x0D)
        out.append(byte)
        prev = byte
    return bytes(out)


def _collab_preflight(path: str, takeover: bool = False,
                      is_reviewer: bool = False,
                      based: bool = False) -> Optional[Dict[str, Any]]:
    """Multi-producer guards + lineage for :func:`cso_toolkit.dw_save`.

    Applies the out-of-band and concurrent-write guards (non-reviewer
    sessions only) and returns the lineage fields for the new sidecar.
    Returns ``None`` in a single-producer project, so the sidecar is
    unchanged.
    """
    if dw_collaboration() != "multi-producer":
        return None
    me = _current_user()
    sidecar = Path(f"{path}.provenance.json")
    file_sha: Optional[str] = None
    prev: Optional[dict] = None
    if Path(path).exists():
        file_sha = _sha256_file(path)
        from .dw_warnings import _record_of

        prev = _record_of(path) or None
    prev_sha = _str1(prev.get("sha256")) if prev else None
    prev_user = _str1(prev.get("user")) if prev else None
    prev_at = _str1(prev.get("written_at")) if prev else None
    fired: List[str] = []

    if not is_reviewer and prev is not None:
        why: List[str] = []
        if prev_sha and file_sha and prev_sha != file_sha:
            if prev_sha in _sha256_eol_variants(path):
                # Same content, other line endings: a CRLF checkout (#178).
                _log.info("[dw_save] note: %s differs from its sidecar only in "
                          "line endings (a CRLF checkout of an LF file, or the "
                          "reverse); not an out-of-band change. Keep tracked "
                          "outputs byte-exact with `output/** -text` in "
                          ".gitattributes.", Path(path).name)
            else:
                fired.append("out_of_band")
                why.append(
                    f"  Why (out-of-band change): the file's SHA-256 "
                    f"({file_sha[:12]}) no longer matches its provenance sidecar "
                    f"({prev_sha[:12]}): someone changed it without dw_save(), so "
                    "replacing it now would discard a change nobody recorded."
                )
        start = _session_start()
        prev_dt, start_dt = _parse_iso(prev_at), _parse_iso(start)
        later = (prev_user and prev_user != me and prev_dt is not None
                 and start_dt is not None and prev_dt > start_dt)
        if later and _git_settled(path, sidecar):
            # Written after this session started, but committed and
            # unmodified: it arrived through git (a pull), so this write
            # builds on it (#178).
            _log.debug("[dw_save] %s: %s's write at %s is committed and "
                       "unmodified (arrived through git); not concurrent",
                       Path(path).name, prev_user, prev_at)
        elif later and not based:   # with `places`, the base knows what this clone has read
            fired.append("concurrent")
            why.append(
                f"  Why (concurrent write): {prev_user} wrote it at {prev_at}, "
                f"after this session started ({start}); two producers writing "
                "the same output in the same window would silently overwrite "
                "each other."
            )
        if fired and not takeover:
            from .dw_warnings import _stop
            raise _stop("FILE_DIFFERS", PermissionError,
                "[cso_toolkit.dw_save] Multi-producer project: refusing to "
                f"replace {path}.\n" + "\n".join(why) + "\n"
                "  Fix:\n"
                "    1. Reconcile first: sync or pull the other change, check "
                "the file's history (git log, the sidecar's user and "
                "written_at), and re-run, OR\n"
                "    2. If you have checked it and mean to replace it, pass "
                "`takeover=True`; the takeover is recorded in the new sidecar.", path=path
            )
        if fired:
            _log.info("[dw_save] takeover: replacing %s despite %s (recorded "
                      "in the sidecar)", Path(path).name, " + ".join(fired))
        elif prev_user and prev_user != me and "baseline" not in prev:
            _log.info("[dw_save] note: %s was last written by %s%s; your write "
                      "follows theirs in its lineage.", Path(path).name,
                      prev_user, f" at {prev_at}" if prev_at else "")

    git = _git_info(path)
    lineage: Dict[str, Any] = {
        "collaboration": "multi-producer",
        "previous_sha256": file_sha or prev_sha,
        "previous_user": prev_user,
        "previous_written_at": prev_at,
        "git_branch": git["branch"],
        "git_commit": git["commit"],
    }
    if takeover:
        lineage["takeover"] = {"user": me, "at": _now_iso(),
                               "overrode": list(fired)}
    return lineage


# ---------------------------------------------------------------------------
# dw_set_collaboration
# ---------------------------------------------------------------------------

def _baseline_text(txt: str, baseline: Dict[str, str]) -> Optional[str]:
    """Insert ``"baseline": {...}`` into a sidecar's JSON text, byte-preserving.

    Returns None when the sidecar is skipped (not a JSON object, already
    baselined, or written under a multi-producer project).
    """
    try:
        parsed = json.loads(txt)
    except ValueError:
        return None
    if not isinstance(parsed, dict):
        return None
    from .dw_warnings import _made_by_read

    if "baseline" in parsed or "collaboration" in parsed or _made_by_read(parsed):
        return None
    pos = txt.rfind("}")
    if pos < 0:
        return None
    nl = "\r\n" if "\r\n" in txt else "\n"
    before = txt[:pos].rstrip()
    after = txt[pos:]

    def val(x: str) -> str:
        return json.dumps(x, ensure_ascii=False)

    member = (
        f'  "baseline": {{{nl}'
        f'    "collaboration": {val(baseline["collaboration"])},{nl}'
        f'    "at": {val(baseline["at"])},{nl}'
        f'    "by": {val(baseline["by"])}{nl}'
        "  }"
    )
    sep = nl if before.endswith("{") else "," + nl
    out = before + sep + member + nl + after
    # Self-check: the result parses and every original field is unchanged.
    try:
        chk = json.loads(out)
    except ValueError:
        return None
    if {k: chk.get(k) for k in parsed} != parsed:
        return None
    return out


def _project_yaml(model: str, since: str, members: Optional[Sequence[str]] = None,
                  extra: Optional[Dict[str, Any]] = None) -> str:
    """Render ``cso_project.yml`` text (identical in R and Python)."""
    lines = [
        "# cso_project.yml -- project-level cso-toolkit settings. Commit this file.",
        "# Session modes (dw_mode: producer | reviewer | publisher) stay per person in",
        "# ~/.config/user_config.yml; this file says how many people may produce.",
        "# Change it with dw_set_collaboration() in one reviewed pull request.",
        f"schema: {_PROJECT_SCHEMA}",
        f"collaboration: {model}",
        f"collaboration_since: {since}",
    ]
    if members:
        lines.append("members:")
        lines.extend(f"  - {m}" for m in members)
    if extra:
        import yaml
        lines.append(yaml.safe_dump(dict(extra), sort_keys=False).rstrip("\n"))
    return "\n".join(lines) + "\n"


def dw_set_collaboration(
    model: str,
    root: Optional[Union[str, Path]] = None,
    members: Optional[Sequence[str]] = None,
    baseline: bool = True,
) -> Dict[str, Any]:
    """Set the project's collaboration model (``cso_project.yml``).

    Writes or updates ``cso_project.yml`` at ``root`` and, with
    ``baseline=True``, adds a ``baseline`` object (``collaboration``,
    ``at``, ``by``) to every existing ``*.provenance.json`` under ``root``.
    The baseline marks artefacts that predate the switch as
    **project-owned**, so the first multi-producer write over them is not
    reported as a change of producer and their lineage chain starts
    cleanly.  The baseline is inserted as text: ``sha256`` and every other
    field of the sidecar are left byte-for-byte as they were.

    Idempotent: a second call with the same arguments changes nothing.
    Commit the result as one reviewed pull request, so every collaborator
    switches at the same commit.

    Parameters
    ----------
    model
        ``"single-producer"`` or ``"multi-producer"``.
    root
        Repository root that holds (or will hold) ``cso_project.yml``.
        Default: ``_state.rootFolder``, else the working directory.
    members
        Informational list of collaborators' user names or handles.
        ``None`` keeps the current list.
    baseline
        Add the ``baseline`` object to existing sidecars.

    Returns
    -------
    dict
        ``project_file``, ``collaboration``, ``project_file_changed``,
        ``sidecars_found``, ``sidecars_updated``, ``updated`` (paths).

    Raises
    ------
    PermissionError
        In reviewer mode (the call writes).
    ValueError
        For an unknown ``model``.
    FileNotFoundError
        When ``root`` does not exist.

    Examples
    --------
    Switch a project to several producers (one reviewed pull request):

    >>> import tempfile
    >>> root = tempfile.mkdtemp()
    >>> res = dw_set_collaboration("multi-producer", root=root, members=["alice", "bob"])
    >>> res["collaboration"], res["project_file_changed"]
    ('multi-producer', True)
    >>> dw_collaboration(root=root, reload=True)
    'multi-producer'
    """
    if model not in _COLLAB_MODELS:
        raise ValueError(
            f"[cso_toolkit.dw_set_collaboration] Unknown collaboration model "
            f"{model!r}.\n"
            "  Fix: pass 'single-producer' or 'multi-producer'."
        )
    from ._deprecation import not_publisher
    not_publisher("dw_set_collaboration", "does not change the project's collaboration model")
    if _state._mode("dw_set_collaboration") == "reviewer":
        from .dw_warnings import _stop
        raise _stop("WRITE_NOT_ALLOWED", PermissionError,
            "[cso_toolkit.dw_set_collaboration] Reviewer mode cannot change "
            "the project's collaboration model: the call writes "
            "cso_project.yml and the provenance sidecars.\n"
            "  Fix: run it in a producer session, then open one pull request "
            "with the result for review."
        )
    root_path = Path(root or _state._get("rootFolder") or os.getcwd())
    if not root_path.is_dir():
        raise FileNotFoundError(
            f"[cso_toolkit.dw_set_collaboration] Folder not found: {root_path}\n"
            "  Fix: pass the repository root as `root`."
        )
    file = root_path / _PROJECT_FILE
    me = _current_user()
    now = _now_iso()

    # --- cso_project.yml ---
    old = _read_project(file) if file.exists() else None
    keep_members = (old or {}).get("members") if members is None else [str(m) for m in members]
    changed = (old is None or old["collaboration"] != model
               or (members is not None and old.get("members") != keep_members))
    if changed:
        if old is not None and old["collaboration"] == model and old.get("collaboration_since"):
            since = old["collaboration_since"]
        else:
            since = _dt.date.today().isoformat()
        extra = {} if old is None else {
            k: v for k, v in old.items()
            if k not in ("schema", "collaboration", "collaboration_since", "members", "file")
        }
        with open(file, "w", encoding="utf-8", newline="\n") as f:
            f.write(_project_yaml(model, since, keep_members, extra))
        _log.info("[dw_set_collaboration] wrote %s: collaboration = %s", file, model)
    else:
        _log.info("[dw_set_collaboration] %s already sets collaboration = %s; "
                  "unchanged", file, model)

    # --- baseline the existing sidecars ---
    sidecars = sorted(
        p for p in root_path.rglob("*.provenance.json")
        if ".git" not in p.relative_to(root_path).parts
    )
    updated: List[str] = []
    if baseline:
        bl = {"collaboration": model, "at": now, "by": me}
        for sc in sidecars:
            try:
                raw = sc.read_bytes()
                new = _baseline_text(raw.decode("utf-8"), bl)
            except (OSError, UnicodeDecodeError):
                new = None
            if new is None:
                continue
            tmp = sc.with_name(sc.name + ".tmp")
            try:
                tmp.write_bytes(new.encode("utf-8"))
                tmp.replace(sc)
            except OSError as exc:
                tmp.unlink(missing_ok=True)
                from .dw_warnings import _warn
                _warn(
                    "PROJECT_RECORD_NOT_UPDATED", "dw_set_collaboration",
                    f"Could not update {sc} ({exc}).",
                    why="another program holds the file, or this session may not write there.",
                    fix="close any program holding the file and run dw_set_collaboration() again (it skips "
                        "sidecars already baselined).",
                    path=str(sc),
                )
                continue
            updated.append(str(sc).replace("\\", "/"))
        _log.info("[dw_set_collaboration] baselined %d of %d provenance "
                  "sidecar(s) under %s", len(updated), len(sidecars), root_path)

    # The session now follows the new setting.
    _state.dw_collaboration_model = model
    _state.dw_project_file = str(file).replace("\\", "/")
    _session_start()

    return {
        "project_file": str(file).replace("\\", "/"),
        "collaboration": model,
        "project_file_changed": changed,
        "sidecars_found": len(sidecars),
        "sidecars_updated": len(updated),
        "updated": updated,
    }
