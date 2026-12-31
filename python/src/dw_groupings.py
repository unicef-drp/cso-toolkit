"""dw_groupings and dw_aggregate_groupings — the one map of groups and countries.

Python sibling of ``r/R/dw_groupings.R`` and ``r/R/dw_aggregate_groupings.R``.

:func:`dw_groupings` reads ``country_region.csv`` of the Country and Region
Metadata release at a pinned commit and returns one row per group and member
country.  A group is a geographic region (a UNICEF or UN SDG region) or a
thematic set of countries (a World Bank income group, the small island
developing States); a grouping is one family of groups.

:func:`dw_aggregate_groupings` uses that map to append one aggregate row per
group to a country-level table, through :func:`dw_aggregate_data_v2`.

Source and pinning (as in R):

* The file is read from the frozen-file store, at
  ``<dw_frozen_root>/raw.githubusercontent.com/<repo>/<commit>/country_region.csv``,
  the layout ``dw_use(<url>)`` gives a frozen remote file.  ``dw_use()``
  refuses this file's URL (#552), so that it never freezes an unchecked copy
  at this path.
* The default commit is the release of 22 December 2026.  Its SHA-256 is
  recorded below and checked on every read.  A file of another commit is
  checked against the ``sha256`` of its provenance record, which it must have.
* A fetched file is checked against its commit before it is frozen: its git
  blob id must be the one GitHub gives for the file at that commit, and it is
  written into the provenance record as ``git_blob`` (#528).  Without GitHub's
  answer, a recorded release is still checked against its SHA-256, and any
  other commit stops.
* ``ref`` is a full commit hash, so that a pin cannot move and cannot be
  spelled two ways.  ``_state.dw_grouping_ref`` sets it for the session
  (R: ``options(dw.grouping_ref =)``).
* The repository is private.  In producer mode a missing file is fetched
  with the GitHub CLI or a token; in reviewer mode it must already be frozen.

R's ``dw_regions()``, the old name of ``dw_aggregate_groupings()``, was
removed in v0.20.0 (an R stub now stops with a message).  Python never had
that name.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Union

import pandas as pd

from . import _state
from ._deprecation import RENAMED_ARG, args_renamed, reviewer_no_overwrite
from .aggregate_data import dw_aggregate_data_v2
from .dw_io import _run_fetch, _url_to_frozen_path, _write_remote_provenance
from .dw_pop import _Default, _named, _pop_get, _pop_unnamed
from .dw_project import _sha256_file
from .dw_warnings import _record_of, _stop, _warn

__all__ = ["dw_groupings", "dw_aggregate_groupings"]

_REPO = "unicef-drp/Country-and-Region-Metadata-API-DB"
_FILE = "country_region.csv"
_DEFAULT_REF = "bcb388cbb101b21ae555e6a2222f6b1fefae6564"

#: Releases whose bytes are known: commit -> release date and SHA-256.
_RELEASES: Dict[str, Dict[str, str]] = {
    "bcb388cbb101b21ae555e6a2222f6b1fefae6564": {
        "date": "2026-12-22",
        "sha256": "d9934a4bfab107da38fc834dded06f0d70ccadbf79261bdbe178eb85b94037ca",
    },
    "efc7276f0592ef857caa4b2abd4cea10ff0d8c7f": {
        "date": "2026-11-07",
        "sha256": "74a5512441d7e2b7d6c2402ed978fbe30ea71f8894eaa2a9701a2f8ed6a928bd",
    },
}

_COLUMNS = ("is_latest", "unicef_root_code", "unicef_aggregate_code",
            "country_iso3", "native_aggregate_name", "native_country_name",
            "unicef_country_name")

#: dw_aggregate_data_v2's output columns, which `value` must not be named.
_AGGREGATE_META_COLS = ("Aggregate", "Pop_Covered", "Country_Coverage", "Total_Countries",
                        "Total_Population", "Data_Population", "Number_Affected")


def _say(fn: str, v: bool, msg: str) -> None:
    if v:
        print(f"[cso_toolkit.{fn}] {msg}")


def _dbg(fn: str, d: bool, msg: str) -> None:
    if d:
        print(f"[cso_toolkit.{fn}:debug] {msg}")


def _grouping_ref(ref: Optional[str] = None) -> str:
    """The commit to read: ``ref``, else ``_state.dw_grouping_ref``, else the default.

    Only a full commit hash is accepted, and it is returned in lower case.
    """
    if ref is None:
        ref = _state._get("dw_grouping_ref") or _DEFAULT_REF
    ok = isinstance(ref, str)
    if ok:
        ref = ref.lower()
        ok = re.fullmatch(r"[0-9a-f]{40}", ref) is not None
    if not ok:
        raise ValueError(
            "[cso_toolkit.dw_groupings] `ref` must be the full commit hash of a release "
            "(40 hexadecimal characters).\n"
            "  Fix: pass the full commit hash of a Country and Region Metadata release, not a "
            "branch, a tag or a short hash; or leave `ref` out to read the toolkit's default release."
        )
    return ref


def _flag(x: object, name: str, fn: str = "dw_groupings") -> bool:
    if not isinstance(x, bool):
        raise ValueError(
            f"[cso_toolkit.{fn}] `{name}` must be True or False.\n"
            f"  Fix: pass {name}=True or {name}=False."
        )
    return x


def _groupings_arg(groupings: object, fn: str) -> Optional[List[str]]:
    """``None``, or a non-empty list of grouping codes (a string counts as one)."""
    if groupings is None:
        return None
    if isinstance(groupings, str):
        groupings = [groupings]
    ok = isinstance(groupings, (list, tuple)) and len(groupings) > 0 and \
        all(isinstance(g, str) for g in groupings)
    if not ok:
        raise ValueError(
            f"[cso_toolkit.{fn}] `groupings` must be a list of grouping codes, or None.\n"
            "  Fix: pass, for example, groupings=\"WB_INCOME\", or leave it out "
            "for every grouping."
        )
    return list(groupings)


def _url(ref: str) -> str:
    return f"https://raw.githubusercontent.com/{_REPO}/{ref}/{_FILE}"


def _verify(path: Union[str, Path], ref: str, fetched: bool = False) -> str:
    """Raise unless a release file has the bytes it should have.

    A known release is checked against the SHA-256 recorded here.  A frozen
    file of any other commit is checked against the ``sha256`` of its
    provenance sidecar, and is refused when it has none.  ``fetched=True`` is
    for a file just downloaded and not yet frozen.
    """
    got = _sha256_file(path).lower()
    known = _RELEASES.get(ref)
    if known is not None:
        if got != known["sha256"] and fetched:
            raise _stop("COPY_DAMAGED", ValueError,
                f"[cso_toolkit.dw_groupings] The fetched file is not the release of {known['date']}, "
                "so it was not frozen.\n"
                f"  SHA-256 expected: {known['sha256']}\n"
                f"  SHA-256 found:    {got}\n"
                "  Fix: fetch again. If the hash differs again, something between this computer and "
                "GitHub changes the download (a proxy or a sign-in page): copy the frozen file and "
                "its .provenance.json from the deposit."
            )
        if got != known["sha256"]:
            raise _stop("COPY_DAMAGED", ValueError,
                f"[cso_toolkit.dw_groupings] The region file is not the release of {known['date']}.\n"
                f"  File: {path}\n"
                f"  SHA-256 expected: {known['sha256']}\n"
                f"  SHA-256 found:    {got}\n"
                "  Fix: delete the file and its .provenance.json, then fetch it again in producer "
                "mode, or copy the frozen file from the deposit.", path=path
            )
        return got
    if fetched:
        return got
    recorded = _record_of(path).get("sha256")
    if not isinstance(recorded, str) or not recorded:
        raise _stop("RECORD_NOT_READABLE", ValueError,
            "[cso_toolkit.dw_groupings] The region file has no provenance record to check it against.\n"
            f"  File: {path}\n"
            "  The toolkit records the SHA-256 of its default release only. A file of another commit "
            "is checked against the `sha256` in its .provenance.json, which is missing or cannot be "
            "read.\n"
            "  Fix: copy the file together with its .provenance.json from the deposit, or fetch it "
            "again in producer mode with overwrite=True.", path=path
        )
    if recorded.lower() != got:
        raise _stop("COPY_DAMAGED", ValueError,
            "[cso_toolkit.dw_groupings] The region file does not match its provenance record.\n"
            f"  File: {path}\n"
            f"  SHA-256 recorded: {recorded.lower()}\n"
            f"  SHA-256 found:    {got}\n"
            "  Fix: delete the file and its .provenance.json, then fetch it again in producer mode.", path=path
        )
    return got


def _layout_ok(path: Union[str, Path]) -> bool:
    """Does a file start with the header of ``country_region.csv``?"""
    try:
        with open(path, "rb") as f:
            first = f.readline().decode("utf-8", errors="replace")
    except OSError:
        return False
    return bool(first) and all(col in first for col in _COLUMNS)


def _download(ref: str, dest: Union[str, Path]) -> bool:
    """Fetch a release file from the private repository into ``dest``.

    Tries the public URL (it answers once the repository is public), then the
    GitHub CLI, then a token in ``GH_TOKEN``, ``GITHUB_TOKEN`` or
    ``GITHUB_PAT``.  A route counts only when it leaves a file that starts with
    the release's header.  Returns ``True`` when ``dest`` holds the file.
    """
    dest = Path(dest)
    api_path = f"repos/{_REPO}/contents/{_FILE}?ref={ref}"

    def got_file() -> bool:
        return dest.is_file() and dest.stat().st_size > 0 and _layout_ok(dest)

    ok = False
    try:
        urllib.request.urlretrieve(_url(ref), dest)  # noqa: S310 (fixed https URL)
        ok = got_file()
    except Exception:  # noqa: BLE001 -- any failure passes the turn to the next route
        ok = False
    if not ok and shutil.which("gh"):
        try:
            with open(dest, "wb") as out:
                status = subprocess.run(
                    ["gh", "api", "-H", "Accept: application/vnd.github.raw", api_path],
                    stdout=out, stderr=subprocess.DEVNULL, check=False,
                ).returncode
            ok = status == 0 and got_file()
        except OSError:
            ok = False
    if not ok:
        token = next((os.environ[k] for k in ("GH_TOKEN", "GITHUB_TOKEN", "GITHUB_PAT")
                      if os.environ.get(k)), None)
        if token:
            req = urllib.request.Request(
                f"https://api.github.com/{api_path}",
                headers={"Authorization": f"Bearer {token}",
                         "Accept": "application/vnd.github.raw"},
            )
            try:
                with urllib.request.urlopen(req) as resp, open(dest, "wb") as out:  # noqa: S310
                    if resp.status == 200:
                        shutil.copyfileobj(resp, out)
                ok = got_file()
            except Exception:  # noqa: BLE001
                ok = False
    return ok


def _git_blob_id(path: Union[str, Path]) -> str:
    """Git blob id of a file, as ``git hash-object`` computes it.

    The SHA-1 of ``blob <size>``, a zero byte, then the file's bytes.  A
    commit's tree names each of its files by this id, so the id ties the bytes
    to the commit.
    """
    data = Path(path).read_bytes()
    return hashlib.sha1(b"blob %d\0" % len(data) + data, usedforsecurity=False).hexdigest()


def _blob_from_answer(text: Union[str, bytes]) -> Optional[str]:
    """The git blob id in an answer of GitHub's contents API, or ``None``.

    GitHub's answer for a file carries the file's blob id as ``sha``, also when
    the file is too large for its content to be sent inline.  An answer that is
    not about a file, or whose ``sha`` is not a lower-case 40-character hash,
    gives ``None``.
    """
    try:
        x = json.loads(text)
    except (TypeError, ValueError):
        return None
    if not isinstance(x, dict) or x.get("type") != "file":
        return None
    sha = x.get("sha")
    return sha if isinstance(sha, str) and re.fullmatch(r"[0-9a-f]{40}", sha) else None


def _remote_blob(ref: str) -> Optional[str]:
    """Ask GitHub for the git blob id of the release file at a commit.

    Routes like the fetch's: the API without a token (it answers once the
    repository is public), the GitHub CLI, then a token in ``GH_TOKEN``,
    ``GITHUB_TOKEN`` or ``GITHUB_PAT``.  Returns the id, or ``None`` when no
    route gives one.
    """
    api_path = f"repos/{_REPO}/contents/{_FILE}?ref={ref}"
    url = f"https://api.github.com/{api_path}"
    blob = None
    try:
        with urllib.request.urlopen(url) as resp:  # noqa: S310 (fixed https URL)
            if resp.status == 200:
                blob = _blob_from_answer(resp.read())
    except Exception:  # noqa: BLE001 -- any failure passes the turn to the next route
        blob = None
    if blob is None and shutil.which("gh"):
        try:
            out = subprocess.run(["gh", "api", api_path], capture_output=True, check=False)
            if out.returncode == 0:
                blob = _blob_from_answer(out.stdout)
        except OSError:
            blob = None
    if blob is None:
        token = next((os.environ[k] for k in ("GH_TOKEN", "GITHUB_TOKEN", "GITHUB_PAT")
                      if os.environ.get(k)), None)
        if token:
            req = urllib.request.Request(
                url,
                headers={"Authorization": f"Bearer {token}",
                         "Accept": "application/vnd.github+json"},
            )
            try:
                with urllib.request.urlopen(req) as resp:  # noqa: S310
                    if resp.status == 200:
                        blob = _blob_from_answer(resp.read())
            except Exception:  # noqa: BLE001
                blob = None
    return blob


def _check_commit(path: Union[str, Path], ref: str, remote: Optional[str], frozen: str) -> Optional[str]:
    """Raise unless a fetched release file is the file of its commit.

    Compares the git blob id of the fetched bytes with ``remote``, the id GitHub
    gives for the file at ``ref``.  With no id from GitHub (``remote=None``), a
    commit whose SHA-256 is recorded here goes on to that check, and any other
    commit stops.  Returns the blob id when the file was checked against its
    commit, else ``None``.
    """
    if remote is None:
        if ref in _RELEASES:
            return None
        raise RuntimeError(
            f"[cso_toolkit.dw_groupings] The fetched file could not be checked against commit {ref}, "
            "so it was not frozen: no route returned the file's git blob id.\n"
            "  A commit whose SHA-256 the toolkit does not record is checked against the commit "
            "itself, which needs GitHub's answer for the file.\n"
            "  Fix: any one of\n"
            "   1. Sign in to the GitHub CLI (`gh auth login`) with an account that can read the "
            "repository.\n"
            "   2. Set GH_TOKEN to a token that can read it.\n"
            f"   3. Copy the frozen file and its .provenance.json from the deposit to: {frozen}"
        )
    got = _git_blob_id(path)
    if got != remote:
        raise _stop("COPY_DAMAGED", ValueError,
            f"[cso_toolkit.dw_groupings] The fetched file is not the file of commit {ref}, "
            "so it was not frozen.\n"
            f"  Git blob id at the commit: {remote}\n"
            f"  Git blob id of the file:   {got}\n"
            "  Fix: fetch again. If the id differs again, something between this computer and "
            "GitHub changes the download (a proxy or a sign-in page): copy the frozen file and "
            "its .provenance.json from the deposit."
        )
    return got


def _file(ref: str, overwrite: bool = False, v: bool = True, d: bool = False) -> str:
    """Path of the frozen release file, fetching it once in producer mode."""
    url = _url(ref)
    frozen = _url_to_frozen_path(url)
    mode = _state._mode("dw_groupings")
    _dbg("dw_groupings", d, f"frozen file: {frozen}")
    if Path(frozen).is_file() and not overwrite:
        _verify(frozen, ref)
        _run_fetch("dw_groupings", frozen, "frozen", url=url)
        return frozen
    if mode in ("reviewer", "publisher"):
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_groupings] {mode.capitalize()} mode forbids fetching from the network.\n"
            f"  Missing frozen copy: {frozen}\n"
            "  Fix:\n"
            "   1. If the path above is wrong, set `dw_frozen_root` in your profile "
            "(_state.configure(dw_frozen_root='<your-canonical-frozen-path>')).\n"
            "   2. Otherwise, a producer must call dw_groupings() once and deposit the frozen file "
            "and its .provenance.json."
        )
    fd, tmp = tempfile.mkstemp(suffix=".csv")
    os.close(fd)
    try:
        _say("dw_groupings", v, f"fetching the region release at {ref}")
        if not _download(ref, tmp) or not _layout_ok(tmp):
            raise _stop("SOURCE_NO_ANSWER", RuntimeError,
                f"[cso_toolkit.dw_groupings] Could not fetch the region release ({_REPO} at {ref}): "
                f"no route returned a file with the header of {_FILE}.\n"
                "  The repository is private, so the fetch needs your GitHub access.\n"
                "  Fix: any one of\n"
                "   1. Sign in to the GitHub CLI (`gh auth login`) with an account that can read the "
                "repository.\n"
                "   2. Set GH_TOKEN to a token that can read it.\n"
                f"   3. Copy the frozen file and its .provenance.json from the deposit to: {frozen}"
            )
        blob = _check_commit(tmp, ref, _remote_blob(ref), frozen)
        if blob is not None:
            _dbg("dw_groupings", d, f"git blob id {blob} is the commit's")
        _verify(tmp, ref, fetched=True)
        try:
            Path(frozen).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(tmp, frozen)
        except OSError as exc:
            raise OSError(
                "[cso_toolkit.dw_groupings] Could not write the frozen region file.\n"
                f"  Path: {frozen}\n"
                f"  Error: {exc}\n"
                "  Fix: check that the folder is writable, or set `dw_frozen_root` to one that is."
            ) from exc
    finally:
        try:
            os.remove(tmp)
        except OSError:
            pass
    sidecar = _write_remote_provenance(url, frozen,
                                       extra={"git_blob": blob} if blob is not None else None)
    _say("dw_groupings", v, f"frozen to {frozen}; deposit it with {Path(sidecar).name} "
                           "so that later runs read the same bytes")
    _run_fetch("dw_groupings", frozen, "fetched", url=url)
    return frozen


def _unique(values) -> list:
    """Unique values in order of first appearance (R's unique())."""
    return list(dict.fromkeys(values))


def _derive(x: pd.DataFrame) -> pd.DataFrame:
    """Fill the three gaps of the release by rule and mark the rows ``derived``."""
    x = x.copy()
    x["derived"] = False

    def member(code: str) -> list:
        return list(x.loc[(x["GROUP"] == code) & (x["REF_AREA"] != ""), "REF_AREA"])

    # 1. The Sahrawi Republic has no ISO3 code in the release.  The name is
    #    matched loosely, so a respelling does not switch the rule off.
    esh = ((x["GROUPING"] == "AU_AFRICA") & (x["REF_AREA"] == "") & (x["GROUP"] != "")
           & x["country_name"].str.lower().str.contains("sahrawi|western sahara", regex=True))
    for i in x.index[esh]:
        if "ESH" not in member(x.at[i, "GROUP"]):
            x.at[i, "REF_AREA"] = "ESH"
            x.at[i, "derived"] = True
    extra = []
    # 2. AU_AFRICA: every member of the African Union regions.
    if not member("AU_AFRICA"):
        au = _unique(x.loc[(x["GROUPING"] == "AU_AFRICA") & (x["REF_AREA"] != "")
                           & (x["GROUP"] != ""), "REF_AREA"])
        if au:
            extra.append(pd.DataFrame({
                "GROUPING": "AU_AFRICA", "GROUP": "AU_AFRICA", "GROUP_NAME": "African Union",
                "REF_AREA": au, "country_name": "", "derived": True}))
    # 3. Oceania without Australia and New Zealand, in Oceania's grouping.
    if not member("UNSDG_OCEANIAexAUSNZL"):
        oceania = _unique(member("UNSDG_OCEANIA"))
        ausnzl = _unique(member("UNSDG_AUSTRALIANEWZEALAND"))
        rest = [c for c in oceania if c not in set(ausnzl)]
        if rest and ausnzl:
            grouping = sorted(set(x.loc[(x["GROUP"] == "UNSDG_OCEANIA") & (x["REF_AREA"] != ""),
                                        "GROUPING"]))[0]
            extra.append(pd.DataFrame({
                "GROUPING": grouping, "GROUP": "UNSDG_OCEANIAexAUSNZL",
                "GROUP_NAME": "Oceania (excluding Australia and New Zealand)",
                "REF_AREA": rest, "country_name": "", "derived": True}))
    if extra:
        x = pd.concat([x, *extra], ignore_index=True)
    return x


def _one_name(x: pd.DataFrame) -> pd.Series:
    """One name per group: the words a group's several names share at the start."""
    def pick(names) -> str:
        names = _unique(n for n in names if n)
        if not names:
            return ""
        if len(names) == 1:
            return names[0]
        words = [n.split(" ") for n in names]
        k = 0
        while k < min(len(w) for w in words) and len({w[k] for w in words}) == 1:
            k += 1
        return " ".join(words[0][:k])

    chosen = {key: pick(g["GROUP_NAME"])
              for key, g in x.groupby(["GROUPING", "GROUP"], sort=False)}
    return pd.Series([chosen[(a, b)] for a, b in zip(x["GROUPING"], x["GROUP"])], index=x.index)


def _country_names(code: pd.Series, name: pd.Series) -> Dict[str, str]:
    """One UNICEF name per country code; the first in byte order, with a warning, if several."""
    name = name.str.strip()
    keep = (code != "") & (name != "")
    by_code: Dict[str, set] = {}
    for c, n in zip(code[keep], name[keep]):
        by_code.setdefault(c, set()).add(n)
    several = sorted(c for c, ns in by_code.items() if len(ns) > 1)
    if several:
        _warn(
            "GROUP_SEVERAL_NAMES", "dw_groupings",
            f"{len(several)} country code(s) have more than one UNICEF name in this release: "
            f"{', '.join(several[:10])}",
            why="one name is needed for each country, so the first in byte order is used.",
            fix="read a commit of the release that gives each country one unicef_country_name, "
                "or report the rows to the release's maintainers.",
        )
    return {c: sorted(ns)[0] for c, ns in by_code.items()}


def dw_groupings(
    groupings: Optional[Union[str, Sequence[str]]] = None,
    ref: Optional[str] = None,
    derive: bool = True,
    overwrite: bool = False,
    verbose: Optional[bool] = None,
    debug: Optional[bool] = None,
    *,
    refresh: Any = RENAMED_ARG,
) -> pd.DataFrame:
    """The groups of countries of the Country and Region Metadata release.

    Returns one row per group and member country, for every grouping of the
    release: UNICEF reporting and programme regions, UN SDG regions, the
    regional commissions, World Bank regions and income groups, WHO, UNFPA
    and African Union regions, and others.  Every sector aggregates with this
    one map, so that a group means the same countries in every output.

    The map is read from ``country_region.csv`` at a pinned commit of the
    release repository, kept in the frozen-file store at
    ``<dw_frozen_root>/raw.githubusercontent.com/<repository>/<commit>/country_region.csv``
    with a ``.provenance.json`` beside it.  The default is the release of
    22 December 2026, whose SHA-256 is checked on every read; a file of another
    commit is checked against its provenance record and refused without one.
    The repository is private: in producer mode a missing file is fetched with
    the GitHub CLI (``gh``) or a token in ``GH_TOKEN``, ``GITHUB_TOKEN`` or
    ``GITHUB_PAT``; in reviewer mode it must already be frozen.  Reviewer mode
    alone forbids the fetch; ``dw_apis_allowed`` is not consulted.

    A fetched file is checked against its commit before it is frozen: its git
    blob id, the SHA-1 that names the file in the commit's tree, must be the one
    GitHub gives for ``country_region.csv`` at that commit, and it is written
    into the provenance record as ``git_blob``.  When no route gives that id, a
    release whose SHA-256 the toolkit records is still checked against it, and
    any other commit stops, with nothing frozen.  This is why :func:`dw_use`
    refuses the file's URL, at any ref and in every mode, and names this
    function: it would freeze the file at the same path without the check.

    Only current memberships (``is_latest``) with a group code and an ISO3
    code are kept.  ``GROUP_NAME`` is one name per group: where the release
    names a group differently on different rows, it is the words those names
    share at the start.  ``REF_AREA_NAME`` is the country's
    ``unicef_country_name``, one per ISO3 code, or ``""``.

    With ``derive=True``, three gaps of the release are filled by rule and the
    rows marked ``derived``: ``ESH`` joins ``AU_NORTHERN_AFRICA``;
    ``AU_AFRICA`` is the union of the African Union regions;
    ``UNSDG_OCEANIAexAUSNZL`` is ``UNSDG_OCEANIA`` without the members of
    ``UNSDG_AUSTRALIANEWZEALAND``.  Each rule applies only while the release
    gives the group or the member no ISO3 code.

    Parameters
    ----------
    groupings
        Grouping code(s) to keep (for example ``"WB_INCOME"``), or
        ``None`` (default) for every grouping.
    ref
        Full commit hash (40 hexadecimal characters) of the release to read.
        ``None`` (default) reads ``_state.dw_grouping_ref``, else the
        toolkit's default release.
    derive
        Fill the three gaps described above.  Default ``True``.
    overwrite
        In producer mode, fetch the file again and replace the frozen copy.
        Default ``False``.  A reviewer session stops.
    verbose, debug
        Progress and troubleshooting messages; ``None`` follows
        :func:`dw_verbosity`.
    refresh
        Renamed ``overwrite`` in v0.21.0; using it raises an error.

    Returns
    -------
    pd.DataFrame
        One row per group and member country, sorted by grouping, group and
        country: ``GROUPING``, ``GROUP``, ``GROUP_NAME``, ``REF_AREA``,
        ``REF_AREA_NAME`` and ``derived``.

    Examples
    --------
    A made-up release with one grouping, frozen in a temporary folder (the real
    release is fetched once in producer mode and deposited):

    >>> import hashlib, json, tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state
    >>> root, ref = Path(tempfile.mkdtemp()), "a" * 40
    >>> f = (root / "raw.githubusercontent.com" / "unicef-drp"
    ...      / "Country-and-Region-Metadata-API-DB" / ref / "country_region.csv")
    >>> f.parent.mkdir(parents=True)
    >>> pd.DataFrame({"is_latest": "True", "unicef_root_code": "MY_REGIONS",
    ...               "unicef_aggregate_code": ["NORTH", "NORTH", "SOUTH"],
    ...               "country_iso3": ["BFA", "MLI", "NER"],
    ...               "native_aggregate_name": ["North", "North", "South"],
    ...               "native_country_name": "",
    ...               "unicef_country_name": ["Burkina Faso", "Mali", "Niger"]}).to_csv(f, index=False)
    >>> _ = Path(f"{f}.provenance.json").write_text(
    ...     json.dumps({"sha256": hashlib.sha256(f.read_bytes()).hexdigest()}))
    >>> _state.configure(dw_frozen_root=str(root), dw_grouping_ref=ref)
    >>> print(dw_groupings(verbose=False).to_string(index=False))
      GROUPING GROUP GROUP_NAME REF_AREA REF_AREA_NAME  derived
    MY_REGIONS NORTH      North      BFA  Burkina Faso    False
    MY_REGIONS NORTH      North      MLI          Mali    False
    MY_REGIONS SOUTH      South      NER         Niger    False

    With the default release:

    >>> groupings_map = dw_groupings()                         # doctest: +SKIP
    >>> income = dw_groupings("WB_INCOME")                     # doctest: +SKIP
    >>> as_released = dw_groupings(derive=False)               # doctest: +SKIP

    With a release pinned by its full commit hash, here the release of
    7 November 2026 (the default before v0.19.1), the groups stay the same when
    the toolkit's default moves:

    >>> nov = "efc7276f0592ef857caa4b2abd4cea10ff0d8c7f"
    >>> income_nov = dw_groupings("WB_INCOME", ref=nov)        # doctest: +SKIP

    or, for every later call:

    >>> _state.configure(dw_grouping_ref=nov)                  # doctest: +SKIP
    """
    args_renamed("dw_groupings", {"refresh": "overwrite"}, {"refresh": refresh})
    v, d = _state._vd(verbose, debug)
    groupings = _groupings_arg(groupings, "dw_groupings")
    derive = _flag(derive, "derive")
    overwrite = _flag(overwrite, "overwrite")
    reviewer_no_overwrite("dw_groupings", "the frozen region release", overwrite)
    ref = _grouping_ref(ref)
    path = _file(ref, overwrite=overwrite, v=v, d=d)

    raw = pd.read_csv(path, dtype=str, keep_default_na=False, na_filter=False, encoding="utf-8")
    lacking = [c for c in _COLUMNS if c not in raw.columns]
    if lacking:
        raise ValueError(
            f"[cso_toolkit.dw_groupings] The region file lacks recognised columns: {', '.join(lacking)}\n"
            f"  Got: {', '.join(map(str, list(raw.columns)[:12]))}\n"
            "  Fix: read a commit of the release whose country_region.csv has these columns: "
            f"{', '.join(_COLUMNS)}."
        )
    n_rows = len(raw)
    raw = raw[raw["is_latest"].str.strip().str.lower() == "true"]
    n_current = len(raw)
    # One name per country, over every grouping, so `groupings` does not change it.
    country_names = _country_names(raw["country_iso3"], raw["unicef_country_name"])
    x = pd.DataFrame({
        "GROUPING": raw["unicef_root_code"].to_numpy(),
        "GROUP": raw["unicef_aggregate_code"].to_numpy(),
        "GROUP_NAME": raw["native_aggregate_name"].to_numpy(),
        "REF_AREA": raw["country_iso3"].to_numpy(),
        "country_name": raw["native_country_name"].to_numpy(),
    })
    if derive:
        x = _derive(x)
    else:
        x["derived"] = False
    x = x[(x["GROUP"] != "") & (x["REF_AREA"] != "")]
    if x.empty:
        raise ValueError(
            "[cso_toolkit.dw_groupings] The region file has no current membership.\n"
            f"  Rows: {n_rows}. Rows with is_latest = True: {n_current}. Of those, rows with a group "
            "code and an ISO3 code: 0.\n"
            "  Fix: read a commit of the release whose country_region.csv marks its current rows "
            "with is_latest = True and gives them unicef_aggregate_code and country_iso3."
        )
    x = x.assign(GROUP_NAME=_one_name(x))
    # One row per grouping, group and country, sorted by code point (byte order
    # in UTF-8), so the order does not depend on the locale.
    x = x.sort_values(["GROUPING", "GROUP", "REF_AREA"], kind="stable")
    x = x.drop_duplicates(["GROUPING", "GROUP", "REF_AREA"], keep="first")

    if groupings is not None:
        have = set(x["GROUPING"])
        unknown = [g for g in groupings if g not in have]
        if unknown:
            raise ValueError(
                f"[cso_toolkit.dw_groupings] Unknown grouping(s): {', '.join(unknown)}\n"
                f"  Groupings of this release: {', '.join(sorted(have))}\n"
                "  Fix: pass one or more of the groupings listed above, or None for all of them."
            )
        x = x[x["GROUPING"].isin(groupings)]
    # The derived rows take the name of the country's other rows.
    x = x.assign(REF_AREA_NAME=[country_names.get(c, "") for c in x["REF_AREA"]])
    out = x[["GROUPING", "GROUP", "GROUP_NAME", "REF_AREA", "REF_AREA_NAME", "derived"]]
    out = out.astype({"derived": bool}).reset_index(drop=True)
    n_groups = out["GROUP"].nunique()
    n_derived = int(out["derived"].sum())
    _say("dw_groupings", v,
         f"returned {n_groups} groups in {out['GROUPING'].nunique()} groupings ({len(out)} memberships"
         + (f"; {n_derived} derived by rule" if n_derived else "") + ")")
    return out


def _population(working: pd.DataFrame, d: bool, source: str,
                type: str) -> "tuple[pd.DataFrame, str, List[int], List[int]]":
    """Merge the population into ``working`` by the rules of :func:`dw_pop`.

    Returns it, the weight column, the years for which each country has its
    latest population, and the years that have a projection.
    """
    def pop_of(year: Any = None, types: Sequence[str] = ("estimate",)) -> pd.DataFrame:
        return _pop_get("dw_aggregate_groupings", source, year, type=list(types), strict=False)

    late: List[int] = []
    ahead: List[int] = []
    w = "__cso_population"
    if "TIME_PERIOD" in working.columns:
        tp = pd.to_numeric(working["TIME_PERIOD"], errors="coerce")
        years = sorted({int(y) for y in tp.dropna()})
        pop_exact = pop_of(years, ("estimate", "projection") if type == "projection" else ("estimate",)) if years else \
            pd.DataFrame(columns=["REF_AREA", "TIME_PERIOD", "OBS_VALUE"])
        # A (country, year) without a published population takes the
        # country's latest year, so the merge still attaches a denominator.
        latest = pop_of()[["REF_AREA", "OBS_VALUE"]]
        late = sorted(set(years) - set(pop_exact["TIME_PERIOD"].astype(int)))
        if "TYPE" in pop_exact.columns:
            ahead = sorted(set(pop_exact.loc[pop_exact["TYPE"] == "projection", "TIME_PERIOD"].astype(int)))
        have = set(zip(pop_exact["REF_AREA"], pop_exact["TIME_PERIOD"].astype(int)))
        wanted = [(c, y) for c in _unique(working["REF_AREA"]) for y in years if (c, y) not in have]
        filled = pd.DataFrame(wanted, columns=["REF_AREA", "TIME_PERIOD"]).merge(
            latest, on="REF_AREA", how="left")
        pop = pd.concat([pop_exact[["REF_AREA", "TIME_PERIOD", "OBS_VALUE"]], filled],
                        ignore_index=True)
        pop = pop.drop_duplicates(["REF_AREA", "TIME_PERIOD"])
        pop = pop.rename(columns={"TIME_PERIOD": "__cso_tp", "OBS_VALUE": w})
        pop["__cso_tp"] = pop["__cso_tp"].astype("Int64")
        working = working.assign(__cso_tp=tp.astype("Int64"))
        working = working.merge(pop, on=["REF_AREA", "__cso_tp"], how="left").drop(columns="__cso_tp")
    else:
        pop = pop_of()[["REF_AREA", "OBS_VALUE"]].rename(columns={"OBS_VALUE": w})
        working = working.merge(pop, on="REF_AREA", how="left")
    _dbg("dw_aggregate_groupings", d, f"population attached to {int(working[w].notna().sum())} "
                                      f"of {len(working)} rows")
    return working, w, late, ahead


def dw_aggregate_groupings(
    data: pd.DataFrame,
    value: str,
    weight: str = "population",
    method: str = "weighted_mean",
    groupings: Optional[Union[str, Sequence[str]]] = None,
    by: Union[str, Sequence[str]] = ("INDICATOR", "TIME_PERIOD"),
    overwrite: bool = False,
    verbose: Optional[bool] = None,
    debug: Optional[bool] = None,
    ref: Optional[str] = None,
    pop_source: str = _Default("un"),
    pop_type: str = _Default("projection"),
    *,
    refresh_metadata: Any = RENAMED_ARG,
) -> pd.DataFrame:
    """Group aggregates appended to a country-level table.

    Takes the map of groups and member countries from :func:`dw_groupings`,
    computes the aggregate of ``data`` for each group via
    :func:`dw_aggregate_data_v2`, and returns the input rows with the group rows
    appended.  By default every grouping of the release is aggregated, with
    the three derived groups :func:`dw_groupings` documents; a country counts
    once in each group it belongs to.  Pass ``groupings`` when one grouping is
    all that is needed: every grouping is several times slower on a large
    table.

    With ``weight="population"`` (the default), the weights are the total
    population by the rules of :func:`dw_pop`, merged by ``REF_AREA`` and
    ``TIME_PERIOD``, or by ``REF_AREA`` alone when ``data`` has no
    ``TIME_PERIOD``.  They are the UN's by default, and ``pop_source="wb"``
    takes the World Bank's, as up to v0.24.0.  The years after the UN's
    latest estimate take its medium projection, and the note ``POP_OPTIONS``
    names them.  With ``pop_type="estimate"`` they take the country's latest
    estimate instead, and so does any year without a population of its own.
    Any other string names a weight column already in ``data``.

    The release fetch follows the rule of a frozen remote file: reviewer mode
    alone forbids it, and ``dw_apis_allowed`` is not consulted (it still is
    for the population denominators).

    Parameters
    ----------
    data
        Country-level frame with ``REF_AREA`` (ISO3), the ``value`` column
        and every column in ``by``.
    value
        Column to aggregate.  Must not be one of dw_aggregate_data_v2's output
        names (``Aggregate``, ``Pop_Covered``, ...).
    weight
        ``"population"`` (default) or the name of a weight column in ``data``.
    method
        Aggregation method passed to :func:`dw_aggregate_data_v2`.
    groupings
        Grouping code(s) to aggregate to, or ``None`` (default) for every
        grouping of the release.
    by
        Columns that survive the aggregate inside each group.  Default
        ``("INDICATOR", "TIME_PERIOD")``.
    overwrite
        In producer mode, fetch the release file again and replace the frozen
        copy.  Default ``False``.  A reviewer session stops.
    verbose, debug
        Progress and troubleshooting messages; ``None`` follows
        :func:`dw_verbosity`.
    ref
        Full commit hash of the release to read; ``None`` (default) as in
        :func:`dw_groupings`.
    pop_source
        ``"un"`` (default) or ``"wb"``: whose population
        ``weight="population"`` takes.
    pop_type
        What the years after the UN's latest estimate take: ``"projection"``
        (default), the UN's medium projection for that year, or
        ``"estimate"``, the country's latest estimate.  The World Bank has no
        projections, so with ``pop_source="wb"`` it is ``"estimate"``.
    refresh_metadata
        Renamed ``overwrite`` in v0.21.0; using it raises an error.

    Returns
    -------
    pd.DataFrame
        The rows of ``data``, unchanged and first, then one row per group and
        ``by`` tuple, with the group code in ``REF_AREA``, the aggregate in the
        ``value`` column and dw_aggregate_data_v2's coverage columns.

    Examples
    --------
    A made-up release with one grouping, frozen in a temporary folder:

    >>> import hashlib, json, tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import _state
    >>> root, ref = Path(tempfile.mkdtemp()), "a" * 40
    >>> f = (root / "raw.githubusercontent.com" / "unicef-drp"
    ...      / "Country-and-Region-Metadata-API-DB" / ref / "country_region.csv")
    >>> f.parent.mkdir(parents=True)
    >>> pd.DataFrame({"is_latest": "True", "unicef_root_code": "MY_REGIONS",
    ...               "unicef_aggregate_code": ["NORTH", "NORTH", "SOUTH"],
    ...               "country_iso3": ["BFA", "MLI", "NER"],
    ...               "native_aggregate_name": ["North", "North", "South"],
    ...               "native_country_name": "",
    ...               "unicef_country_name": ["Burkina Faso", "Mali", "Niger"]}).to_csv(f, index=False)
    >>> _ = Path(f"{f}.provenance.json").write_text(
    ...     json.dumps({"sha256": hashlib.sha256(f.read_bytes()).hexdigest()}))
    >>> _state.configure(dw_frozen_root=str(root), dw_grouping_ref=ref)
    >>> national = pd.DataFrame({"REF_AREA": ["BFA", "MLI", "NER"], "INDICATOR": "X",
    ...                          "TIME_PERIOD": 2022, "OBS_VALUE": [10.0, 20.0, 30.0],
    ...                          "w": [1.0, 3.0, 2.0]})
    >>> out = dw_aggregate_groupings(national, value="OBS_VALUE", weight="w", verbose=False)
    >>> print(out[["REF_AREA", "OBS_VALUE"]].to_string(index=False))
    REF_AREA  OBS_VALUE
         BFA       10.0
         MLI       20.0
         NER       30.0
       NORTH       17.5
       SOUTH       30.0

    With the default release and the UN's population as weights, then with the
    World Bank's, as up to v0.24.0:

    >>> out = dw_aggregate_groupings(national, value="OBS_VALUE",
    ...                              pop_source="un")                       # doctest: +SKIP
    >>> before = dw_aggregate_groupings(national, value="OBS_VALUE",
    ...                                 pop_source="wb")                    # doctest: +SKIP
    >>> income = dw_aggregate_groupings(national, value="OBS_VALUE",
    ...                                 groupings="WB_INCOME")              # doctest: +SKIP
    """
    fn = "dw_aggregate_groupings"
    args_renamed(fn, {"refresh_metadata": "overwrite"}, {"refresh_metadata": refresh_metadata})
    v, d = _state._vd(verbose, debug)
    groupings = _groupings_arg(groupings, fn)
    overwrite = _flag(overwrite, "overwrite", fn=fn)
    reviewer_no_overwrite(fn, "the frozen region release", overwrite)
    by = [by] if isinstance(by, str) else list(by)
    scope = "every grouping" if groupings is None else ", ".join(groupings)
    scope_any = "any grouping" if groupings is None else f"grouping(s) {scope}"
    _say(fn, v, f"aggregating value={value} | groupings={scope} | method={method}")

    if not isinstance(data, pd.DataFrame):
        raise TypeError(
            f"[cso_toolkit.{fn}] `data` must be a data frame.\n"
            "  Fix: pass the frame returned by your sector pipeline (e.g. dw_use(...))."
        )
    required = _unique(["REF_AREA", value, *by])
    missing = [c for c in required if c not in data.columns]
    if missing:
        raise ValueError(
            f"[cso_toolkit.{fn}] Missing required column(s): {', '.join(missing)}\n"
            f"  Data columns: {', '.join(map(str, list(data.columns)[:10]))}\n"
            "  Fix: ensure your frame has REF_AREA (ISO3), the column named in `value=`, and every "
            "column listed in `by=`."
        )
    if value in _AGGREGATE_META_COLS:
        raise ValueError(
            f"[cso_toolkit.{fn}] `value=\"{value}\"` collides with an dw_aggregate_data_v2 metadata "
            "column.\n"
            f"  Reserved names: {', '.join(_AGGREGATE_META_COLS)}\n"
            f"  Fix: rename the value column on your input frame before calling {fn}(), then pass "
            "the new name as `value=`."
        )

    # 1. Map of groups and countries: the pinned release, the same for every sector.
    region_map = dw_groupings(groupings=groupings, ref=ref, overwrite=overwrite,
                              verbose=v, debug=d)
    n_groupings = region_map.groupby("GROUP")["GROUPING"].nunique()
    shared = list(n_groupings.index[n_groupings > 1])
    if shared:
        raise ValueError(
            f"[cso_toolkit.{fn}] {len(shared)} group code(s) belong to more than one grouping of "
            f"this release: {', '.join(shared[:10])}\n"
            "  One code would then stand for two sets of countries.\n"
            "  Fix: pass `groupings` with the one grouping to aggregate to."
        )
    region_map = region_map[["REF_AREA", "GROUP"]].drop_duplicates()

    # 2. Weight column.
    working = data
    if weight == "population":
        pop_source, pop_type = _named(pop_source), _named(pop_type)
        source = pop_source or "un"
        # The World Bank source has no projections.
        kind = pop_type or ("estimate" if source == "wb" else "projection")
        if kind not in ("estimate", "projection"):
            raise ValueError(
                f'[cso_toolkit.{fn}] `pop_type` must be "projection" or "estimate".\n'
                '  Fix: pass pop_type = "estimate" to give the years after the last estimate each country\'s '
                'latest estimate.')
        working, weight_col, late, ahead = _population(working, d, source, kind)
        _warn("POP_OPTIONS", fn,
              f"weight=population; pop_source={source}{' (default)' if pop_source is None else ''}; "
              f"pop_type={kind}{' (default)' if pop_type is None else ''}"
              + ("; scenario=medium (default); projected years: " + (",".join(map(str, ahead)) or "none")
                 if kind == "projection" else "")
              + (f"; for {','.join(map(str, late))} each country has its latest population" if late else "") + ".",
              "The averages depend on these weights.",
              "Nothing to fix. Name an option in the call to choose another value.")
        if pop_source is None:
            _pop_unnamed(fn, "pop_source")
    else:
        if weight not in working.columns:
            raise ValueError(
                f"[cso_toolkit.{fn}] Weight column '{weight}' not in data.\n"
                f"  Available: {', '.join(map(str, list(working.columns)[:10]))}\n"
                "  Fix: pass `weight=\"population\"` for the population of each country, or name an existing "
                "column."
            )
        weight_col = weight

    # 3. Join data to the map; countries in no group are left out, with a warning.
    joined = working.merge(region_map, on="REF_AREA", how="left")
    missing_region = sorted(set(joined.loc[joined["GROUP"].isna(), "REF_AREA"].astype(str)))
    if missing_region:
        _warn(
            "GROUP_COUNTRY_OUTSIDE", fn,
            f"{len(missing_region)} country code(s) in no group of {scope_any} "
            f"-- excluded from the group aggregates: {', '.join(missing_region[:10])}",
            why="the map of groups has no row for them, so no group can count them.",
            fix="if they belong to a group, check the codes (ISO3) or the map (dw_groupings()); "
                "otherwise nothing to do -- they stay in the output as country rows.",
        )
        joined = joined[joined["GROUP"].notna()]

    # 4. Aggregate per group and `by` tuple.
    regional = dw_aggregate_data_v2(joined, value=value, weight=weight_col, by=["GROUP", *by],
                                 country_id="REF_AREA", global_=False, method=method,
                                 coverage_threshold=None, validate=False)
    regional = regional.rename(columns={"GROUP": "REF_AREA", "Aggregate": value})

    # 5. Country rows first and unchanged, then the group rows.
    out = pd.concat([data, regional], ignore_index=True)
    _say(fn, v, f"returned {len(out)} rows ({out['REF_AREA'].nunique()} areas incl. groups)")
    return out
