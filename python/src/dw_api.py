"""Uniform mode-aware wrapper around external API fetches.

Python port of ``r/R/dw_api.R``.  Companion to :mod:`cso_toolkit.dw_io`.
Pipeline scripts call :func:`dw_api_fetch` instead of ``requests.get`` /
``sdmx1.Client`` / ``wbgapi.data.DataFrame`` directly.  The wrapper:

* In a **producer** session, calls the API once and freezes the answer in
  the deposit via :func:`cso_toolkit.dw_save` (which mirrors to Z: and
  writes a ``.provenance.json`` record).
* In **every** session, reads the frozen copy, after checking that it is the
  file its record describes and that it answers this request.
* In a **reviewer** session, never calls the API: without a copy it raises
  :class:`PermissionError`.

A frozen fetch is a dated input, kept so that a result can be reproduced.
It is not a cache kept for speed.

Layout in the deposit::

    teamsRawData/_apis/<api>/<fetch_key>.<ext>
    teamsRawData/_apis/<api>/<fetch_key>.<ext>.provenance.json
    teamsRawData/_apis/<api>/_superseded/<fetch_key>__<fetch time>__<sha>.<ext>

``<ext>`` is a format R, Python and Stata share: ``.csv`` or ``.tsv`` for a
table; ``.json`` or ``.txt``, the text as the source sent it, for the rest.

A frozen fetch never expires.  Only a producer's ``overwrite=True`` replaces
one; the Database Manager decides when.  The copy it replaces is kept in
``_superseded/``, and ``fetched_at=`` reads it again.

Supported ``api`` values:

* ``"uis"`` — UNESCO UIS indicators / generic JSON endpoints
* ``"sdmx"`` — SDMX data fetch (any provider + flowRef)
* ``"sdmx_codelist"`` — SDMX codelist GET + JSON parse
* ``"wb"`` — World Bank API, as R's ``wbstats::wb_data()``
* ``"ilo"`` — ILO SDMX
* ``"unsd_sdg"`` — UNSD SDG API: POST with form-encoded seriesCodes
* ``"github_raw"`` — pinned-commit raw.githubusercontent.com fetch
* ``"http"`` — generic HTTP GET returning text
* ``"json_get"`` — generic JSON GET → parsed object
* ``"csv"`` — flat CSV at a URL (SDMX REST-CSV, Data360, ILOSTAT) →
  data frame

For any other source, pass a function that returns its data as ``fetch=``,
with a name of your own as ``api``.
"""

from __future__ import annotations

import datetime as _dt
import decimal
import hashlib
import inspect
import io
import json
import logging
import math
import numbers
import os
import re
import shutil
import tempfile
import time
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Mapping, Optional, Sequence, Tuple, Union
from urllib.parse import unquote

import numpy as np
import pandas as pd

from . import _state, dw_review
from ._deprecation import args_renamed, reviewer_no_overwrite
from .dw_io import (_age_days, _commit, _dw_remote_mirrors, _fill_z, _FrozenText, _normalize, _read_csv, _resolve_for_read,
                    _run_fetch, _save_at, _save_copies, _unlisted, _use_at, _write_csv, _write_provenance, dw_save, dw_stage, dw_use)
from .dw_project import (_collab_preflight, _current_user, _iso, _now_iso, _parse_iso, _sha256_eol_variants,
                         _sha256_file, _str1, _where)
from .dw_warnings import _quiet, _record_of, _stop, _warn

_log = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Secret redaction for provenance sidecars (Copilot finding on PR #7)
# ---------------------------------------------------------------------------

#: Substrings of a name that mark a credential; the same list as R's
#: ``.DW_REDACT_SUBSTRINGS`` (dw_api.R).
_REDACT_SUBSTRINGS = (
    "token", "auth", "password", "passwd", "secret",
    "api_key", "apikey", "client_secret", "headers", "cookie",
    "bearer", "private", "credential",
)


def _redact_hit(name: Any) -> bool:
    """Whether a name looks like a credential.

    It does when, lower-cased, it contains one of :data:`_REDACT_SUBSTRINGS`
    or ends in ``key`` or ``signature``; a hyphen counts as an underscore, and
    "author" is not "auth".  The name ``key`` alone is not one: it is an
    argument of the SDMX sources.
    """
    k = re.sub(r"author(?!i[sz])", "", str(name).lower().replace("-", "_"))
    return (k.endswith(("key", "signature")) and k != "key") or any(s in k for s in _REDACT_SUBSTRINGS)


def _redact_url(s: str) -> str:
    """A URL without the credentials in it.

    ``user:password@`` and the value of a query item that names a key, a
    signature or another credential become ``<redacted>``.  Text that is not
    a URL is returned as it is.
    """
    if not re.match(r"[A-Za-z][A-Za-z0-9+.-]*://", s):
        return s
    s = re.sub(r"^([^/]*://)[^/?#]*@", r"\1<redacted>@", s)
    base, mark, rest = s.partition("?")
    if not mark:
        return s
    query, hash_mark, tail = rest.partition("#")
    items = []
    for item in query.split("&"):
        key, eq, _ = item.partition("=")
        name = unquote(key)
        hit = eq and (_redact_hit(name) or name.lower() in ("key", "sig", "pwd"))
        items.append(f"{key}=<redacted>" if hit else item)
    return f"{base}?{'&'.join(items)}{hash_mark}{tail}"


def _redact_sensitive(d: Any) -> Any:
    """Return a copy of ``d`` with credential values replaced by ``"<redacted>"``.

    Walks dicts, lists and tuples.  The value under a key that
    :func:`_redact_hit` marks is replaced, and so is a credential inside a
    URL.
    """
    if isinstance(d, Mapping):
        return {k: "<redacted>" if _redact_hit(k) else _redact_sensitive(v) for k, v in d.items()}
    if not _is_scalar(d) and not isinstance(d, pd.DataFrame):
        return [_redact_sensitive(x) for x in d]
    if isinstance(d, str):
        return _redact_url(d)
    return d


# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------

def _dw_api_cache_path(api: str, fetch_key: str, ext: str = "csv") -> str:
    """Sandbox path of a frozen fetch."""
    root = _state._get("teamsRawData")
    if not root:
        raise ValueError(
            "[cso_toolkit.dw_api] _state.teamsRawData is not set.\n"
            "  This means the profile script (profile_<repo>.py) has not "
            "been imported, or it didn't call cso_toolkit._state.configure("
            "teamsRawData=...).\n"
            "  Fix: import the profile first, OR set the global directly:\n"
            "    from cso_toolkit import _state\n"
            "    _state.configure(teamsRawData=\"/path/to/raw\")"
        )
    return str(Path(root) / "_apis" / api / f"{fetch_key}.{ext}").replace("\\", "/")


def _dw_api_canonical_cache_path(api: str, fetch_key: str, ext: str = "csv") -> str:
    """Canonical (read-fallback) path of a frozen fetch."""
    root = _state._get("teamsRawDataCanonical")
    if not root:
        raise ValueError(
            "[cso_toolkit.dw_api] _state.teamsRawDataCanonical is not set.\n"
            "  Reviewer-mode reads fall back to this canonical root when "
            "the sandbox has no copy.\n"
            "  Fix: set _state.teamsRawDataCanonical to the read-only "
            "Teams root that holds the deposit's _apis/ folder."
        )
    return str(Path(root) / "_apis" / api / f"{fetch_key}.{ext}").replace("\\", "/")


# ---------------------------------------------------------------------------
# The network gate
# ---------------------------------------------------------------------------

def _dw_require_no_api(api_name: str, reason: str, why: str = "Reviewer mode") -> None:
    """Raise: this session may not call the API.  ``why`` is what the session
    lacks, from :func:`_live_refusal`."""
    raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
        f"[cso_toolkit.dw_api] {why} forbids live API calls.\n"
        f"  Call:   {api_name}\n"
        f"  Why: {reason}\n"
        "  Fix:\n"
        "    1. The expected workflow is that a Database Manager has "
        "already frozen the answer under teamsRawDataCanonical/_apis/. "
        "Verify the file exists at the path above.\n"
        "    2. If you ARE the producer, switch modes:\n"
        "       from cso_toolkit import _state\n"
        "       _state.configure(dw_mode=\"producer\", dw_apis_allowed=True)"
    )


def _live_refusal() -> Optional[str]:
    """Why this session may not call an API, or ``None`` when it may.

    A live call needs both: ``dw_mode`` is ``"producer"``, and
    ``dw_apis_allowed`` is ``True`` (#607).  The flag alone let a reviewer's
    session reach the network.
    """
    mode = _state._mode("dw_api")
    if mode == "reviewer":
        return "Reviewer mode"
    if mode == "publisher":
        return "Publisher mode"
    if mode is None:
        return "A session without dw_mode"
    if _state._get("dw_apis_allowed") is not True:
        return "A session where dw_apis_allowed is not True"
    return None


# ---------------------------------------------------------------------------
# What each source is asked for (#307, #607)
# ---------------------------------------------------------------------------

#: The arguments of each source that say what is asked for, with the default
#: the fetcher uses when the call leaves one out: ``None`` for none,
#: ``"<default>"`` for one worked out from today's date.  R and Stata have the
#: same table; the list is ``conformance/fetch_arguments.json``, and
#: ``conformance/tests/test_fetch_arguments.py`` compares them.
_FETCH_ARGS: Dict[str, Dict[str, Optional[str]]] = {
    "uis": {"endpoint": "indicators", "params": None},
    "sdmx": {"providerId": None, "flowRef": None, "key": None, "version": None,
             "start": None, "end": None},
    "sdmx_codelist": {"agency": None, "codelist": None, "version": "1.0"},
    "wb": {"indicator": None, "start_date": "2000", "end_date": "<default>", "country": "countries_only"},
    "ilo": {"flowRef": None, "key": None, "version": "1.0", "start": None, "end": None},
    "unsd_sdg": {"series_codes": None,
                 "endpoint": "https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV"},
    "github_raw": {"owner_repo": None, "ref": "main", "path": None},
    "http": {"url": None},
    "json_get": {"url": None},
    "csv": {"url": None},
}

#: How the request travels, not what is asked for.
_FETCH_TRANSPORT = ("timeout", "config", "headers")


def _fetch_spec(api: str, args: Mapping[str, Any]) -> Dict[str, Optional[str]]:
    """The request arguments of a source, with their defaults: the table
    above or, for a source of the caller's own (``fetch=``, #608), the names
    of its ``request``, which have no defaults."""
    if api in _FETCH_ARGS:
        return _FETCH_ARGS[api]
    return {k: None for k in args if k not in _FETCH_TRANSPORT and not _redact_hit(k)}

_Request = Dict[str, List[str]]


#: Texts that stand for something other than a value.  Any other text in
#: angle brackets is the class of an object that has no text.
_REQUEST_MARKS = ("<default>", "<none>", "<redacted>")


def _is_scalar(x: Any) -> bool:
    """One value?  A mapping, a list, an array or any other collection is not."""
    return isinstance(x, (str, bytes)) or not pd.api.types.is_list_like(x)


def _is_opaque(v: str) -> bool:
    return v not in _REQUEST_MARKS and re.fullmatch(r"<[^<>]+>", v) is not None


def _request_text(x: Any) -> str:
    """A value of a request as text.

    The rule is the same in R: text as it is, ``true`` and ``false``, numbers
    with up to 15 digits, dates in ISO 8601, and the class of anything else
    in angle brackets.
    """
    if x is None or x is pd.NA or x is pd.NaT:
        return "NA"
    if isinstance(x, (str, os.PathLike)):
        return _redact_url(os.fspath(x))
    if isinstance(x, np.ndarray):        # a single number in an array of no dimension
        x = x.item()
    if isinstance(x, np.datetime64):
        if np.isnat(x):
            return "NA"
        t = pd.Timestamp(x).to_pydatetime(warn=False)
        x = t.date() if np.datetime_data(x.dtype)[0] in ("Y", "M", "W", "D") else t
    elif isinstance(x, pd.Timestamp):
        x = x.to_pydatetime(warn=False)
    if isinstance(x, (bool, np.bool_)):
        return "true" if x else "false"
    if isinstance(x, _dt.datetime):
        return _iso(x)
    if isinstance(x, _dt.date):
        return x.isoformat()
    if isinstance(x, (numbers.Real, decimal.Decimal)):
        if math.isnan(x):
            return "NA"
        if math.isinf(x):
            return "Inf" if x > 0 else "-Inf"
        return "%.15g" % x
    return f"<{type(x).__name__}>"


def _request_flatten(x: Any, name: str) -> _Request:
    """One argument as named entries of text.

    A mapping gives one entry per key (``params.indicator``), a sequence its
    values in order under the argument's own name.  A credential, by its
    name, gives none.
    """
    if x is None:
        return {}
    if isinstance(x, Mapping):
        out: _Request = {}
        for k, v in x.items():
            if not _redact_hit(k):
                out.update(_request_flatten(v, f"{name}.{k}"))
        return out
    if _is_scalar(x):
        return {name: [_request_text(x)]}
    out = {}
    for i, el in enumerate(sorted(x, key=str) if isinstance(x, (set, frozenset)) else x, start=1):
        if _is_scalar(el):
            sub = {name: [_request_text(el)]}
        elif not isinstance(el, Mapping) and all(_is_scalar(v) for v in el):
            sub = _request_flatten(el, name)
        else:
            sub = _request_flatten(el, f"{name}.{i}")
        for k, v in sub.items():
            out.setdefault(k, []).extend(v)
    return out


def _fetch_is_text(api: str, ext: str) -> bool:
    """Is this source's copy text, kept as it was sent?"""
    return api in ("http", "json_get") or (api == "github_raw" and ext in ("json", "txt"))


def _fetch_extra(api: str, args: Mapping[str, Any]) -> Dict[str, Any]:
    """The arguments of a call that are neither part of the request nor of how
    it travels: options for the library that reads the answer."""
    known = (*_fetch_spec(api, args), *_FETCH_TRANSPORT)
    return {k: v for k, v in args.items() if k not in known and not _redact_hit(k)}


def _is_request_extra(api: str, text: bool) -> bool:
    """Are the call's other arguments part of the request?  Not for a text
    copy, whose reading options apply on every read; but what R's ``http``
    passes on to httr, such as ``query``, changes the answer."""
    return not text or api == "http"


def _fetch_request(api: str, args: Mapping[str, Any], text: bool = False,
                   lang: str = "python") -> _Request:
    """The request of a call, in the form the three languages share.

    ``text`` says the copy is text: its reading options apply on every read,
    so they are not part of the request.  ``lang`` is the language the
    arguments come from: an option of a language's own library is kept under
    ``python:<name>``.  An argument that has a default and is passed as
    ``None`` is ``"<none>"``: the fetcher then sends none.
    """
    out: _Request = {}
    for k, default in _fetch_spec(api, args).items():
        got = _request_flatten(args.get(k), k)
        if not got and default is not None:
            got = {k: ["<none>" if k in args and default != "<default>" else default]}
        out.update(got)
    if _is_request_extra(api, text):
        for k, v in _fetch_extra(api, args).items():
            out.update(_request_flatten(v, f"{lang}:{k}"))
    return {k: out[k] for k in sorted(out)}


def _request_sha256(request: _Request) -> str:
    """SHA-256 of a request: one line ``name<TAB>value`` for each value."""
    def esc(s: str) -> str:
        return s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n")
    text = "".join(f"{esc(k)}\t{esc(v)}\n" for k, values in request.items() for v in values)
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _request_fields(request: _Request) -> Dict[str, Any]:
    """The request, as the two fields of a record."""
    return {"request": {k: v[0] if len(v) == 1 else list(v) for k, v in request.items()},
            "request_sha256": _request_sha256(request)}


def _record_language(rec: Mapping[str, Any]) -> Optional[str]:
    with_ = rec.get("written_with")
    return _str1(with_.get("language")) if isinstance(with_, dict) else None


def _record_request(rec: Mapping[str, Any], api: str, text: bool = False) -> Optional[_Request]:
    """The request in a record, in the shared form; ``None`` when the record
    does not hold it.

    A record written before v0.21.0 has the arguments (``fetch_args``) and not
    the request, so the request is worked out from them.  Such a record may
    not say which language wrote it, so an option of a library cannot be told
    apart: it goes under ``?:<name>``.
    """
    meta = rec.get("metadata") if isinstance(rec.get("metadata"), dict) else {}
    if isinstance(meta.get("request"), dict):
        out = {k: [str(x) for x in (v if isinstance(v, list) else [v])]
               for k, v in meta["request"].items()}
        # Before v0.22.0 ``country`` was an option of R's library.
        if api == "wb" and "country" not in out and "r:country" in out:
            out["country"] = out.pop("r:country")
        return {k: out[k] for k in sorted(out)}
    args = meta.get("fetch_args")
    if isinstance(args, str):
        # Stata before v0.21.0: one line of text.
        m = None
        if api == "github_raw":
            m = re.fullmatch(r"owner_repo=(?P<owner_repo>.*), ref=(?P<ref>.*), path=(?P<path>.*)", args)
        elif api == "csv":
            m = re.fullmatch(r"url=(?P<url>.*)", args)
        if m is None:
            return None
        args = m.groupdict()
    if not isinstance(args, dict) or api not in _FETCH_ARGS:
        return None
    out = _fetch_request(api, args, text, lang=(_record_language(rec) or "?").lower())
    # Python before v0.22.0 also returned the World Bank's groups of countries.
    if api == "wb" and args.get("country") is None:
        out.pop("country", None)
    return out


def _join_repeats(frozen: _Request, asked: _Request) -> _Request:
    """The values of an argument that a call gave several times, in a record
    from before v0.21.0.  R's ``list(indicator = "A", indicator = "B")``
    reached it as ``indicator`` and ``indicator.1``, the names JSON made
    unique; the request has one name with its values in order.  A name that
    the call itself gives (``indicator.1``) stays apart."""
    out = dict(frozen)
    for k in frozen:
        if k not in out or k not in asked:
            continue
        i = 1
        while f"{k}.{i}" in out and f"{k}.{i}" not in asked:
            out[k] = [*out[k], *out.pop(f"{k}.{i}")]
            i += 1
    return out


def _same_values(a: Optional[List[str]], b: Optional[List[str]], old: bool) -> bool:
    """Are two values of a request the same?  Before v0.21.0 R wrote the
    numbers of a record with four decimals, so with ``old`` two numbers that
    agree so far are the same."""
    if a == b:
        return True
    if not old or not a or not b or len(a) != len(b):
        return False
    try:
        return all(x == y or abs(float(x) - float(y)) <= 5.001e-5 for x, y in zip(a, b))
    except ValueError:
        return False


def _arg_name(entry: str, known: Iterable[str]) -> str:
    """The argument an entry of a request comes from: ``params`` for
    ``params.indicator``.  A name can itself hold a dot (R's ``key.mode``), so
    the longest of the names in ``known`` that fits is taken."""
    n = re.sub(r"^[a-z?]+:", "", entry)
    fits = [k for k in known if n == k or n.startswith(f"{k}.")]
    return max(fits, key=len) if fits else n.split(".")[0]


def _read_record(path: str) -> Optional[Dict[str, Any]]:
    """The record beside a file, or ``None``; one that a read made is none."""
    return _record_of(path) or None


def _fetch_check(api: str, fetch_key: str, path: str, args: Mapping[str, Any],
                 ignore: Sequence[str] = (), text: bool = False,
                 earlier: Optional[Mapping[str, Any]] = None) -> Optional[Dict[str, Any]]:
    """Compare a call with the record of the frozen copy it reads.

    ``earlier`` is the copy ``fetched_at`` chose (:func:`_fetch_versions`):
    its record is used, whichever file holds the bytes.

    Stops when the copy is not the file its record describes, or when the
    call asks for something other than what was frozen.  Returns the record,
    or ``None`` without one.
    """
    what = f"{api}/{fetch_key}"
    rec = _read_record(path) if earlier is None else earlier["rec"]
    if rec is None:
        there = Path(f"{path if earlier is None else earlier['path']}.provenance.json").exists()
        _warn("FETCH_NO_RECORD", "dw_api_fetch",
              f"The frozen copy of {what} has no provenance record{' that can be read' if there else ''}.",
              why="nothing says who fetched it, when, or whether it has changed since.",
              fix="ask the producer to fetch it again with overwrite=True, which writes the record.",
              path=path)
        return None
    sha = (_str1(rec.get("sha256")) or "").lower()
    if sha and _sha256_file(path).lower() != sha and sha not in _sha256_eol_variants(path):
        _warn("FETCH_COPY_CHANGED", "dw_api_fetch",
              f"The frozen copy of {what} is not the file its record describes: the SHA-256 differs.",
              why="the file was edited by hand, damaged, or written only in part, so it is no longer what the source sent.",
              fix=("put the original file back, or, as the producer, fetch it again with overwrite=True."
                   if earlier is None or earlier["current"] else
                   "put the original file back; the deposit or a mirror of it can hold one."),
              path=path)

    known = _fetch_spec(api, args)
    asks = {k: v for k, v in args.items() if k in known}
    if _is_request_extra(api, text):
        asks.update(_fetch_extra(api, args))
    if not any(_request_flatten(v, k) or known.get(k) not in (None, "<default>") for k, v in asks.items()):
        return rec

    frozen = _record_request(rec, api, text)
    if frozen is None:
        _warn("FETCH_REQUEST_NOT_COMPARED", "dw_api_fetch",
              f"The record of {what} does not hold the request in a form that can be compared, so the copy is read without the check.",
              why="if this call asks for something else than what was frozen, nothing says so.",
              fix="check the record's metadata by eye; a copy fetched with v0.21.0 or later holds the request.",
              path=path)
        return rec
    asked = _fetch_request(api, args, text)
    old = "request" not in (rec.get("metadata") or {})
    if old:
        frozen = _join_repeats(frozen, asked)

    def bare(n: str) -> str:
        return n if api not in _FETCH_ARGS else re.sub(r"^[a-z?]+:", "", n)

    def base(n: str) -> str:
        return _arg_name(n, (*known, *args))

    # An option of a library is compared only with one of the same language.
    # The names of an own source's request are the caller's: all are compared.
    own = api not in _FETCH_ARGS
    skipped = [n for n in frozen if not own and re.match(r"[a-z?]+:", n) and not n.startswith("python:")]
    if not own and _record_language(rec) != "Python":
        skipped += [n for n in asked if n.startswith("python:")]
    # Before v0.21.0 R kept the values of a named vector and not the names.
    for k in () if own else known:
        parts = [n for n in asked if n.startswith(f"{k}.")]
        if k in frozen and parts:
            skipped += [k, *parts]
    # The class of an object says too little to compare, and an old record
    # can have hidden a value that is no credential ("author").
    skipped += [n for n in frozen if n in asked and n not in skipped and (
        frozen[n] == asked[n] and any(_is_opaque(v) for v in frozen[n])
        or old and "<redacted>" in frozen[n])]

    def left_out(n: str) -> bool:
        return bare(n) in ignore or base(n) in ignore

    # Before v0.23.0 a World Bank record had `country` only when the call did.
    if api == "wb" and "country" not in frozen and args.get("country") is None:
        asked.pop("country", None)
    keys = [n for n in sorted({*frozen, *asked} - set(skipped)) if not left_out(n)]
    differ = [n for n in keys if not _same_values(frozen.get(n), asked.get(n), old)]
    if differ:
        def show(v: Optional[List[str]]) -> str:
            if not v:
                return "(not given)"
            if v == ["<default>"]:
                return "(left to its default)"
            if v == ["<none>"]:
                return "(none)"
            s = ", ".join(v)
            return f"{s[:77]}..." if len(s) > 80 else s
        said = "; ".join(f"{n if own else n.removeprefix('python:')}: frozen {show(frozen.get(n))}, asked {show(asked.get(n))}"
                         for n in differ)
        _warn("FETCH_REQUEST_DIFFERS", "dw_api_fetch",
              f"The call asks {api} for something other than what is frozen under the key {fetch_key}. {said}.",
              why="the copy answers the request it was made with, so reading it here would give the wrong data without a word.",
              fix="give the new request a new fetch_key; or, as the producer, replace the copy with overwrite=True. "
                  "An argument that is meant to change from run to run can be left out of the check: "
                  f'ignore_args="{base(differ[0])}".',
              path=path)
    rest = [n for n in dict.fromkeys(skipped) if not left_out(n)]
    if rest:
        names = ", ".join(dict.fromkeys(bare(n) for n in rest))
        _warn("FETCH_REQUEST_NOT_COMPARED", "dw_api_fetch",
              f"Part of the request of {what} was not compared with this call: {names}.",
              why="an object that has no text cannot be compared; nor can an option in a record that another language, or a version before v0.21.0, wrote.",
              fix="check them by eye in the record's metadata; ignore_args leaves them out of the check, and this message with them.",
              path=path)
    return rec


# ---------------------------------------------------------------------------
# The copy on disk
# ---------------------------------------------------------------------------

#: A copy in one of these was readable in one language only (before v0.21.0).
_CLOSED_EXTS = ("rds", "rdata", "rda", "pkl", "pickle")


def _ext_of(path: Any) -> str:
    return Path(str(path)).suffix.lower().lstrip(".")


def _fetch_exts(api: str, args: Mapping[str, Any]) -> Tuple[str, ...]:
    """The extensions a source's copy can have, the first being the usual one.

    ``github_raw`` goes by the file asked for; a call that does not name it
    can find any of the four.
    """
    if api == "github_raw":
        if args.get("path") is None:
            return ("csv", "tsv", "json", "txt")
        ext = _ext_of(args["path"])
        return (ext if ext in ("csv", "tsv", "json") else "txt",)
    return ({"http": "txt", "json_get": "json"}.get(api, "csv"),)


def _fetch_ext(api: str, ext: Optional[str], args: Mapping[str, Any]) -> Tuple[str, ...]:
    """Check ``ext``, or work it out."""
    usual = _fetch_exts(api, args)
    if ext is None:
        return usual
    ext = ext.lower().removeprefix(".")
    if ext in _CLOSED_EXTS:
        raise ValueError(
            f'[cso_toolkit.dw_api_fetch] ext = "{ext}" is not used for a frozen fetch.\n'
            "  Why: only one language can read it, and a frozen fetch is for R, Python and Stata alike.\n"
            f"  Fix: drop ext; {api} is kept as .{', .'.join(usual)}.")
    if ext not in usual and (_fetch_is_text(api, ext) or all(_fetch_is_text(api, e) for e in usual)):
        raise ValueError(
            f'[cso_toolkit.dw_api_fetch] ext = "{ext}": what this call asks {api} for is kept as '
            f".{', .'.join(usual)}.\n  Fix: drop ext.")
    return (ext,)


def _json_loads(text: str, **kwargs: Any) -> Any:
    return json.loads(text.removeprefix("\ufeff"), **kwargs)


def _fetch_parse(text: str, api: str, ext: str, extra: Mapping[str, Any]) -> Any:
    """What a text copy gives: a string, the parsed JSON, or the lines."""
    if api == "http":
        return text
    if ext == "json":
        return _json_loads(text, **extra)
    lines = text.split("\n")
    if lines[-1] == "":
        lines.pop()
    return [s.removesuffix("\r") for s in lines]


def _fetch_at(path: str) -> Optional[Dict[str, Any]]:
    """The three places of a frozen copy, for a producer of a project that sets
    ``places``: :func:`cso_toolkit.dw_project._where`'s answer, or ``None``."""
    return _where(path, fn="dw_api_fetch") if _state._mode("dw_api_fetch") == "producer" else None


def _fetch_here(path: str) -> str:
    """The file to read for a frozen copy.

    With ``places``, by the rule of :func:`dw_use`: the repository's, after the
    deposit's was brought there when it is newer.  Else the path as it is.
    """
    at = _use_at(path)
    return path if at is None else str(at["path"])


def _fetch_read(path: str, api: str, args: Mapping[str, Any]) -> Any:
    """Read a frozen copy.  ``path`` is as :func:`dw_use` takes it: a
    reviewer's session reads the deposit's copy."""
    ext = _ext_of(path)
    if not _fetch_is_text(api, ext):
        with _unlisted():
            return dw_use(path)
    if _state._get("dw_autostage") and _state._mode("dw_api_fetch") == "reviewer":
        path = dw_stage(path)
    else:
        path = _resolve_for_read(path, fallback_canonical=True)
    if _state._mode("dw_api_fetch") == "reviewer":
        dw_review._reads_note(path, _fill_z("dw_api_fetch"))
    return _fetch_parse(Path(path).read_bytes().decode("utf-8"), api, ext, _fetch_extra(api, args))


def _fetch_resolved(path: str) -> str:
    """The file a session would read, without the warnings of reading it."""
    with _quiet():
        return _resolve_for_read(path, fallback_canonical=True)


def _fetch_there(path: str) -> Optional[str]:
    """The file of a frozen copy: at its path or, with ``places``, in the
    repository, on Teams or on Z:.  ``None`` when no place has it."""
    if Path(path).exists():
        return path
    at = _fetch_at(path)
    return next((str(at[k]) for k in ("repo", "teams", "z") if at[k] is not None and Path(at[k]).exists()), None) if at else None


def _fetch_find(api: str, fetch_key: str, exts: Iterable[str]) -> Optional[str]:
    """Find the frozen copy: the sandbox first, then the deposit."""
    for place in (_dw_api_cache_path, _dw_api_canonical_cache_path):
        here = [p for p in (place(api, fetch_key, e) for e in exts) if _fetch_there(p) is not None]
        if len(here) > 1:
            raise ValueError(
                f"[cso_toolkit.dw_api_fetch] {api}/{fetch_key} has more than one frozen copy: "
                f"{', '.join(Path(p).name for p in here)}.\n"
                f'  Fix: say which, with ext="{_ext_of(here[0])}".')
        if here:
            return here[0]
    return None


def _same_content(a: Any, b: Any) -> bool:
    """Do two results hold the same content?  Tables by name and value,
    whatever the type of the column; anything else with ``==``."""
    if not isinstance(a, pd.DataFrame) or not isinstance(b, pd.DataFrame):
        return type(a) is type(b) and a == b
    if list(a.columns) != list(b.columns) or len(a) != len(b):
        return False
    if not a.index.equals(pd.RangeIndex(len(a))):   # a file does not keep it
        return False
    for i in range(a.shape[1]):
        x, y = a.iloc[:, i], b.iloc[:, i]
        if pd.api.types.is_numeric_dtype(x) and pd.api.types.is_numeric_dtype(y):
            u, v = (s.to_numpy(dtype=float, na_value=np.nan) for s in (x, y))
            if not np.allclose(u, v, rtol=1e-12, atol=0, equal_nan=True):
                return False
        elif [_cell_text(v) for v in x] != [_cell_text(v) for v in y]:
            return False
    return True


def _cell_text(v: Any) -> str:
    return "" if _is_scalar(v) and pd.isna(v) else str(v)


def _fetch_old(old: str, api: str, fetch_key: str, exts: Tuple[str, ...],
               args: Mapping[str, Any], ignore: Sequence[str], convert: bool = True, fn: str = "dw_api_fetch") -> Any:
    """Read a copy from before v0.21.0, and convert it in a producer's session.

    The ``.pkl`` is read.  A producer's session also writes it in the open
    format of its source, in the producer's own folder and in no mirror, with
    the original fetch time and request in the record.  The old file is kept.
    If the new file does not read back the same, it is removed, and the old
    one goes on being read.  ``convert=False`` writes nothing, for
    :func:`dw_use_fetch`.
    """
    old = _fetch_here(old)
    path = _fetch_resolved(old)
    old_text = len(exts) == 1 and _fetch_is_text(api, exts[0])
    rec = _fetch_check(api, fetch_key, path, args, ignore=ignore, text=old_text)
    _fetch_note(api, fetch_key, path, rec, fn=fn)
    with _unlisted():
        x = dw_use(old)
    what = f"The frozen copy of {api}/{fetch_key} is a .pkl, the format used before v0.21.0"
    if not convert or _state._mode("dw_api_fetch") != "producer":
        _warn("FETCH_OLD_FORMAT", fn, f"{what}; it is read as it is.",
              why="only Python can read it.",
              fix="ask the producer to call dw_api_fetch() for it once in Python, which writes the copy in an open format.",
              path=path)
        return x

    # github_raw without a path: the format follows from what the .pkl holds.
    if len(exts) == 1:
        ext = exts[0]
    elif isinstance(x, pd.DataFrame):
        ext = "csv"
    else:
        ext = "txt" if isinstance(x, list) and all(isinstance(s, str) for s in x) else "json"
    new = _dw_api_cache_path(api, fetch_key, ext)
    tmp = f"{new}.tmp"
    back = at = None
    try:
        if _fetch_at(new) is not None:
            at = _save_at(new)
            assert at is not None
            new = at["path"]
            tmp = f"{new}.tmp"
        out: Any
        if isinstance(x, pd.DataFrame) and not _fetch_is_text(api, ext):
            out = x
        elif ext == "json":
            out = _FrozenText(json.dumps(x, ensure_ascii=False, allow_nan=False))
        else:
            out = _FrozenText(x if api == "http" else "".join(f"{s}\n" for s in x))
        rec_ = rec or {}
        meta = dict(rec_["metadata"]) if isinstance(rec_.get("metadata"), dict) else {}
        if "cache_key" in meta:
            meta["fetch_key"] = meta.pop("cache_key")
        if _str1(meta.get("fetched_at")) is None:
            meta["fetched_at"] = _str1(rec_.get("written_at"))
        # A record from before v0.21.0 can hold a credential inside a URL.
        if "fetch_args" in meta:
            meta["fetch_args"] = _redact_sensitive(meta["fetch_args"])
        request = _record_request(rec_, api, _fetch_is_text(api, ext)) if rec else None
        if request and "request" not in meta and not any(":" in k for k in request):
            meta.update(_request_fields(request))
        meta["converted_from"] = {"file": Path(path).name, "sha256": _sha256_file(path),
                                  "user": _str1(rec_.get("user")), "written_at": _str1(rec_.get("written_at"))}
        meta["converted_at"] = _now_iso()
        Path(new).parent.mkdir(parents=True, exist_ok=True)
        if isinstance(out, _FrozenText):
            out.write(tmp)
        else:
            _write_csv(out, tmp, sep="\t" if ext == "tsv" else ",")
        _commit(tmp, new, record=lambda: _write_provenance(new, out, fmt=ext, vintage=None, metadata=meta,
                                                           isid=None, file=tmp, at=at))
        back = _fetch_read(new, api, args)
        why_not = None if _same_content(x, back) else "the new file does not read back the same as the old one"
        if why_not is None and at is not None:
            _save_copies(at)
    except Exception as exc:  # whatever stops the conversion, the old copy is read
        why_not = f"{type(exc).__name__}: {exc}"
    if why_not is None:
        _warn("FETCH_OLD_FORMAT", "dw_api_fetch",
              f"{what}; it is now also kept as {Path(new).name}, with its original fetch time.",
              why="only Python can read a .pkl. The old file is kept.",
              fix="nothing in this session; deposit the new file and its record beside the old one, for the reviewers."
              if at is None else "nothing.",
              path=new)
        return back
    for p in (new, tmp, f"{new}.provenance.json"):
        Path(p).unlink(missing_ok=True)
    _warn("FETCH_OLD_FORMAT", "dw_api_fetch",
          f"{what}, and could not be converted ({why_not}); it is read as it is.",
          why="only Python can read it.",
          fix="go on using it in Python; or fetch the data again with overwrite=True, which brings today's data.",
          path=path)
    return x


# ---------------------------------------------------------------------------
# Earlier copies: an overwrite keeps the copy it replaces (#601)
# ---------------------------------------------------------------------------

#: The folder beside the frozen copies that holds the ones they replaced. The
#: toolkit never deletes from it.
_KEPT_DIR = "_superseded"
_KEPT_RE = re.compile(r"(.+)__(\d{8}T\d{6}Z)__([0-9a-f]{8})\.([A-Za-z0-9]+)")


def _record_time(rec: Optional[Mapping[str, Any]]) -> Optional[str]:
    """When the copy of a record was fetched."""
    meta = (rec or {}).get("metadata")
    return (_str1(meta.get("fetched_at")) if isinstance(meta, dict) else None) or _str1((rec or {}).get("written_at"))


def _fetch_stamp(rec: Optional[Mapping[str, Any]], path: str) -> str:
    """The fetch time as ``20261229T053100Z``: from the record, and without
    one, from the time of the file."""
    digits = re.sub(r"\D", "", _record_time(rec) or "")
    if len(digits) < 14:
        digits = _dt.datetime.fromtimestamp(Path(path).stat().st_mtime, _dt.timezone.utc).strftime("%Y%m%d%H%M%S")
    return f"{digits[:8]}T{digits[8:14]}Z"


def _fetch_places(path: str, canonical: str) -> List[str]:
    """Every place an overwrite writes to that has a copy now, the deposit's
    first."""
    mirrors = _dw_remote_mirrors(path)
    here = (_fetch_at(path) or {}).get("repo")
    places = {_normalize(p): None for p in (canonical, path, mirrors["teams"], mirrors["z"], here) if p}
    return [p for p in places if Path(p).exists()]


def _keep_failed(path: str, exc: Exception) -> OSError:
    return OSError(
        f"[cso_toolkit.dw_api_fetch] The copy that overwrite would replace could not be kept: {path}\n"
        f"  Underlying error: {exc}\n"
        "  Why: an overwrite never drops the data a result was made from, so nothing was replaced.\n"
        f"  Fix: check that you can write to the {_KEPT_DIR} folder beside it, and run the call again.")


def _keep_folder(path: str, fail: Any = _keep_failed) -> None:
    """Make the folder of the kept copies, before the API is called.

    ``fail`` makes the error to raise, from the path and the cause."""
    try:
        (Path(path).parent / _KEPT_DIR).mkdir(exist_ok=True)
    except OSError as exc:
        raise fail(path, exc) from exc


def _keep_copy(path: str, ext: Optional[str] = None, fail: Any = _keep_failed) -> Dict[str, Any]:
    """Copy a frozen copy or a download, and its record, to ``_superseded/``.

    A copy, not a move: until the new file takes its place, the current one is
    where it was.  The name carries the fetch time and the start of the
    SHA-256, so keeping the same copy twice changes nothing.  ``ext`` is the
    end of the file's name, which stays at the end.
    """
    try:
        rec = _read_record(path)
        sha = _sha256_file(path).lower()
        # The file's own name: a key with a slash in it is a folder and a name.
        end = f".{ext}" if ext else Path(path).suffix
        stem = Path(path).name[:-len(end)] if end else Path(path).name
        name = f"{stem}__{_fetch_stamp(rec, path)}__{sha[:8]}{end}"
        dest = Path(path).parent / _KEPT_DIR / name
        made = not (dest.exists() and _sha256_file(str(dest)).lower() == sha)
        for src, to in ((f"{path}.provenance.json", f"{dest}.provenance.json"), (path, str(dest))):
            if not Path(src).exists() or (Path(to).exists() and not made):
                continue
            shutil.copy2(src, f"{to}.tmp")
            os.replace(f"{to}.tmp", to)
        if _sha256_file(str(dest)).lower() != sha:
            raise OSError(f"{dest} is not the same as the original")
    except OSError as exc:
        raise fail(path, exc) from exc
    return {"path": path, "kept": str(dest), "made": made, "sha256": sha,
            "user": _str1((rec or {}).get("user")), "fetched_at": _record_time(rec)}


def _same_answer(kept: Iterable[Mapping[str, Any]]) -> None:
    """Drop the second copy when the new answer has the same bytes.  Its
    record stays, so every fetch is on file; without a record, the copy
    itself does."""
    for k in kept:
        if k["made"] and Path(f"{k['kept']}.provenance.json").exists() and Path(k["path"]).exists() and _sha256_file(k["path"]).lower() == k["sha256"]:
            Path(k["kept"]).unlink(missing_ok=True)


def _fetch_versions(folder: Path, stem: Optional[str] = None) -> List[Dict[str, Any]]:
    """The copies in one source's folder, current and earlier; with ``stem``,
    those of that file name without its extension.  ``path`` is
    where the file is or, for a fetch that brought the same bytes as the next
    one, where it would be: only its record was kept, and ``there`` is False.
    """
    out = []
    for sub, current in ((folder, True), (folder / _KEPT_DIR, False)):
        if not sub.is_dir():
            continue
        names = {p.name.removesuffix(".provenance.json") for p in sub.iterdir()
                 if p.is_file() and not p.name.startswith(".") and not p.name.endswith(".tmp")}
        for name in sorted(names):
            path = sub / name
            m = _KEPT_RE.fullmatch(name)
            key = path.stem if current else (m.group(1) if m else None)
            there = path.exists()
            if key is None or (
                    stem is not None and os.path.normcase(key) != os.path.normcase(stem)) or (current and not there):
                continue
            rec = _read_record(str(path))
            out.append({"path": str(path).replace("\\", "/"), "fetch_key": key, "ext": path.suffix.lstrip("."),
                        "current": current, "there": there, "rec": rec,
                        "stamp": m.group(2) if m and not current else _fetch_stamp(rec, str(path)),
                        "fetched_at": _record_time(rec), "user": _str1((rec or {}).get("user")),
                        "sha256": (_str1((rec or {}).get("sha256")) or "").lower()})
    return out


def _fetched_at_parts(x: Any) -> Tuple[str, str]:
    """A fetch time as digits, the start of a stamp (``2026-12-29`` gives
    ``20261229``), and the start of a SHA-256 when one follows it.  Times are
    UTC."""
    asked = x
    if isinstance(x, _dt.datetime):
        if x.tzinfo is not None:
            x = x.astimezone(_dt.timezone.utc)
        x = x.strftime("%Y-%m-%dT%H:%M:%SZ")
    elif isinstance(x, _dt.date):
        x = x.isoformat()
    m = re.fullmatch(r"(\d{4}-?\d\d-?\d\d(?:[T ]\d\d(?::?\d\d(?::?\d\d)?)?)?)(?:Z|\+00:?00)?(?:__([0-9a-f]{4,64}))?",
                     x) if isinstance(x, str) else None
    if m is None:
        raise ValueError(
            f"[cso_toolkit.dw_api_fetch] fetched_at = {asked!r} is not a fetch time.\n"
            '  Fix: write it as in the record, such as "2026-12-29T05:31:00Z", or its start, such as "2026-12-29". '
            "Times are UTC.")
    return re.sub(r"\D", "", m.group(1)), m.group(2) or ""


def _version_sha(v: Mapping[str, Any]) -> str:
    """The SHA-256 that tells a copy from another of the same second: the one
    its record gives (the old file's, for a converted copy), else the file's."""
    meta = (v["rec"] or {}).get("metadata")
    old = meta.get("converted_from") if isinstance(meta, dict) else None
    sha = _str1(old.get("sha256")) if isinstance(old, dict) else None
    return (sha or v["sha256"] or (_sha256_file(v["path"]) if v["there"] else "")).lower()


def _version_intact(v: Mapping[str, Any]) -> bool:
    """Is the file there, and the one its record describes?"""
    return v["there"] and (not v["sha256"] or _sha256_file(v["path"]).lower() == v["sha256"]
                           or v["sha256"] in _sha256_eol_variants(v["path"]))


def _fetch_all_versions(api: str, fetch_key: str) -> List[Dict[str, Any]]:
    """The copies of one key that a session reads: the sandbox's and the
    deposit's or, for a reviewer, the deposit's alone when it has any."""
    def at(p: str) -> List[Dict[str, Any]]:
        return _fetch_versions(Path(p).parent, Path(p).stem)

    here, deposit = _dw_api_cache_path(api, fetch_key), _dw_api_canonical_cache_path(api, fetch_key)
    repo = (_fetch_at(here) or {}).get("repo")
    one = _normalize(here) == _normalize(deposit)
    if one and repo is None:
        return at(here)
    theirs = at(deposit)
    if _state._reads_deposit("dw_api_fetch") and theirs:
        return theirs
    every = (at(repo) if repo is not None else []) + ([] if one else at(here)) + theirs
    # A staged file has no record, and its time is not a fetch time: it counts
    # only when no copy with a record has the same bytes.
    known = {v["sha256"] for v in every if v["sha256"]}
    return [v for v in every if v["rec"] or not v["there"] or _sha256_file(v["path"]).lower() not in known]


def _fetch_earlier(api: str, fetch_key: str, fetched_at: Any, args: Mapping[str, Any],
                   ignore: Sequence[str], ext: Optional[str] = None, fn: str = "dw_api_fetch") -> Any:
    """Read the copy of a given fetch time, the current one or an earlier one.
    Never calls the API."""
    digits, part = _fetched_at_parts(fetched_at)
    every = [v for v in _fetch_all_versions(api, fetch_key) if ext is None or v["ext"].lower() == ext]
    for v in every:
        v["id"] = _version_sha(v)
    found = [v for v in every if re.sub(r"\D", "", v["stamp"]).startswith(digits) and v["id"].startswith(part)]
    which = {(v["stamp"], v["id"]) for v in found}
    if len(which) != 1:
        have: Dict[Tuple[str, str], Dict[str, Any]] = {}
        for v in every:
            old = have.setdefault((v["stamp"], v["id"]), dict(v))
            old["current"] = old["current"] or v["current"]
        times = [s for s, _ in have]
        listed = "".join(
            f"\n    {s[:4]}-{s[4:6]}-{s[6:11]}:{s[11:13]}:{s[13:]}" + (f"__{i[:8]}" if times.count(s) > 1 else "")
            + (f" by {v['user']}" if v["user"] else "") + (" (current)" if v["current"] else "")
            for (s, i), v in sorted(have.items()))
        what = "more than one frozen copy" if which else "no frozen copy"
        raise (ValueError if which else FileNotFoundError)(
            f"[cso_toolkit.dw_api_fetch] {api}/{fetch_key} has {what} fetched at {fetched_at}.\n"
            + (f"  Copies:{listed}\n  Fix: pass one of these times as fetched_at, as it is written here."
               if every else "  There is no copy under this key.\n  Fix: check api and fetch_key."))
    # The same fetch can be in two places, in an old format beside the open
    # one, or damaged in one of them: the first good file is read.
    v = min(found, key=lambda v: (not _version_intact(v), not v["there"], v["ext"] in ("pkl", "rds")))
    path = v["path"]
    if not v["there"]:
        # A fetch that brought the same bytes as another: read that one's file.
        same = [w for w in every if v["sha256"] and w["sha256"] == v["sha256"] and _version_intact(w)]
        if not same:
            raise _stop("FILE_NOT_FOUND", FileNotFoundError,
                f"[cso_toolkit.dw_api_fetch] The copy of {api}/{fetch_key} fetched at {fetched_at} is not on file, "
                f"only its record: {path}.provenance.json\n"
                "  Fix: ask who keeps the deposit whether a file was removed from it.", path=path)
        path = same[0]["path"]
    if _ext_of(path) == "rds":
        raise _stop("FORMAT_NOT_SUPPORTED", ValueError,
            f"[cso_toolkit.dw_api_fetch] That copy of {api}/{fetch_key} is an .rds, the format R used before "
            f"v0.21.0, and Python cannot read it.\n  File: {path}\n  Fix: read it in R.", path=path)
    _log.info("[dw_api/%s/%s] the copy fetched at %s: %s", api, fetch_key, v["fetched_at"] or v["stamp"], path)
    exts = _fetch_exts(api, args)
    old_format = _ext_of(path) == "pkl"
    text = _fetch_is_text(api, exts[0] if old_format and len(exts) == 1 else _ext_of(path))
    # The file the session reads for that path, against the chosen record.
    _fetch_check(api, fetch_key, _fetch_resolved(path), args, ignore, text, earlier=v)
    _fetch_deposited(api, fetch_key, _fetch_resolved(path), earlier=True)
    _fetch_note(api, fetch_key, _fetch_resolved(path), v["rec"], earlier=True, fn=fn)
    if not old_format:
        return _fetch_read(path, api, args)
    with _unlisted():
        return dw_use(path)


def _fetch_deposited(api: str, fetch_key: str, path: str, earlier: bool = False) -> None:
    """Say when the copy read is not in the deposit (#607).

    A mirror write that failed, or a new file nobody deposited, leaves a
    session computing from data that a reviewer does not get.  Nothing is said
    when the copy came from the deposit, or when the two raw data folders are
    one.  ``earlier``: ``fetched_at`` chose the copy, and any of the deposit's
    will do.
    """
    here = Path(_dw_api_cache_path(api, fetch_key)).parent
    deposit = Path(_dw_api_canonical_cache_path(api, fetch_key, _ext_of(path)))
    folder = Path(path).parent
    if folder.name == _KEPT_DIR:
        folder = folder.parent
    if _normalize(str(here)) == _normalize(str(deposit.parent)) or _normalize(str(folder)) != _normalize(str(here)):
        return
    theirs = [v for v in _fetch_versions(deposit.parent, deposit.stem) if v["there"] and (earlier or v["current"])]
    mine = {_sha256_file(path).lower(), *_sha256_eol_variants(path)}
    size = os.path.getsize(path)
    # The deposit can be on a slow network drive: its file is read only when
    # its record and its size do not settle it.
    if any((v["sha256"] in mine and os.path.getsize(v["path"]) == size) or _sha256_file(v["path"]).lower() in mine
           for v in theirs):
        return
    other = theirs[0] if theirs and not earlier else None
    what, fix = "the deposit does not have it", "."
    if other is not None:
        what = ("the deposit's is another one" + (f", fetched at {other['fetched_at']}" if other["fetched_at"] else "")
                + (f" by {other['user']}" if other["user"] else ""))
        fix = (", with the folder _superseded; or, if the deposit's copy is the right one, delete the one in "
               "your raw data folder.")
    _warn("FETCH_NOT_DEPOSITED", "dw_api_fetch",
          f"The copy of {api}/{fetch_key} read here is not in the deposit: {what}.",
          why="a reviewer reads the deposit, so nobody else can get this result from the same data.",
          fix=f"put the file and its record in {deposit.parent.as_posix()}{fix}",
          path=str(path))


# ---------------------------------------------------------------------------
# How old a frozen fetch is (#603)
# ---------------------------------------------------------------------------
# A frozen fetch never expires.  What the toolkit does is say how old it is: in
# dw_api_inventory(), in the list of the copies a run read, and, when the
# project sets a limit for a source, with a warning.  dw_publish() makes the
# same two checks on the copies behind a file, and stops a publisher unless the
# call accepts them by name.  The same in R (dw_api.R) and Stata
# (_dw_fetch_age.ado); parity cases fetch_age and publish_fetch_age.

def _bad_setting(fn: str, name: str, x: Any, fix: str) -> ValueError:
    return ValueError(f"[cso_toolkit.{fn}] The setting {name} is not a number of days: {x}.\n  Fix: {fix}")


def _is_days(x: Any) -> bool:
    return isinstance(x, numbers.Real) and not isinstance(x, (bool, np.bool_)) and not math.isnan(x) and x >= 0


def _fetch_max_age(api: str, fn: str) -> Optional[float]:
    """The project's limit for the age of a source's copies, in days
    (``dw_fetch_max_age``), or ``None`` when it sets none for this source."""
    x = _state._get("dw_fetch_max_age")
    if x is None or (isinstance(x, Mapping) and not x):
        return None
    if not all(map(_is_days, x.values() if isinstance(x, Mapping) else [x])):
        raise _bad_setting(fn, "dw_fetch_max_age", x, 'give days for each source by name, such as '
                           'dw_fetch_max_age={"uis": 365, "wb": 180}, or one number for all.')
    return x.get(api) if isinstance(x, Mapping) else x


def _fetch_max_spread(fn: str) -> float:
    """How many days apart the copies of one source may be fetched
    (``dw_fetch_max_spread``); 90 without the setting."""
    x = _state._get("dw_fetch_max_spread")
    if x is None:
        return 90
    if not _is_days(x):
        raise _bad_setting(fn, "dw_fetch_max_spread", x, "give one number of days, such as dw_fetch_max_spread=90.")
    return x


def _fetch_spread(fetches: Iterable[Mapping[str, Any]]) -> Optional[Tuple[int, str]]:
    """The days between the copies of one source that were fetched furthest
    apart, and which they are; ``None`` with fewer than two known times."""
    at = [(t, f["fetch_key"]) for f in fetches for t in [_parse_iso(f.get("fetched_at"))] if t is not None]
    if len(at) < 2:
        return None
    a, b = min(at, key=lambda x: x[0]), max(at, key=lambda x: x[0])
    days = (b[0] - a[0]).days
    return days, ", ".join(f"{k} on {t.astimezone(_dt.timezone.utc).strftime('%Y-%m-%d')}" for t, k in (a, b))


def _fetch_note(api: str, fetch_key: str, path: Any, rec: Optional[Mapping[str, Any]], earlier: bool = False,
                status: str = "frozen", fn: str = "dw_api_fetch") -> None:
    """Say how old the copy is that was just read, and list it for the run.

    ``FETCH_OLD`` when it is older than the project's limit for its source.
    Inside a run that keeps records the copy is added to ``fetches.jsonl``,
    and ``FETCH_DATES_MIXED`` says when the source's copies in that file
    were fetched far apart.  A copy that ``fetched_at`` chose is listed and not
    warned about: the call asked for that one.
    """
    at = _record_time(rec)
    age = _age_days(at)
    limit = _fetch_max_age(api, "dw_api_fetch")
    spread = _fetch_max_spread("dw_api_fetch")
    if not earlier and age is not None and limit is not None and age > limit:
        _warn("FETCH_OLD", "dw_api_fetch",
              f"The frozen copy of {api}/{fetch_key} is {age} days old, and the project's limit for {api} is {limit:.15g}.",
              why="a frozen fetch never expires, so nothing else says that the source may have moved on.",
              fix="nothing, if this is the data the result should be made from; or, as the producer, fetch it again "
                  "with overwrite=True.",
              path=str(path))
    listed = _run_fetch(fn, path, status, api, fetch_key, rec=rec, chosen=earlier)
    if listed is None or listed["seen"] or earlier:
        return
    mine = listed["mine"]
    same = [x for x in listed["before"] if x.get("api") == api and x.get("chosen") is not True]
    was, now = _fetch_spread(same), _fetch_spread([*same, mine])
    if now is not None and now[0] > spread and (was is None or was[0] <= spread):
        _warn("FETCH_DATES_MIXED", "dw_api_fetch",
              f"The copies of {api} this run has read were fetched {now[0]} days apart: {now[1]}.",
              why="a source changes between two fetches, so the copies may not agree with each other.",
              fix="check whether the source had a release in between; if it did, the producer fetches the older ones "
                  "again with overwrite=True.")


def _fetch_behind(rec: Optional[Mapping[str, Any]]) -> Tuple[str, List[Dict[str, Any]]]:
    """The frozen fetches among the inputs that a file's record names.

    An input is a frozen fetch when the deposit's ``_apis/`` has a copy of that
    file name with the same SHA-256: the current one or one an overwrite
    replaced, in a source's folder or, for a key with a slash in it, in a
    folder below it.  An input whose path says ``_apis/`` and that the deposit
    does not have is listed too, with no time.

    Gives a state and one entry per fetch (``api``, ``fetch_key``,
    ``fetched_at``, ``age_days``).  The state is ``"no inputs"``,
    ``"checked"``, ``"unknown"`` (the project has no raw data folder in the
    deposit) or ``"unreachable"`` (it has one, or an input is a fetch, and the
    folder is not there).
    """
    meta = (rec or {}).get("metadata")
    named = meta.get("inputs") if isinstance(meta, dict) else None
    if not isinstance(named, list) or not named:
        return "no inputs", []
    inputs = [(str(_str1(i["file"])).replace("\\", "/"), (_str1(i.get("sha256")) or "").lower())
              for i in named if isinstance(i, dict) and _str1(i.get("file"))]
    is_fetch = re.compile(r"(?:^|.*/)_apis/([^/]+/.+)", re.DOTALL)
    root = _str1(_state._get("teamsRawDataCanonical"))
    base = Path(root) / "_apis" if root else None
    if base is None or not base.is_dir():
        if any(is_fetch.fullmatch(f) for f, _ in inputs) or (root and not Path(root).is_dir()):
            return "unreachable", []
        return "checked" if root else "unknown", []
    folders = []
    for here, subs, _ in os.walk(base):
        subs[:] = [d for d in subs if not d.startswith(".") and d != _KEPT_DIR]
        folders += [os.path.relpath(os.path.join(here, d), base).replace("\\", "/") for d in subs]

    out: List[Dict[str, Any]] = []

    def add(folder: str, key: str, at: Optional[str]) -> None:
        api, *rest = folder.split("/")
        one = {"api": api, "fetch_key": "/".join([*rest, key]), "fetched_at": at, "age_days": _age_days(at)}
        if one not in out:
            out.append(one)

    for file, sha in inputs:
        name = file.rsplit("/", 1)[-1]
        m = _KEPT_RE.fullmatch(name)
        stem = m.group(1) if m else Path(name).stem
        there = False
        for a in sorted(folders) if sha else ():
            hit = [v for v in _fetch_versions(base / a, stem)
                   if (v["sha256"] or (v["there"] and _sha256_file(v["path"]).lower())) == sha]
            if hit:
                there = True
                # The same bytes can have been fetched more than once: the last time counts.
                x = max(hit, key=lambda v: v["stamp"])
                add(a, x["fetch_key"], x["fetched_at"])
        fetch = is_fetch.fullmatch(file)
        if fetch and not there:
            add(fetch.group(1).rsplit("/", 1)[0].removesuffix(f"/{_KEPT_DIR}"), stem, None)
    return "checked", out


# ---------------------------------------------------------------------------
# A source of the caller's own (#608)
# ---------------------------------------------------------------------------

def _own_source(api: Any, fetch: Any, request: Any, given: Iterable[str]) -> Dict[str, Any]:
    """Check ``fetch`` and ``request``, and give the request as arguments."""
    at = "[cso_toolkit.dw_api_fetch] "
    if not isinstance(api, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]*", api):
        raise ValueError(
            f"{at}api names your source, and the folder of its copies: letters, digits, - and _, with a letter first.\n"
            '  Fix: give it a short name, such as api="my_source".')
    if api.lower() in _FETCH_ARGS:  # Windows does not look at the letter case of a folder
        api = api.lower()
        raise ValueError(
            f"{at}{api} is a source the toolkit fetches itself, so fetch and request do not go with it.\n"
            f"  Why: a copy under {api} must be what that source sent.\n"
            "  Fix: give your source another name as api, or drop fetch and request.")
    if fetch is not None and not callable(fetch):
        raise TypeError(
            f"{at}fetch must be a function without arguments that returns the data.\n"
            "  Fix: fetch=lambda: my_download(year=2025).")
    given = list(given)
    if given:
        raise TypeError(
            f"{at}Not an argument of a source of your own: {', '.join(given)}.\n"
            "  Why: what the call asks for goes in request, and fetch is called without arguments.\n"
            f'  Fix: request={{"{given[0]}": ...}}.')
    if request is None:
        return {}
    if not isinstance(request, Mapping) or any(not isinstance(k, str) or not k for k in request):
        raise TypeError(
            f"{at}request must be a mapping in which every entry has a name.\n"
            '  Fix: request={"year": 2025}.')
    return _redact_query(dict(request))


def _redact_query(x: Any) -> Any:
    """A request without the credentials in its texts.

    A text such as ``"year=2025&api_key=..."`` is read as the query of a URL,
    and a pair such as ``("api_key", ...)`` as a name and its value.  A value
    whose own name is a credential is left out later, as in any request.
    """
    if isinstance(x, Mapping):
        return {k: _redact_query(v) for k, v in x.items()}
    if isinstance(x, tuple) and len(x) == 2 and isinstance(x[0], str) and _redact_hit(x[0]):
        return x[0], "<redacted>"
    if isinstance(x, (list, tuple)):
        return type(x)(_redact_query(v) for v in x) if type(x) in (list, tuple) else x
    if isinstance(x, str) and "=" in x and not re.match(r"[A-Za-z][A-Za-z0-9+.-]*://", x):
        mark = "" if x.startswith("?") else "?"
        return _redact_url(f"q://{mark}{x}")[len(f"q://{mark}"):]
    return x


def _own_fetch(fetch: Callable[[], Any], api: str) -> pd.DataFrame:
    """Call the caller's own function for the data."""
    x = fetch()
    if not isinstance(x, pd.DataFrame):
        raise TypeError(
            f"[cso_toolkit.dw_api_fetch] The function in fetch gave an object of class {type(x).__name__} for {api}, "
            "not a table, so nothing was frozen.\n"
            "  Why: a copy is kept as a table that R, Python and Stata read.\n"
            "  Fix: return a pandas DataFrame.")
    if not len(x.columns):
        raise ValueError(
            f"[cso_toolkit.dw_api_fetch] The function in fetch gave a table without columns for {api}, "
            "so nothing was frozen.\n"
            "  Fix: return the data; when the source has none, raise an error.")
    return x


# ---------------------------------------------------------------------------
# dw_api_fetch — main entry point
# ---------------------------------------------------------------------------

# The metadata keys dw_api_fetch sets itself; a caller's metadata= cannot
# replace them (step 4, decision 4, docs/qa-audit-2026-12-05/decisions.md).
# `cache_key` is the name of `fetch_key` in a record written before v0.21.0.
_RESERVED_METADATA_KEYS = ("api", "fetch_key", "cache_key", "fetched_at", "elapsed_secs",
                           "refresh_flag", "fetch_args", "request", "request_sha256",
                           "previous_fetch", "converted_from", "converted_at")


def _caller_metadata(metadata: Mapping[str, Any]) -> dict:
    """The caller's ``metadata=`` without the keys the toolkit sets, with a
    warning naming any that were dropped.  Entries without a name (a list,
    or an empty key) are left out with a warning, as in R (#320)."""
    if isinstance(metadata, Mapping):
        n_unnamed = sum(1 for k in metadata if k is None or k == "")
    else:
        n_unnamed, metadata = len(list(metadata)), {}
    if n_unnamed:
        _warn("FETCH_METADATA_UNNAMED", "dw_api_fetch",
              message=f"metadata= has {n_unnamed} entr{'ies' if n_unnamed > 1 else 'y'} without a name; the copy's "
                      f"provenance leaves {'them' if n_unnamed > 1 else 'it'} out.",
              why="the record keeps each entry under its name.",
              fix='name every entry, e.g. metadata={"note": "..."}.')
        metadata = {k: v for k, v in metadata.items() if not (k is None or k == "")}
    clash = [k for k in metadata if k in _RESERVED_METADATA_KEYS]
    if clash:
        _warn("FETCH_METADATA_RESERVED", "dw_api_fetch",
              message=f"metadata key(s) {', '.join(clash)} are set by the toolkit; the copy's provenance keeps the "
                      f"toolkit's value{'s' if len(clash) > 1 else ''}.",
              why="the toolkit records the fetch under these names.",
              fix=f"rename your key(s), e.g. my_{clash[0]}.")
    return {k: v for k, v in metadata.items() if k not in _RESERVED_METADATA_KEYS}


def _check_ignore_args(ignore: Union[str, Iterable[str], None], api: str,
                       args: Mapping[str, Any], own: bool = False) -> Tuple[str, ...]:
    """``ignore_args`` as a tuple; stops when it names something the call
    does not have."""
    if ignore is None:
        return ()
    names = (ignore,) if isinstance(ignore, str) else tuple(ignore)
    known = list(dict.fromkeys([*_fetch_spec(api, args), *args]))
    bad = [n if isinstance(n, str) else "(not text)" for n in names
           if not isinstance(n, str)
           # The record of a source of the caller's own can have more names.
           or not own and _arg_name(n, known) not in known]
    if bad:
        raise ValueError(
            f"[cso_toolkit.dw_api_fetch] ignore_args names {', '.join(bad)}, which is not an argument of {api}.\n"
            f"  Fix: use the names of request arguments: {', '.join(known)}.")
    return names


def _wb_indicators_removed(fetch_key: str) -> None:
    """Stop: the World Bank's list of indicators is no longer a source (#616)."""
    try:
        old = _fetch_find("wb_indicators", fetch_key, ("pkl",))
    except ValueError:
        old = None
    raise ValueError(
        '[cso_toolkit.dw_api_fetch] The source "wb_indicators" was removed in v0.21.0.\n'
        "  Why: R and Python fetched different lists under the same key.\n"
        "  Fix: read the list with wbgapi.series.info() (wbstats::wb_indicators() in R) and keep it with "
        'dw_save(). api="wb", the data of an indicator, is not affected.'
        + (f"\n  The copy frozen before v0.21.0 is still at {old}; read it with dw_use()." if old else ""))


#: What ``json.loads`` takes, to read a copy that is JSON.
_JSON_OPTIONS = ("cls", "object_hook", "parse_float", "parse_int", "parse_constant",
                 "object_pairs_hook", "strict")


def _check_fetcher_args(api: str, exts: Tuple[str, ...], args: Mapping[str, Any]) -> None:
    """Stop when the call passes an argument the source does not take.  With
    a frozen copy too: read in silence, it would look as if it had been used."""
    if api not in _DISPATCH:
        return
    all_params = inspect.signature(_DISPATCH[api]).parameters
    params = [k for k, p in all_params.items() if p.kind is not p.VAR_KEYWORD]
    if len(params) < len(all_params):
        if len(exts) > 1 or not _fetch_is_text(api, exts[0]):
            return                      # options of pandas.read_csv
        if exts[0] == "json":
            params += _JSON_OPTIONS
    bad = [k for k in args if k not in params]
    if bad:
        fix = ('put a query parameter in params, e.g. params={"indicator": "299905"}'
               if api == "uis" else "correct the name, or leave the argument out")
        raise TypeError(
            f"[cso_toolkit.dw_api_fetch] {api} takes {', '.join(params)}; got {', '.join(bad)}.\n"
            f"  Fix: {fix}.")


def dw_api_fetch(
    api: str,
    fetch_key: Optional[str] = None,
    *,
    overwrite: bool = False,
    ext: Optional[str] = None,
    ignore_args: Union[str, Sequence[str], None] = None,
    fetched_at: Union[str, _dt.date, None] = None,
    fetch: Optional[Callable[[], pd.DataFrame]] = None,
    request: Optional[Mapping[str, Any]] = None,
    metadata: Optional[Mapping[str, Any]] = None,
    takeover: bool = False,
    **kwargs: Any,
) -> Any:
    """Fetch from an external API once, and read the frozen copy from then on.

    An API returns today's data.  ``dw_api_fetch()`` keeps the answer a result
    was made from: a **frozen fetch**, a dated file in the deposit with a
    record of the request, who made it, when, and the file's SHA-256.  It
    never expires.

    What the call may do follows from the session's mode:

    * **A copy exists**: it is read, in any mode.
    * **No copy, producer**: the API is called, the answer is frozen with
      :func:`cso_toolkit.dw_save`, and the frozen copy is read back and
      returned, so the first run and every later run compute from the same
      object.
    * **No copy, reviewer**: raises :class:`PermissionError`.  A live call
      needs ``dw_mode`` to be ``"producer"`` and ``dw_apis_allowed`` to be
      ``True``.
    * **overwrite=True**: a producer calls the API and replaces the copy; a
      reviewer's session stops.  The copy it replaces is kept, with its
      record, in the folder ``_superseded`` beside it, in the deposit too,
      and the toolkit never deletes it.  When the answer is the same as
      before, only the record is kept.
    * **fetched_at=**: the copy of that fetch time is read, the current one
      or an earlier one, in any mode.  The API is never called.  A reviewer's
      session reads the deposit's copies when it has any.

    What is checked on every read:

    * The copy must be the file its record describes.  When the SHA-256
      differs the call stops with the code ``FETCH_COPY_CHANGED``.
    * The copy must answer this request.  The arguments of the call are
      compared with the request in the record, and when they differ the call
      stops with ``FETCH_REQUEST_DIFFERS`` and names them.  Give a new request
      a new ``fetch_key``.  A call without request arguments has nothing to
      compare and reads the copy.  Credentials are never recorded, so they
      are never compared.
    * A copy with no record is read, with the warning ``FETCH_NO_RECORD``.

    See :func:`cso_toolkit.dw_warnings` for the codes.

    A copy never expires, and :func:`dw_api_inventory` gives its age in days.
    Two settings of the session, also used by :func:`cso_toolkit.dw_publish`,
    say when to warn. ``dw_fetch_max_age``: days for each source, such as
    ``{"uis": 365, "wb": 180}``, or one number for all; a read of an older copy
    gives ``FETCH_OLD``, a warning for a producer and a note for a reviewer.
    Not set, nothing is said. ``dw_fetch_max_spread``: in a run of ``dw_run()``
    (R or Stata) that keeps records, ``FETCH_DATES_MIXED`` says when the copies
    of one source that the run read were fetched more than this many days
    apart; 90 when not set. Such a run lists every copy it read in
    ``fetches.jsonl``, in its folder.

    A copy is in a format R, Python and Stata share.  A table is a ``.csv``
    (or ``.tsv``, for a ``github_raw`` file that is one).  ``json_get`` keeps
    the JSON text as it was sent, in a ``.json``, and ``http`` the body, in a
    ``.txt``; so does ``github_raw`` for any other file.  Read these with
    ``dw_api_fetch()`` or :func:`dw_use_fetch`, not with
    :func:`cso_toolkit.dw_use`, which takes a ``.txt`` for a table.  A copy from before v0.21.0 can be a ``.pkl``, which
    only Python reads.  A producer's first read also writes it in the open
    format, with its original fetch time, and keeps the old file
    (``FETCH_OLD_FORMAT``).

    In a project whose ``cso_project.yml`` sets ``places`` (from v0.23.0), a
    producer's copy is kept as :func:`cso_toolkit.dw_save` keeps a file: in the
    repository, on Teams and on Z:, with one record.  A read follows the rule
    of :func:`cso_toolkit.dw_use`: a newer copy in the deposit is brought to
    the repository first (``USE_COPY_UPDATED``), and one that Teams lacks is
    read where it is (``USE_LOCAL_COPY``).  An overwrite stops, before the API
    is called, when a colleague's copy was never read here (``FILE_DIFFERS``;
    ``takeover=True`` replaces it).

    Parameters
    ----------
    api
        API identifier (see module docstring for supported values).
        ``"wb_indicators"`` was removed in v0.21.0 and stops with a message.
        With ``fetch``, a name of your own for the source.
    fetch_key
        Short snake_case identifier used as the file's basename.  One key
        stands for one request.
    overwrite
        Call the API even when a copy exists and replace that copy
        (producer only).  Default ``False``: an existing copy is read
        and never replaced.
    ext
        File extension of the copy.  Default ``None``: the source's own
        format.  ``"pkl"`` is refused.
    ignore_args
        Name, or names, of request arguments to leave out of the comparison
        with the record, for a value that changes from run to run, such as
        ``ignore_args="end_date"``.  A default the fetcher works out from
        today's date never needs this.
    fetched_at
        Read the copy fetched at this time (UTC): text as in the record, such
        as ``"2026-12-29T05:31:00Z"``, or the start of it that names one copy,
        such as ``"2026-12-29"``; or a ``date`` or ``datetime``.  Two copies of
        the same second are told apart by the start of their SHA-256, after two
        underscores: ``"2026-12-29T05:31:00Z__4a7f58ea"``.
        ``dw_api_inventory(history=True)`` lists the times.
    fetch
        A function without arguments that returns a data frame, for a source
        the toolkit does not know.  It is called only where a live call is
        allowed: in a producer's session that has no frozen copy, or with
        ``overwrite=True``.  The copy then follows the same rules as any other.
    request
        Mapping: what ``fetch`` asks for, such as ``{"year": 2025}``.  The
        toolkit cannot read it out of the function; it is kept in the record,
        and a later call with another request stops with
        ``FETCH_REQUEST_DIFFERS``.  Without it nothing is compared.
    metadata
        Mapping merged into the copy's ``.provenance.json`` sidecar.  A
        key the toolkit sets itself (``api``, ``fetch_key``,
        ``cache_key``, ``fetched_at``, ``elapsed_secs``, ``refresh_flag``, ``fetch_args``,
        ``request``, ``request_sha256``, ``previous_fetch``,
        ``converted_from``, ``converted_at``) keeps the toolkit's value, with
        a warning.
    takeover
        Multi-producer projects only: forwarded to :func:`dw_save` to
        replace a copy that was changed outside ``dw_save`` or fetched by
        another user after this session started.  In a multi-producer
        project a copy fetched by another user is only ever replaced
        through ``overwrite=True``.
    **kwargs
        API-specific arguments — see the per-API helpers below.
        ``cache_key`` and ``refresh``, the names of ``fetch_key`` and
        ``overwrite`` before v0.21.0, raise an error with the new name.

    Returns
    -------
    object
        The content of the frozen copy: a data frame for a table, a string
        for ``http``, the parsed object for JSON, and a list of lines for any
        other ``github_raw`` file.

    Raises
    ------
    DwError
        When the copy is not the file of its record, or does not answer this
        request.  Its ``code`` says which.
    PermissionError
        With ``overwrite=True`` in a reviewer session, or when there is no
        copy and the session may not call the API.
    ValueError
        When ``api`` is not a source, ``ext`` or ``ignore_args`` is not one
        the source has, ``dw_mode`` is unknown, or one of the roots
        (``teamsRawData``, ``teamsRawDataCanonical``) is unset.
    FileNotFoundError
        When there is no copy of the time ``fetched_at`` gives.
    TypeError
        When the call passes an argument the source does not take, or when
        ``fetch`` is not a function or does not return a data frame.
    ImportError
        When the source needs a package (``requests``, ``sdmx1``,
        ``wbgapi``) that is not installed.
    TimeoutError, ConnectionError
        When the live HTTP call fails to reach the upstream API.
    RuntimeError
        When the upstream returns a non-success HTTP status, an
        unexpected body shape, or a body that the per-API parser
        cannot handle.

    Examples
    --------
    A frozen copy is read without the network; here it is written by hand in
    a temporary root, so it has no record and the call warns that it has none:

    >>> import tempfile, warnings
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_api_fetch
    >>> root = Path(tempfile.mkdtemp())
    >>> _ = (root / "_apis" / "wb").mkdir(parents=True)
    >>> pd.DataFrame({"iso3c": ["BFA"], "date": [2022], "value": [22e6]}).to_csv(
    ...     root / "_apis" / "wb" / "wb_population.csv", index=False)
    >>> _state.configure(teamsRawData=str(root), teamsRawDataCanonical=str(root),
    ...                  dw_apis_allowed=False)
    >>> with warnings.catch_warnings():
    ...     warnings.simplefilter("ignore")
    ...     print(dw_api_fetch(api="wb", fetch_key="wb_population").to_string(index=False))
    iso3c  date      value
      BFA  2022 22000000.0

    A first fetch needs a producer's session (network):

    >>> codebook = dw_api_fetch(                      # doctest: +SKIP
    ...     api="sdmx_codelist",
    ...     agency="UNICEF", codelist="CL_RESIDENCE", version="1.0",
    ...     fetch_key="sdmx_codelist_UNICEF_CL_RESIDENCE_1_0",
    ... )

    A source of your own: the function is called only for a first fetch or
    with ``overwrite=True`` (network):

    >>> births = dw_api_fetch(                        # doctest: +SKIP
    ...     api="my_source",
    ...     fetch_key="births_2025",
    ...     fetch=lambda: pd.read_csv("https://example.org/births.csv?year=2025"),
    ...     request={"year": 2025},
    ... )
    """
    args_renamed("dw_api_fetch", {"cache_key": "fetch_key", "refresh": "overwrite"}, kwargs)
    if fetch_key is None:
        raise TypeError("dw_api_fetch() missing 1 required argument: 'fetch_key'")
    reviewer_no_overwrite("dw_api_fetch", "a frozen fetch", overwrite)
    if api == "wb_indicators":
        _wb_indicators_removed(fetch_key)
    own = fetch is not None or request is not None
    if own:
        kwargs = _own_source(api, fetch, request, kwargs)
    ignore = _check_ignore_args(ignore_args, api, kwargs, own)

    exts = _fetch_ext(api, ext, kwargs)
    _check_fetcher_args(api, exts, kwargs)
    if fetched_at is not None:
        if overwrite:
            raise ValueError(
                "[cso_toolkit.dw_api_fetch] fetched_at and overwrite do not go together.\n"
                "  Why: fetched_at reads a copy that is on file; overwrite brings today's data.\n"
                "  Fix: drop one of them.")
        return _fetch_earlier(api, fetch_key, fetched_at, kwargs, ignore, None if ext is None else exts[0])
    found = _fetch_hits(api, fetch_key, ext, exts, overwrite)
    hit, hit_old = found
    if not overwrite:
        read = _fetch_saved(api, fetch_key, found, exts, kwargs, ignore)
        if read is not None:
            return read[0]

    # No copy (or `overwrite`): only a producer may call the API.
    ext_new = exts[0]                    # github_raw without a path: its fetcher stops
    cache_path = _dw_api_cache_path(api, fetch_key, ext_new)
    canonical_cache_path = _dw_api_canonical_cache_path(api, fetch_key, ext_new)
    refusal = _live_refusal()
    if refusal is not None:
        copy = hit or hit_old
        _dw_require_no_api(
            api_name=f"dw_api_fetch({api!r}, fetch_key={fetch_key!r})",
            reason=(f"overwrite requested; the frozen copy at {copy} is read without it"
                    if overwrite and copy else f"no frozen copy at {canonical_cache_path}"),
            why=refusal,
        )

    fetcher = _DISPATCH.get(api)
    if fetcher is None and fetch is None:
        raise ValueError(
            f"[cso_toolkit.dw_api_fetch] Unsupported api {api!r}.\n"
            f"  Supported: {', '.join(sorted(_DISPATCH))}\n"
            "  Fix: pass one of the supported strings as `api=`; for another "
            "source, pass a function that returns its data as `fetch=`."
        )

    # What can refuse the overwrite does so before the API is called: the
    # guards of a multi-producer project, and a folder that cannot be written.
    at = _fetch_at(cache_path)
    if at is not None:
        _save_at(cache_path, takeover=takeover)
    if overwrite:
        if Path(cache_path).exists():
            _collab_preflight(cache_path, takeover=takeover, based=at is not None)
        for p in _fetch_places(cache_path, canonical_cache_path):
            _keep_folder(p)

    _log.info("[dw_api/%s/%s] fetching live...", api, fetch_key)
    t0 = time.time()
    try:
        result = fetcher(**kwargs) if fetcher is not None else None
    except (TypeError, KeyError) as exc:
        raise RuntimeError(
            f"[cso_toolkit.dw_api_fetch] Fetcher for api={api!r} raised "
            f"{type(exc).__name__}: {exc}\n"
            f"  Fetch key: {fetch_key}\n"
            f"  Fetch args: {_redact_sensitive(dict(kwargs))}\n"
            "  Fix: this usually means the upstream API changed its "
            "response shape, or the kwargs passed to dw_api_fetch don't "
            "match the per-API helper signature. Check the underlying "
            "fetcher in dw_api.py (_fetch_*) and update if needed."
        ) from exc
    if fetch is not None:
        result = _own_fetch(fetch, api)      # its own errors are shown as they are
    elapsed = time.time() - t0
    # A file does not keep the index: one made of a column (index_col=) goes
    # back to being a column.
    if isinstance(result, pd.DataFrame) and not result.index.equals(pd.RangeIndex(len(result))):
        result = result.reset_index()
    result = _cells_settled(result, fetch_key, _ext_of(cache_path))

    # ``overwrite=True`` over an existing copy is the explicit confirmation
    # to replace it: pass overwrite and force so dw_save's overwrite gate
    # (closed by default outside a reviewer's sandbox) does not refuse the
    # documented replacement.  Without it an existing copy is read (above)
    # and is never replaced.
    # The copy can be in the deposit only, and dw_save asks there too.
    # Each copy that is about to be replaced is kept first, where it is (#601),
    # and the new record names the deposit's (``previous_fetch``).  dw_save's
    # guards for multi-producer projects still apply (``takeover``).
    kept = [_keep_copy(p) for p in _fetch_places(cache_path, canonical_cache_path)] if overwrite else []
    replacing = bool(kept)
    previous = None
    if kept:
        previous = {**{k: kept[0][k] for k in ("sha256", "user", "fetched_at")},
                    "kept_as": f"{_KEPT_DIR}/{Path(kept[0]['kept']).name}"}
    elif overwrite:
        # A copy of before v0.21.0 is not replaced: it stays where it is.
        old = hit_old or _fetch_find(api, fetch_key, ("rds",))
        if old is not None:
            old = _fetch_there(old) or old
            rec = _read_record(old)
            previous = {"sha256": _sha256_file(old), "user": _str1((rec or {}).get("user")),
                        "fetched_at": _record_time(rec), "kept_as": Path(old).name}

    api_metadata = {
        "api": api,
        "fetch_key": fetch_key,
        "fetched_at": _now_iso(),
        "elapsed_secs": round(elapsed, 3),
        "refresh_flag": bool(overwrite),
        # Credentials passed to the fetcher (token=..., headers={...}) never
        # land on disk.
        "fetch_args": _redact_sensitive(dict(kwargs)),
        **_request_fields(_fetch_request(api, kwargs, _fetch_is_text(api, ext_new))),
    }
    if previous is not None:
        api_metadata["previous_fetch"] = previous
    if metadata is not None:
        api_metadata.update(_caller_metadata(metadata))

    dw_save(result, path=cache_path, metadata=api_metadata,
            overwrite=replacing, force=replacing, takeover=takeover)
    if at is not None:
        cache_path = at[at["home"]]
    _same_answer(kept)
    if previous is not None:
        same = _sha256_file(cache_path).lower() == previous["sha256"]
        when = f" at {previous['fetched_at']}" if previous["fetched_at"] else ""
        who = f" by {previous['user']}" if previous["user"] else ""
        # Without a record of the earlier fetch, the copy itself was kept.
        only_record = same and bool(kept) and not Path(kept[0]["kept"]).exists()
        others = [k for k in kept if k["sha256"] != previous["sha256"]]
        _warn("FETCH_REPLACED", "dw_api_fetch",
              f"{api}/{fetch_key} was fetched again, and replaces the copy fetched{when}{who}; "
              + ("the data are the same, byte for byte." if same else "the data differ.")
              + "".join(f" The copy in {Path(k['path']).parent.as_posix()} was another one; it is kept there too."
                        for k in others),
              why="overwrite asks the API again, and what it answers can change from one day to the next.",
              fix=("nothing; the record of the earlier fetch is kept." if only_record else
                   "nothing, if you meant to bring today's data. The earlier copy is kept as "
                   f"{previous['kept_as']}; fetched_at reads it."),
              path=str(cache_path))
    else:
        _warn("FETCH_NEW", "dw_api_fetch",
              f"{api}/{fetch_key} had no frozen copy, so the API was called and the answer frozen.",
              why="a new source, a new key and a mistyped key all look the same here.",
              fix="nothing, if the key is new; if not, correct fetch_key and delete the new copy.",
              path=str(cache_path))
    _fetch_deposited(api, fetch_key, str(cache_path))
    _fetch_note(api, fetch_key, cache_path, _read_record(str(cache_path)), status="fetched")
    # The copy, not the answer: the first run and every later one compute from
    # the same object (#607).
    return _fetch_read(cache_path, api, kwargs)


def _fetch_hits(api: str, fetch_key: str, ext: Optional[str], exts: Tuple[str, ...],
                overwrite: bool = False) -> Tuple[Optional[str], Optional[str]]:
    """Find the frozen copy of a call, in the open format or in Python's old
    one: two paths, each ``None`` when there is none."""
    hit = _fetch_find(api, fetch_key, exts)
    if hit is None and api == "github_raw" and ext is None and len(exts) == 1:
        # The key of a file of another type is taken: the check of the request
        # then stops, as it does for another path of the same type.
        hit = _fetch_find(api, fetch_key, [e for e in _fetch_exts(api, {}) if e not in exts])
        if hit is not None and overwrite:
            raise ValueError(
                f"[cso_toolkit.dw_api_fetch] {api}/{fetch_key} is frozen as .{_ext_of(hit)}, and this call asks for a "
                f".{exts[0]}.\n"
                "  Why: one key stands for one request, so the new file cannot replace the old one.\n"
                "  Fix: give the new request a new fetch_key.")
    return hit, _fetch_find(api, fetch_key, ("pkl",)) if hit is None else None


def _fetch_saved(api: str, fetch_key: str, found: Tuple[Optional[str], Optional[str]], exts: Tuple[str, ...],
                 args: Mapping[str, Any], ignore: Sequence[str], fn: str = "dw_api_fetch") -> Optional[Tuple[Any]]:
    """Check the frozen copy against the call, and read it.  Never calls the
    API.  ``None`` when there is no copy; else the content, in a tuple."""
    hit, old = found
    if hit is not None:
        hit = _fetch_here(hit)
        _log.info("[%s/%s/%s] frozen copy: %s", fn, api, fetch_key, hit)
        file = _fetch_resolved(hit)
        rec = _fetch_check(api, fetch_key, file, args, ignore, _fetch_is_text(api, _ext_of(hit)))
        _fetch_deposited(api, fetch_key, file)
        _fetch_note(api, fetch_key, file, rec, fn=fn)
        return (_fetch_read(hit, api, args),)
    if old is not None:
        return (_fetch_old(old, api, fetch_key, exts, args, ignore, convert=fn == "dw_api_fetch", fn=fn),)
    r_copy = _fetch_find(api, fetch_key, ("rds",))
    if r_copy is not None:
        raise _stop("FORMAT_NOT_SUPPORTED", ValueError,
            f"[cso_toolkit.{fn}] The frozen copy of {api}/{fetch_key} is an .rds, the format R used "
            "before v0.21.0, and Python cannot read it.\n"
            f"  File: {r_copy}\n"
            "  Fix: call dw_api_fetch() for it once in R, in a producer's session. That writes the copy in "
            "an open format, with its original fetch time.", path=r_copy)
    return None


def dw_use_fetch(
    api: str,
    fetch_key: str,
    *,
    script: Optional[str] = None,
    ext: Optional[str] = None,
    ignore_args: Union[str, Sequence[str], None] = None,
    fetched_at: Union[str, _dt.date, None] = None,
    request: Optional[Mapping[str, Any]] = None,
    **kwargs: Any,
) -> Any:
    """Read a saved fetch, and never call the API.

    For the step of a pipeline that uses a fetch, when another step made it.
    ``dw_use_fetch()`` finds the copy, checks it and reads it exactly as
    :func:`dw_api_fetch` does, with the same warnings.  When there is no copy
    it stops, in a producer's session too, and names the script that fetches.

    Repeat the arguments of the fetch (``indicator``, ``url`` and so on), and
    the call checks that the copy answers that request.  Without them nothing
    is compared.  A table comes back as a data frame, JSON as the parsed
    object and ``http`` as text.  :func:`cso_toolkit.dw_use` on the same file
    would return a ``.json`` or a ``.txt`` in another form: this is the way to
    read those copies.

    A ``.pkl`` from before v0.21.0 is read as it is (``FETCH_OLD_FORMAT``),
    and never converted; :func:`dw_api_fetch` does that.  In a run that
    keeps records the read is listed in ``fetches.jsonl``, as a read of
    ``dw_api_fetch()`` is.

    Parameters
    ----------
    api
        The source, as in :func:`dw_api_fetch`, or your own name for it.
    fetch_key
        The key of the fetch: the name of its file.
    script
        The script that makes the fetch, named in the message when there is
        no copy.
    ext
        File extension of the copy.  Default ``None``: the source's own
        format.
    ignore_args
        Name, or names, of request arguments to leave out of the comparison
        with the record.
    fetched_at
        Read the copy fetched at this time, as in :func:`dw_api_fetch`.
    request
        Mapping, for a source of your own: what its ``fetch`` asked for.
    **kwargs
        The arguments of the fetch, to compare with the record.

    Returns
    -------
    object
        The content of the copy, as :func:`dw_api_fetch` returns it.

    Raises
    ------
    FileNotFoundError
        When there is no saved fetch under this key, or none of the time
        ``fetched_at`` gives.
    DwError
        When the copy is not the file of its record, or does not answer this
        request.  Its ``code`` says which.
    TypeError
        When the call passes an argument the source does not take, or one that
        only :func:`dw_api_fetch` has, such as ``overwrite``.
    ValueError
        When ``ext`` or ``ignore_args`` is not one the source has, or one of
        the roots (``teamsRawData``, ``teamsRawDataCanonical``) is unset.

    Examples
    --------
    A saved fetch, written by hand here in a temporary root, so it has no
    record and the call warns that it has none:

    >>> import tempfile, warnings
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state, dw_use_fetch
    >>> root = Path(tempfile.mkdtemp())
    >>> _ = (root / "_apis" / "wb").mkdir(parents=True)
    >>> pd.DataFrame({"iso3c": ["BFA"], "date": [2022], "value": [22e6]}).to_csv(
    ...     root / "_apis" / "wb" / "wb_population.csv", index=False)
    >>> _state.configure(teamsRawData=str(root), teamsRawDataCanonical=str(root))
    >>> with warnings.catch_warnings():
    ...     warnings.simplefilter("ignore")
    ...     print(dw_use_fetch("wb", "wb_population", script="01_fetch.py").to_string(index=False))
    iso3c  date      value
      BFA  2022 22000000.0

    Without a copy it stops, and names the script:

    >>> try:
    ...     dw_use_fetch("wb", "wb_gdp", script="01_fetch.py")
    ... except FileNotFoundError as e:
    ...     print("run 01_fetch.py first" in str(e))
    True
    """
    live = [k for k in ("overwrite", "refresh", "fetch", "metadata", "takeover") if k in kwargs]
    if live:
        raise TypeError(
            f"[cso_toolkit.dw_use_fetch] {live[0]} is not an argument of dw_use_fetch().\n"
            "  Why: it only reads a saved fetch; it never calls the API and replaces nothing.\n"
            "  Fix: leave it out here; use it in the call of dw_api_fetch() that makes the copy.")
    if api == "wb_indicators":
        _wb_indicators_removed(fetch_key)
    own = request is not None
    if own:
        kwargs = _own_source(api, None, request, kwargs)
    ignore = _check_ignore_args(ignore_args, api, kwargs, own)
    exts = _fetch_ext(api, ext, kwargs)
    _check_fetcher_args(api, exts, kwargs)
    if fetched_at is not None:
        return _fetch_earlier(api, fetch_key, fetched_at, kwargs, ignore, None if ext is None else exts[0], fn="dw_use_fetch")
    read = _fetch_saved(api, fetch_key, _fetch_hits(api, fetch_key, ext, exts), exts, kwargs, ignore, fn="dw_use_fetch")
    if read is None:
        path = _dw_api_canonical_cache_path(api, fetch_key, exts[0])
        raise _stop("FILE_NOT_FOUND", FileNotFoundError,
            f"[cso_toolkit.dw_use_fetch] There is no saved fetch of {api}/{fetch_key}.\n"
            f"  Looked for: {path}\n"
            "  Why: this call only reads a saved fetch, and never calls the API.\n"
            f"  Fix: check fetch_key; or, as the producer, run {script or 'the script that fetches it'} first, which makes "
            "the copy with dw_api_fetch().", path=path)
    return read[0]


# ---------------------------------------------------------------------------
# dw_api_inventory — list the frozen fetches
# ---------------------------------------------------------------------------

def dw_api_inventory(api: Optional[str] = None, history: bool = False) -> pd.DataFrame:
    """List the frozen API fetches under the canonical root.

    Walks ``teamsRawDataCanonical/_apis/<api>/`` and returns a row per
    file (excluding ``.provenance.json`` sidecars).  When a sidecar
    is present, its ``metadata.fetched_at`` is pulled into the result for
    auditability.

    Parameters
    ----------
    api
        Optional API filter.
    history
        Also list the earlier copies, which an ``overwrite`` replaced and
        ``_superseded/`` keeps.  Default ``False``: the current ones, with a
        message that says how many earlier ones there are and their size.

    Returns
    -------
    pd.DataFrame
        Columns ``api``, ``fetch_key``, ``ext``, ``size_bytes``,
        ``mtime``, ``fetched_at``, ``age_days``, the whole days since then
        (missing when the time is not known), and ``path``, the file, for
        :func:`cso_toolkit.dw_use` (missing when only the record was kept).
        Empty when there are none.  With
        ``history=True`` also ``fetched_by``, ``sha256`` (both from the
        record) and ``current``, in the order of the fetch times.  A fetch
        that brought the same data as the one after it has a row with size 0:
        only its record is kept, and ``fetched_at=`` still reads its data.

    Examples
    --------
    Every frozen fetch under the canonical raw-data root:

    >>> import tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state
    >>> root = Path(tempfile.mkdtemp())
    >>> _ = (root / "_apis" / "wb").mkdir(parents=True)
    >>> pd.DataFrame({"iso3c": ["AAA"], "value": [1.0]}).to_csv(
    ...     root / "_apis" / "wb" / "wb_population.csv", index=False)
    >>> _state.configure(teamsRawData=str(root), teamsRawDataCanonical=str(root))
    >>> dw_api_inventory()[["api", "fetch_key", "ext"]].values.tolist()
    [['wb', 'wb_population', 'csv']]
    >>> len(dw_api_inventory(api="unsd_sdg"))
    0
    """
    root_str = _state._get("teamsRawDataCanonical")
    if not root_str:
        return pd.DataFrame()
    root = Path(root_str) / "_apis"
    if not root.is_dir():
        return pd.DataFrame()

    apis = [api] if api else sorted(p.name for p in root.iterdir() if p.is_dir())

    rows = []
    n_kept = kept_bytes = 0
    for a in apis:
        # Records are not listed, nor are dotfiles (.gitkeep).
        versions = _fetch_versions(root / a)
        for v in sorted(versions, key=lambda v: (v["fetch_key"], v["stamp"], v["current"])) if history else versions:
            # <fetch_key>.<ext>: the name without its last extension, so the
            # key reads back with dw_api_fetch(api, key, ext=ext).
            f = v["path"] if v["there"] else f"{v['path']}.provenance.json"
            st = Path(f).stat()
            size = st.st_size if v["there"] else 0
            if not v["current"]:
                n_kept += 1
                kept_bytes += size
                if not history:
                    continue
            row = {
                "api": a, "fetch_key": v["fetch_key"], "ext": v["ext"], "size_bytes": size,
                "mtime": _dt.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d %H:%M:%S"),
                "fetched_at": v["fetched_at"], "age_days": _age_days(v["fetched_at"]),
                "path": str(v["path"]).replace("\\", "/") if v["there"] else None,
            }
            if history:
                row.update(fetched_by=v["user"], sha256=v["sha256"] or None, current=v["current"])
            rows.append(row)
    if n_kept:
        _log.info("[dw_api_inventory] %d earlier cop%s, %.1f MB%s", n_kept, "y" if n_kept == 1 else "ies",
                  kept_bytes / 1e6, "" if history else "; history=True lists them")

    return pd.DataFrame(rows).astype({"age_days": "Int64"}) if rows else pd.DataFrame()


# ---------------------------------------------------------------------------
# Per-API fetchers
# ---------------------------------------------------------------------------

def _require(pkg: str, install_name: Optional[str] = None) -> Any:
    """Import a package with a uniform install hint on failure."""
    import importlib
    try:
        return importlib.import_module(pkg)
    except ImportError as exc:
        name = install_name or pkg
        raise ImportError(
            f"[cso_toolkit.dw_api] This API needs the {pkg!r} package, "
            "which is not installed.\n"
            f"  Fix: `pip install {name}`."
        ) from exc


def _http_call(method: str, url: str, **kwargs: Any) -> Any:
    """Wrap requests.{get,post} with a uniform error envelope.

    Translates ``requests.RequestException`` subclasses into the same
    "what / why / how" message format used everywhere else in the
    toolkit.  Returns the ``Response`` object on success.
    """
    requests = _require("requests")
    # A message goes to logs: no credential in it.  The library's own text and
    # the error it comes from repeat the URL.
    shown = _redact_url(url)
    params = kwargs.get("params")
    clean = shown == url and _redact_sensitive(params) == params

    def why(exc: Exception) -> str:
        return str(exc) if clean else f"{type(exc).__name__} (its text repeats the URL, which holds a credential)"

    try:
        resp = getattr(requests, method)(url, **kwargs)
        resp.raise_for_status()
        return resp
    except requests.Timeout as exc:
        raise _stop("SOURCE_NO_ANSWER", TimeoutError,
            f"[cso_toolkit.dw_api] HTTP {method.upper()} timed out: {shown}\n"
            f"  Underlying error: {why(exc)}\n"
            "  Fix: pass a longer timeout in seconds (dw_api_fetch(..., "
            "timeout=600)) or retry "
            "later. If this is a UNICEF-laptop corporate-network issue, "
            "try a different network — corporate proxies sometimes block "
            "long-lived API calls invisibly."
        ) from (exc if clean else None)
    except requests.ConnectionError as exc:
        raise _stop("SOURCE_NO_ANSWER", ConnectionError,
            f"[cso_toolkit.dw_api] HTTP {method.upper()} could not reach: {shown}\n"
            f"  Underlying error: {why(exc)}\n"
            "  Fix: verify network reachability; if on the UNICEF "
            "corporate network, try a personal hotspot or VPN. The "
            "corporate proxy may silently block this host."
        ) from (exc if clean else None)
    except requests.HTTPError as exc:
        status = getattr(exc.response, "status_code", "?")
        body_snippet = ""
        if getattr(exc, "response", None) is not None:
            body_snippet = (exc.response.text or "")[:300]
        raise _stop("SOURCE_REFUSED", RuntimeError,
            f"[cso_toolkit.dw_api] HTTP {method.upper()} {shown} returned "
            f"status {status}.\n"
            f"  Body (truncated): {body_snippet!r}\n"
            "  Fix: check the API's docs for that status code; common "
            "causes are bad query parameters (400), missing auth (401/403), "
            "missing fetch_key (404), or rate limiting (429)."
        ) from (exc if clean else None)


def _http_text(resp: Any) -> str:
    """The body of a response as text.

    Decodes the bytes by the charset the ``Content-Type`` header declares;
    without one, as UTF-8 when they are valid UTF-8, and otherwise as Latin-1
    with a warning, as in R.  (``resp.text`` takes Latin-1 for a text body
    without a charset, whatever the bytes are.)
    """
    data = resp.content
    m = re.search(r"charset=[\"']?([^;\"' ]+)", resp.headers.get("content-type", ""), re.IGNORECASE)
    for charset in ([m.group(1)] if m else []) + ["utf-8"]:
        try:
            return data.decode(charset)
        except (LookupError, UnicodeDecodeError):
            pass
    _warn("FETCH_NOT_UTF8", "dw_api",
          message=f"The body from {_redact_url(str(resp.url))} is not valid UTF-8"
                  f"{f' nor {m.group(1)}' if m else ''}; read as Latin-1.",
          why="the source uses an older encoding and does not say which.",
          fix="check the text (accented names especially); if the source uses another encoding, read it with "
              "requests and decode it yourself.")
    return data.decode("latin-1")


def _json_text(resp: Any, url: str, source: str) -> _FrozenText:
    """The body as text to freeze, once it is known to be JSON."""
    text = _http_text(resp)
    try:
        _json_loads(text)
    except ValueError as exc:
        raise RuntimeError(
            f"[cso_toolkit.dw_api/_fetch_{source}] Could not read JSON from {_redact_url(url)}.\n"
            f"  Underlying error: {exc}\n"
            f"  First 300 chars: {text[:300]!r}\n"
            "  Fix: verify the URL and that it returns JSON; some endpoints "
            "redirect to HTML when bad parameters are sent."
        ) from exc
    return _FrozenText(text)


def _fetch_uis(endpoint: str = "indicators",
               params: Optional[Mapping[str, Any]] = None,
               timeout: Optional[float] = None) -> pd.DataFrame:
    """UNESCO UIS API fetcher.  Parses JSON; unwraps ``records`` when present."""
    base = "https://api.uis.unesco.org/api/public/data/"
    url = base + endpoint
    resp = _http_call("get", url, params=dict(params or {}), timeout=timeout or 120)
    try:
        body = resp.json()
    except ValueError as exc:
        raise RuntimeError(
            f"[cso_toolkit.dw_api/_fetch_uis] UIS API returned non-JSON "
            f"body (URL: {url}).\n"
            f"  First 300 chars: {(resp.text or '')[:300]!r}\n"
            "  Fix: verify the endpoint name; the UIS API redirects bad "
            "endpoints to an HTML error page."
        ) from exc
    records = body.get("records") if isinstance(body, dict) else None
    if records is not None:
        return pd.DataFrame(records)
    # Some UIS endpoints return a top-level array; coerce.
    if isinstance(body, list):
        return pd.DataFrame(body)
    # Last resort: dict-of-scalars can be one-row.  Anything else
    # (deeply nested) doesn't fit a CSV and would
    # crash later inside dw_save.  Raise here with a useful hint.
    if isinstance(body, dict) and all(
        not isinstance(v, (list, dict)) for v in body.values()
    ):
        return pd.DataFrame([body])
    raise RuntimeError(
        f"[cso_toolkit.dw_api/_fetch_uis] UIS endpoint {endpoint!r} returned "
        f"a non-tabular response (top-level type {type(body).__name__}).\n"
        "  Fix: fetch it with api=\"json_get\" and the full URL (frozen as "
        ".json), then build the frame from the parsed body. A different "
        "ext= does not help here: this fetcher only returns frames."
    )


def _fetch_sdmx(providerId: str, flowRef: str, key: str,
                version: Optional[str] = None, start: Optional[str] = None,
                end: Optional[str] = None) -> pd.DataFrame:
    """SDMX data fetcher via the ``sdmx1`` package.

    ``sdmx1`` takes a dataflow version only inside ``flowRef``
    (``"AGENCY,FLOW,VERSION"``); a separate ``version`` cannot be sent,
    so it is refused with a warning rather than silently dropped (#240).
    """
    if version is not None and "," not in flowRef:
        _warn("FETCH_VERSION_IGNORED", "dw_api",
              message="sdmx: `version` is not sent on its own.",
              why="the source takes a version only inside flowRef, so the answer is of its latest version.",
              fix=f"put it in flowRef as 'AGENCY,FLOW,VERSION' (e.g. '{providerId},{flowRef},{version}'), or omit "
                  "`version`.")
    sdmx = _require("sdmx", install_name="sdmx1")
    client = sdmx.Client(providerId)
    params: dict = {}
    if start is not None:
        params["startPeriod"] = start
    if end is not None:
        params["endPeriod"] = end
    msg = client.data(flowRef, key=key, params=params)
    return sdmx.to_pandas(msg).reset_index()


def _fetch_sdmx_codelist(agency: str, codelist: str, version: str = "1.0",
                         timeout: Optional[float] = None) -> pd.DataFrame:
    """SDMX codelist fetcher (UNICEF SDMX REST + JSON parse)."""
    url = (
        "https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/codelist/"
        f"{agency}/{codelist}/{version}"
        "?format=sdmx-json&detail=full&references=none"
    )
    resp = _http_call("get", url, timeout=timeout or 60)
    try:
        body = resp.json()
        codes = body["data"]["codelists"][0]["codes"]
    except (ValueError, KeyError, IndexError) as exc:
        raise RuntimeError(
            f"[cso_toolkit.dw_api/_fetch_sdmx_codelist] Unexpected response "
            f"shape (agency={agency!r}, codelist={codelist!r}, "
            f"version={version!r}).\n"
            f"  Underlying error: {type(exc).__name__}: {exc}\n"
            f"  First 300 chars of body: {(resp.text or '')[:300]!r}\n"
            "  Fix: verify agency / codelist / version spelling against "
            "https://sdmx.data.unicef.org/ — a 200 OK with no codelists "
            "usually means the codelist doesn't exist at that version."
        ) from exc

    def _desc(c: dict) -> Optional[str]:
        d = c.get("description")
        if d is None:
            return None
        if isinstance(d, dict):
            return d.get("en")
        if isinstance(d, str):
            return d
        return None

    try:
        return pd.DataFrame({
            "code": [c["id"] for c in codes],
            "name": [c["names"]["en"] for c in codes],
            "description": [_desc(c) for c in codes],
        })
    except KeyError as exc:
        raise RuntimeError(
            "[cso_toolkit.dw_api/_fetch_sdmx_codelist] Code entry missing "
            f"required field: {exc}\n"
            "  Fix: this is an upstream-shape issue; the SDMX response no "
            "longer carries `id` / `names.en` on every code. File a bug "
            "and consider widening the fetcher."
        ) from exc


#: The World Bank API ``wbstats`` calls in R.
_WB_API = "https://api.worldbank.org/v2/en"

#: ``country`` in place of a list of countries, as in ``wbstats::wb_data()``.
_WB_COUNTRY_WORDS = {
    "all": "all",
    "countries": "countries", "countries_only": "countries", "countries only": "countries",
    "aggregates": "aggregates", "aggregates_only": "aggregates", "aggregates only": "aggregates",
}


def _fetch_wb(indicator: Union[str, Sequence[str]],
              start_date: Union[int, str] = 2000,
              end_date: Union[int, str, None] = None,
              country: Union[str, Sequence[str]] = "countries_only",
              timeout: Optional[float] = None) -> pd.DataFrame:
    """World Bank data fetcher, with the result of R's ``wbstats::wb_data()``.

    One row per country and year, in the order of ``iso3c`` and ``date``.
    The columns are ``iso2c``, ``iso3c``, ``country``, ``date`` and one per
    indicator, in alphabetical order; a call for one indicator also has
    ``unit``, ``obs_status``, ``footnote`` and ``last_updated``.

    ``country`` is ``"countries_only"`` (the default), ``"aggregates_only"``,
    ``"all"`` for both, or the codes or names of countries and aggregates.
    The World Bank sends no ``iso3c`` for its income groups: ``iso2c`` and
    ``country`` say which one a row is.
    """
    codes = [indicator] if isinstance(indicator, str) else list(indicator)
    if not codes:
        raise ValueError(
            "[cso_toolkit.dw_api/_fetch_wb] `indicator` is empty.\n"
            "  Fix: pass at least one World Bank indicator code, e.g. indicator=\"SP.POP.TOTL\".")
    end_date = end_date or _dt.date.today().year
    asked = [str(c) for c in ([country] if isinstance(country, str) else country)]
    word = next((_WB_COUNTRY_WORDS[c.lower()] for c in asked if c.lower() in _WB_COUNTRY_WORDS), None)
    path, keep = "all", None
    if word != "all":
        units, _ = _wb_get("country", {}, timeout)
        if word:
            keep = {u["id"] for u in units if (u["region"]["value"] == "Aggregates") == (word == "aggregates")}
            if word == "aggregates":
                path, keep = ";".join(sorted(keep)), None
        else:
            path = _wb_countries(asked, units)
    rows: List[Dict[str, Any]] = []
    for code in dict.fromkeys(codes):
        got, updated = _wb_get(f"country/{path}/indicator/{code}",
                               {"date": f"{start_date}:{end_date}", "footnote": "y", "cntrycode": "y"}, timeout)
        rows += [{**r, "last_updated": updated} for r in got]
    return _wb_long([r for r in rows if keep is None or r["countryiso3code"] in keep])


def _wb_get(path: str, params: Mapping[str, str],
            timeout: Optional[float]) -> Tuple[List[Dict[str, Any]], Optional[str]]:
    """Every page of one World Bank address: its rows, and when the source
    was last updated."""
    url = f"{_WB_API}/{path}"
    rows: List[Dict[str, Any]] = []
    page = pages = 1
    updated = None
    while page <= pages:
        query = {**params, "per_page": "20000", "format": "json", **({"page": str(page)} if page > 1 else {})}
        body = _http_call("get", url, params=query, timeout=timeout or 120).json()
        head = body[0] if isinstance(body, list) and body and isinstance(body[0], dict) else {}
        if "pages" not in head:
            # The World Bank refuses a request with status 200 and a message.
            said = "; ".join(str(m.get("value")) for m in head.get("message", []) if isinstance(m, dict))
            raise _stop("SOURCE_REFUSED", RuntimeError,
                f"[cso_toolkit.dw_api] The World Bank refused {url}.\n"
                f"  Its answer: {said or repr(body)[:300]}\n"
                "  Fix: check the indicator code, the countries and the years; "
                "https://data.worldbank.org/indicator lists the codes.")
        pages, updated = int(head["pages"]), head.get("lastupdated")
        rows += (body[1] if len(body) > 1 else None) or []
        page += 1
    return rows, updated


def _wb_countries(asked: Sequence[str], units: Sequence[Mapping[str, Any]]) -> str:
    """The codes to ask the World Bank for, from codes or names, in any case."""
    by = {str(u[k]).lower(): u["id"] for k in ("name", "iso2Code", "id") for u in units}
    bad = [c for c in asked if c.lower() not in by]
    if bad or not asked:
        raise ValueError(
            f"[cso_toolkit.dw_api/_fetch_wb] Not a World Bank country or aggregate: {', '.join(bad) or '(none given)'}.\n"
            "  Fix: pass ISO codes or the World Bank's names, or \"countries_only\", \"aggregates_only\" or \"all\".")
    return ";".join(sorted({by[c.lower()] for c in asked}))


def _wb_long(rows: Sequence[Mapping[str, Any]]) -> pd.DataFrame:
    """The World Bank's rows in the layout of ``wbstats::wb_data()``."""
    unit = ["iso2c", "iso3c", "country", "date"]
    about = ["unit", "obs_status", "footnote", "last_updated"]
    if not rows:
        return pd.DataFrame(columns=unit)

    def text(v: Any) -> Any:
        return None if v in (None, "", "NA") else v

    long = pd.DataFrame({
        "iso2c": [text(r["country"]["id"]) for r in rows],      # Namibia's NA is missing, as in R
        "iso3c": [r["countryiso3code"] or "" for r in rows],
        "country": [r["country"]["value"] for r in rows],
        "date": [r["date"] for r in rows],
        "indicator": [r["indicator"]["id"] for r in rows],
        "value": pd.to_numeric(pd.Series([r["value"] for r in rows], dtype=object)),
        **{c: [text(r.get(c)) for r in rows] for c in about},
    })
    if long["date"].str.fullmatch(r"\d+").all():
        long["date"] = long["date"].astype("int64")
    indicators = sorted(long["indicator"].unique())
    if len(indicators) == 1:
        out = long.rename(columns={"value": indicators[0]})[[*unit, indicators[0], *about]]
    else:
        out = long[unit].drop_duplicates()
        for code in indicators:
            one = long.loc[long["indicator"] == code, [*unit, "value"]].rename(columns={"value": code})
            out = out.merge(one, on=unit, how="left")
    return out.sort_values(["iso3c", "date", "iso2c"], kind="stable").reset_index(drop=True)


def _fetch_ilo(flowRef: str, key: str, version: Optional[str] = "1.0",
               start: Optional[str] = None, end: Optional[str] = None) -> pd.DataFrame:
    """ILO SDMX fetcher: :func:`_fetch_sdmx` with ``providerId="ILO"``.

    Asks for version ``"1.0"`` unless the caller gives another, as R does
    (#471). ``sdmx1`` takes a version only inside ``flowRef``, and the
    agency is always ILO, so a short ``flowRef`` is sent as
    ``"ILO,<flowRef>,<version>"``. A ``flowRef`` with commas is sent as
    given, and ``version=None`` sends none, so ILO serves its latest.
    """
    if version is not None and "," not in flowRef:
        flowRef = f"ILO,{flowRef},{version}"
    return _fetch_sdmx(providerId="ILO", flowRef=flowRef, key=key,
                       start=start, end=end)


#: Options of ``pandas.read_csv`` that say how a file is laid out, not what
#: its cells mean.
_CSV_LAYOUT = ("sep", "delimiter", "header", "names", "usecols", "skiprows", "skipfooter", "nrows", "engine",
               "quotechar", "quoting", "doublequote", "escapechar", "comment", "encoding", "lineterminator")


def _cells_as_sent(source: Any, options: Mapping[str, Any], sep: str = ",") -> pd.DataFrame:
    """Read a fetched CSV or TSV with its cells as they were sent.

    What is frozen is then the source's own text, as in R and Stata, and the
    rules of ``dw_use`` for types and missing cells apply when the copy is
    read.  A caller who passes an option of ``pandas.read_csv`` about types or
    missing cells gets the rules of ``pandas``.
    """
    how: Dict[str, Any] = {} if "delimiter" in options else {"sep": sep}
    as_sent = all(k in _CSV_LAYOUT for k in options)
    if as_sent:
        how.update(dtype=str, keep_default_na=False, na_filter=False)
    x = pd.read_csv(source, **{**how, **options})
    if as_sent and isinstance(x, pd.DataFrame):
        x.attrs["dw_as_sent"] = True
    return x


def _cells_settled(x: Any, fetch_key: str, ext: str) -> Any:
    """What to freeze of a table whose cells are as they were sent.

    A CSV or TSV copy keeps them: the rules of ``dw_use`` apply when it is
    read.  A copy in a format that has types, such as ``parquet``, would hold
    every column as text, so the rules apply before it is written.
    """
    if not isinstance(x, pd.DataFrame) or not x.attrs.pop("dw_as_sent", False) or ext in ("csv", "tsv"):
        return x
    with tempfile.TemporaryDirectory(prefix="dw_fetch_") as d:
        f = str(Path(d) / f"{Path(fetch_key).name}.csv")
        _write_csv(x, f)
        return _read_csv(f, sep=",")


def _fetch_unsd_sdg(series_codes: Sequence[str],
                    endpoint: str = "https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV",
                    timeout: Optional[float] = None) -> pd.DataFrame:
    """UNSD SDG API fetcher.  POSTs form-encoded ``seriesCodes`` and parses CSV."""
    if isinstance(series_codes, str):
        series_codes = [series_codes]
    if not series_codes:
        raise ValueError(
            "[cso_toolkit.dw_api/_fetch_unsd_sdg] `series_codes` is empty.\n"
            "  Fix: pass at least one SDG series code, e.g. "
            "series_codes=[\"SL_DOM_TSPD\"]."
        )
    body = "&".join(f"seriesCodes={s}" for s in series_codes)
    resp = _http_call(
        "post", endpoint,
        data=body,
        headers={
            "Content-Type": "application/x-www-form-urlencoded",
            "Accept": "application/octet-stream",
        },
        timeout=timeout or 300,
    )
    text = _http_text(resp)
    try:
        return _cells_as_sent(io.StringIO(text), {})
    except pd.errors.ParserError as exc:
        raise RuntimeError(
            "[cso_toolkit.dw_api/_fetch_unsd_sdg] UNSD SDG API returned "
            "a body that pandas could not parse as CSV.\n"
            f"  Underlying error: {exc}\n"
            f"  First 300 chars: {text[:300]!r}\n"
            "  Fix: verify the series codes — bad codes sometimes yield "
            "an HTML error page instead of CSV."
        ) from exc


def _fetch_github_raw(owner_repo: str, ref: str = "main",
                      path: Optional[str] = None,
                      timeout: Optional[float] = None, **kwargs: Any) -> Any:
    """Pinned-commit ``raw.githubusercontent.com`` fetcher.

    Goes by the file extension: a ``.csv`` or ``.tsv`` is parsed into a table;
    anything else is returned as text, to be kept as it was sent.  Extra
    keyword arguments go to ``pandas.read_csv`` for a table; for a ``.json``
    they are options of ``json.loads``, which reads the frozen copy.
    """
    if path is None:
        raise ValueError(
            "[cso_toolkit.dw_api/_fetch_github_raw] `path` is required.\n"
            "  Fix: pass path=\"AU.csv\" (or similar) — the file path "
            "within the repo at the pinned ref."
        )
    url = f"https://raw.githubusercontent.com/{owner_repo}/{ref}/{path}"
    resp = _http_call("get", url, timeout=timeout or 60)
    ext = _ext_of(path)
    if ext == "json":
        return _json_text(resp, url, "github_raw")
    text = _http_text(resp)
    if ext not in ("csv", "tsv"):
        if kwargs:
            raise TypeError(f"a .{ext or 'txt'} file takes no reading option; got {', '.join(kwargs)}")
        return _FrozenText(text)
    try:
        return _cells_as_sent(io.StringIO(text), kwargs, sep="\t" if ext == "tsv" else ",")
    except (pd.errors.ParserError, ValueError) as exc:
        raise RuntimeError(
            "[cso_toolkit.dw_api/_fetch_github_raw] Could not parse the "
            f"response from {url} as {ext}.\n"
            f"  Underlying error: {type(exc).__name__}: {exc}\n"
            "  Fix: verify owner_repo / ref / path; a 404 sometimes "
            "returns an HTML error page instead of a clean body."
        ) from exc


def _fetch_http(url: str, headers: Optional[Mapping[str, str]] = None,
                timeout: Optional[float] = None) -> _FrozenText:
    """Generic HTTP GET returning the body as text."""
    return _FrozenText(_http_text(
        _http_call("get", url, headers=dict(headers or {}), timeout=timeout or 120)))


def _fetch_csv(url: str, timeout: Optional[float] = None, **kwargs: Any) -> pd.DataFrame:
    """Generic CSV-at-a-URL GET → parsed data frame.

    For flat CSV endpoints that ``github_raw`` (GitHub-only) and ``http``
    (the text) do not cover: SDMX REST-CSV, World Bank
    Data360 file URLs, ILOSTAT rplumber ``format=.csv``.  An ``http(s)``
    URL goes through the toolkit's HTTP wrapper, so network failures get
    the usual error envelope; anything else (a local path) is read
    directly.  Extra keyword arguments are passed to ``pandas.read_csv``,
    as R passes ``...`` to ``readr::read_csv``.
    """
    if str(url).lower().startswith(("http://", "https://")):
        resp = _http_call("get", url, timeout=timeout or 120)
        source: Any = io.StringIO(_http_text(resp))
    else:
        source = url
    try:
        return _cells_as_sent(source, kwargs)
    except (ValueError, pd.errors.ParserError) as exc:
        raise RuntimeError(
            f"[cso_toolkit.dw_api/_fetch_csv] Could not parse {_redact_url(str(url))} as CSV.\n"
            f"  Underlying error: {type(exc).__name__}: {exc}\n"
            "  Fix: check that the URL returns CSV (some endpoints return "
            "an HTML error page or JSON on bad parameters), and pass "
            "read_csv options such as sep= for non-comma files."
        ) from exc


def _fetch_json_get(url: str, timeout: Optional[float] = None, **_: Any) -> _FrozenText:
    """Generic JSON GET returning the text it was sent; the caller gets it
    parsed.  Extra keyword arguments are options of ``json.loads``, which
    reads the frozen copy."""
    return _json_text(_http_call("get", url, timeout=timeout or 120), url, "json_get")


#: Dispatch table mapping ``api`` argument to internal fetcher.
_DISPATCH = {
    "uis": _fetch_uis,
    "sdmx": _fetch_sdmx,
    "sdmx_codelist": _fetch_sdmx_codelist,
    "wb": _fetch_wb,
    "ilo": _fetch_ilo,
    "unsd_sdg": _fetch_unsd_sdg,
    "github_raw": _fetch_github_raw,
    "http": _fetch_http,
    "json_get": _fetch_json_get,
    "csv": _fetch_csv,
}
