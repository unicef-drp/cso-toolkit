"""Audit Python scripts for direct calls to commands wrapped by cso-toolkit.

Python port of ``r/R/test_scripts.R`` — adapted to detect the *Python*
equivalents of the raw IO / HTTP calls the toolkit wraps.

The contract this enforces is:

* File IO must go through :func:`cso_toolkit.dw_save` /
  :func:`cso_toolkit.dw_use` / :func:`cso_toolkit.dw_compare` /
  :func:`cso_toolkit.dw_merge` — never ``pd.read_csv``, ``df.to_excel``,
  ``pickle.dump``, etc.
* External APIs must go through :func:`cso_toolkit.dw_api_fetch` — never ``requests.get``,
  ``httpx.get``, ``sdmx.Client``, ``wbgapi.data.fetch``, etc.

Per-line escape hatch: append ``# cso-allow: <rule-id>`` to the offending
line.  Multiple rules can be silenced as comma-separated ids.  It counts in a
comment only, not inside a string.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path
from collections.abc import Mapping
from typing import Iterable, List, Optional, Sequence, Union

import pandas as pd

from . import _state


# ---------------------------------------------------------------------------
# Rule registry
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class _Rule:
    """One audit rule.  ``pattern`` is matched against each line after
    string literals are scrubbed, or, with ``raw=True``, before (comments
    are removed either way), as R's ``raw = TRUE``."""
    id: str
    family: str           # "io" | "api"
    pattern: str          # regex
    message: str
    suggest: str
    raw: bool = False


# Every call pattern starts with the left boundary R's patterns use
# (?<![A-Za-z0-9_.]): `my_read_csv(` and `pl.read_csv(` (polars) are not
# pandas calls (#237). The .to_*() method patterns need none.
_BUILTIN_RULES: tuple[_Rule, ...] = (
    # ---- IO commands wrapped by dw_io.py ----
    _Rule(
        id="io-read-csv", family="io",
        pattern=r"(?<![A-Za-z0-9_.])(?:pd\.|pandas\.)?read_csv\s*\(",
        message="Direct CSV read via pandas.",
        suggest="dw_use(name=..., sector=..., kind=...)",
    ),
    _Rule(
        id="io-to-csv", family="io",
        pattern=r"\.to_csv\s*\(",
        message="Direct CSV write via pandas .to_csv().",
        suggest="dw_save(df, name=..., sector=..., kind=..., isid=...)",
    ),
    _Rule(
        id="io-read-excel", family="io",
        pattern=r"(?<![A-Za-z0-9_.])(?:pd\.|pandas\.)?read_excel\s*\(",
        message="Direct Excel read.",
        suggest="dw_use(...) — auto-dispatches on .xlsx",
    ),
    _Rule(
        id="io-to-excel", family="io",
        pattern=r"\.to_excel\s*\(",
        message="Direct Excel write.",
        suggest="dw_save(df, name='...xlsx', ...)",
    ),
    _Rule(
        id="io-read-stata", family="io",
        pattern=r"(?<![A-Za-z0-9_.])(?:pd\.|pandas\.)?read_stata\s*\(",
        message="Direct Stata .dta read.",
        suggest="dw_use(...) — auto-dispatches on .dta",
    ),
    _Rule(
        id="io-to-stata", family="io",
        pattern=r"\.to_stata\s*\(",
        message="Direct Stata .dta write.",
        suggest="dw_save(df, name='...dta', ...)",
    ),
    _Rule(
        id="io-read-parquet", family="io",
        pattern=r"(?<![A-Za-z0-9_.])(?:pd\.|pandas\.)?read_parquet\s*\(",
        message="Direct Parquet read.",
        suggest="dw_use(...) — auto-dispatches on .parquet",
    ),
    _Rule(
        id="io-to-parquet", family="io",
        pattern=r"\.to_parquet\s*\(",
        message="Direct Parquet write.",
        suggest="dw_save(df, name='...parquet', ...)",
    ),
    _Rule(
        id="io-read-other", family="io",
        pattern=(r"(?<![A-Za-z0-9_.])(?:pd\.|pandas\.)?read_(?:table|fwf|json|pickle|feather|orc|hdf|"
                 r"xml|html|sas|spss)\s*\("),
        message="Direct read via pandas.",
        suggest="dw_use(...)",
    ),
    _Rule(
        id="io-to-other", family="io",
        # .to_json(), .to_html() and .to_xml() with no path return text: the
        # first argument has to be positional, or the path by its name.
        pattern=(r"\.to_(?:(?:pickle|feather|orc|hdf)\s*\(|"
                 r"(?:json|html|xml)\s*\((?!\s*\))(?!\s*(?!path_or_buf\b|path_or_buffer\b|buf\b)\w+\s*=))"),
        message="Direct write via a pandas .to_*() method.",
        suggest="dw_save(df, name=..., ...)",
    ),
    _Rule(
        id="io-pickle", family="io",
        pattern=r"(?<![A-Za-z0-9_.])pickle\.(?:dump|load)\s*\(",
        message="Direct pickle dump / load.",
        suggest="dw_save(obj, name='...pkl') / dw_use(...)",
    ),
    _Rule(
        id="io-json", family="io",
        pattern=r"(?<![A-Za-z0-9_.])json\.(?:dump|load)\s*\(",
        message="Direct JSON dump / load on a file handle.",
        suggest="dw_save(obj, name='...json') / dw_use(...)",
    ),
    _Rule(
        id="io-yaml", family="io",
        pattern=r"(?<![A-Za-z0-9_.])yaml\.(?:safe_dump|dump|safe_load|load)\s*\(",
        message="Direct YAML read / write.",
        suggest=(
            "dw_save(obj, name='...yaml') / dw_use(...).  "
            "(Profile YAML config load is exempt — add # cso-allow: io-yaml.)"
        ),
    ),
    _Rule(
        id="io-open", family="io",
        # Lines are matched after string literals are scrubbed to "", so
        # the mode itself is gone: match open(<path>, "<mode>") or
        # open(..., mode="<mode>") by the scrubbed "" in the mode slot.
        # (The old pattern looked for a non-empty quoted mode and so never
        # fired.)  open(path) with no mode is left alone.  A read mode is
        # flagged too, as the mode is not seen: hence "io-open", renamed
        # from "io-open-write" (step 4, decision 9); _RULE_ALIASES keeps the
        # old name working in # cso-allow:.
        # The left boundary leaves gzip.open() and a path's .open() alone.
        pattern=r"(?<![A-Za-z0-9_.])(?:io\.|builtins\.)?open\s*\([^)]*,\s*(?:mode\s*=\s*)?\"\"",
        message="Raw open(...) for IO.",
        suggest=(
            "Prefer dw_save / dw_use for canonical paths; raw open() is "
            "fine for scratch files but should not touch warehouse paths."
        ),
    ),

    # ---- API commands wrapped by dw_api.py ----
    _Rule(
        id="api-requests", family="api",
        pattern=r"(?<![A-Za-z0-9_.])requests\.(?:get|post|put|patch|delete|request)\s*\(",
        message="Direct HTTP call via requests.",
        suggest="dw_api_fetch(api='http' | 'json_get' | ..., fetch_key=...)",
    ),
    _Rule(
        id="api-httpx", family="api",
        pattern=r"(?<![A-Za-z0-9_.])httpx\.(?:get|post|put|patch|delete|Client|AsyncClient)\s*\(",
        message="Direct HTTP call via httpx.",
        suggest="dw_api_fetch(api='http' | 'json_get' | ..., fetch_key=...)",
    ),
    _Rule(
        id="api-urllib", family="api",
        pattern=r"(?<![A-Za-z0-9_.])urllib\.request\.urlopen\s*\(",
        message="Direct HTTP call via urllib.",
        suggest="dw_api_fetch(api='http', fetch_key=...)",
    ),
    _Rule(
        id="api-sdmx", family="api",
        pattern=r"(?<![A-Za-z0-9_.])sdmx\.Client\s*\(",
        message="Direct sdmx.Client call.",
        suggest="dw_api_fetch(api='sdmx', providerId=..., flowRef=..., key=..., fetch_key=...)",
    ),
    _Rule(
        id="api-wbgapi", family="api",
        pattern=r"(?<![A-Za-z0-9_.])wbgapi\.(?:data|series|economy)\.",
        message="Direct wbgapi call.",
        suggest="dw_api_fetch(api='wb', indicator=..., fetch_key=...)",
    ),
    _Rule(
        id="api-wbdata", family="api",
        pattern=r"(?<![A-Za-z0-9_.])wbdata\.(?:get_data|get_dataframe|get_series)\s*\(",
        message="Direct wbdata call.",
        suggest="dw_api_fetch(api='wb', indicator=..., fetch_key=...)",
    ),
    _Rule(
        id="api-urlretrieve", family="api",
        pattern=r"(?<![A-Za-z0-9_.])urllib\.request\.urlretrieve\s*\(",
        message="Direct file download bypasses the cache.",
        suggest="dw_api_fetch(api='http', fetch_key=...) and pass the cached bytes to your reader.",
    ),
    _Rule(
        id="api-mode", family="api",
        # dw_mode = ..., state.dw_mode = ... and configure(dw_mode=...), on
        # the raw line for the values; the start of the second form steps over
        # whole string literals. "reviewer" and False only take away, so they
        # are not flagged; nor is a profile (_exempt).
        pattern=(r"(?:^\s*(?:[A-Za-z_][A-Za-z0-9_]*\.)*|"
                 r"^(?:[^\"']|\"[^\"]*\"|'[^']*')*?(?<![A-Za-z0-9_])configure\s*\("
                 r"(?:(?:[^\"']|\"[^\"]*\"|'[^']*')*?[\s,(])?)"
                 r"(?:dw_mode\s*=(?!=|\s*[\"']reviewer[\"'])|dw_apis_allowed\s*=(?!=|\s*False\b))"),
        message="A script sets the session's mode, or switches live API calls on.",
        suggest="leave both to the profile, which reads user_config.yml.",
        raw=True,
    ),
)


# ---------------------------------------------------------------------------
# Auditor
# ---------------------------------------------------------------------------

_STRING_RE = re.compile(r'"[^"]*"|\'[^\']*\'')
# Comma-separated ids, as R reads them: text after the ids (a reason) is
# not part of the last id.  The old class took spaces too, so
# "io-yaml -- the profile config" became one id and silenced nothing.
_ALLOW_RE = re.compile(r"#\s*cso-allow:\s*([A-Za-z0-9_-]+(?:\s*,\s*[A-Za-z0-9_-]+)*)")
_COMMENT_RE = re.compile(r"#.*$")


def _strip_strings(line: str) -> str:
    """Replace string literals with empty strings (keep length-equivalent)."""
    return _STRING_RE.sub('""', line)


_RULE_KEYS = ("id", "family", "pattern", "message", "suggest")


def _as_rule(r) -> _Rule:
    """A custom rule given as a mapping (R's named list) or as a ``_Rule``."""
    if isinstance(r, _Rule):
        return r
    if isinstance(r, Mapping):
        missing = [k for k in _RULE_KEYS if k not in r]
        if missing:
            raise ValueError(
                f"[cso_toolkit.dw_test_scripts] A custom rule lacks {', '.join(missing)}.\n"
                f"  Why: every rule needs {', '.join(_RULE_KEYS)}.\n"
                "  Fix: pass custom_rules=[{'id': ..., 'family': ..., 'pattern': ..., "
                "'message': ..., 'suggest': ...}]."
            )
        # raw is optional, as in R (step 4, decision 10), and only True makes a
        # rule raw, as R's isTRUE(rule$raw): "false" or 1 does not.
        return _Rule(**{k: r[k] for k in _RULE_KEYS}, raw=r.get("raw") is True)
    raise TypeError(
        f"[cso_toolkit.dw_test_scripts] A custom rule must be a dict, not {type(r).__name__}.\n"
        f"  Fix: pass custom_rules=[{{'id': ..., 'family': ..., 'pattern': ..., "
        "'message': ..., 'suggest': ...}]."
    )


# Old rule ids that # cso-allow: still accepts, mapped to the current id.
_RULE_ALIASES = {"io-open-write": "io-open"}


def _exempt(rule: _Rule, file: Path) -> bool:
    """The profile is where the session's mode is set."""
    return rule.id == "api-mode" and file.name.lower().startswith("profile")


def _allowed_ids(line: str) -> set[str]:
    m = _ALLOW_RE.search(line)
    if not m:
        return set()
    ids = {x.strip() for x in m.group(1).split(",") if x.strip()}
    return ids | {_RULE_ALIASES[x] for x in ids if x in _RULE_ALIASES}


def dw_test_scripts(
    path: Union[str, Path],
    pattern: str = r"\.py$",
    *,
    recursive: bool = True,
    ignore_files: Sequence[str] = (
        "dw_io.py", "dw_api.py", "cso_toolkit_sync.py",
        "profile_helpers.py", "test_scripts.py", "_state.py",
        "__init__.py",
    ),
    ignore_dirs: Sequence[str] = (
        ".git", ".venv", "venv", "env", "__pycache__",
        ".tox", ".pytest_cache", "node_modules",
    ),
    custom_rules: Optional[Iterable[Union[Mapping, _Rule]]] = None,
    error_on_violation: bool = False,
    verbose: Optional[bool] = None,
) -> pd.DataFrame:
    """Audit Python scripts for direct calls to commands wrapped by cso-toolkit.

    Recursively scans a directory of ``.py`` scripts and flags any line
    that calls a raw file-IO or external-API function that
    :mod:`cso_toolkit.dw_io` / :mod:`cso_toolkit.dw_api` is meant to wrap.
    Files and folders whose name starts with a dot are not read.

    Parameters
    ----------
    path
        Directory (recursed) or single ``.py`` file to scan.
    pattern
        Regex of filenames to include.
    recursive
        Recurse into subdirectories.
    ignore_files
        Basenames to skip (the toolkit's own implementation files default
        to ignored since they must call the wrapped commands).
    ignore_dirs
        Directory basenames to skip (e.g. ``"venv"``, ``"__pycache__"``).
    custom_rules
        Additional rules merged with the built-in registry: each a dict
        with ``id``, ``family``, ``pattern``, ``message`` and ``suggest``
        (R's named lists), and optionally ``raw=True`` to match the pattern
        against the line before its string literals are blanked. The
        comment is still removed first, from the first ``#`` on, even a
        ``#`` inside a string, so a match after such a ``#`` is missed. A family
        other than ``"io"`` or ``"api"`` is reported but never fails the
        audit.
    error_on_violation
        If ``True``, raise after reporting when any ``family="io"`` or
        ``"api"`` violation is found (useful in CI). The message counts
        those only.
    verbose
        Print a formatted summary.
        ``None`` (default) follows the session's setting, which
        :func:`dw_verbosity` sets (on when unset); ``True`` / ``False``
        overrides it for this call.

    Returns
    -------
    pd.DataFrame
        Columns ``file``, ``line``, ``rule``, ``family``, ``message``,
        ``suggest``, ``snippet``.  Empty when clean.

    Raises
    ------
    RuntimeError
        When ``error_on_violation=True`` and violations are found.

    Examples
    --------
    Audit a folder of scripts for reads and writes that bypass the toolkit:

    >>> import tempfile
    >>> from pathlib import Path
    >>> d = Path(tempfile.mkdtemp())
    >>> _ = (d / "run.py").write_text("import pandas as pd\\nx = pd.read_csv('a.csv')\\n")
    >>> res = dw_test_scripts(d, verbose=False)
    >>> res[["line", "rule"]].values.tolist()
    [[2, 'io-read-csv']]
    """
    verbose = _state._vd(verbose)[0]
    p = Path(path)
    if not p.exists():
        import os as _os
        raise FileNotFoundError(
            f"[cso_toolkit.dw_test_scripts] Path not found: {path}\n"
            "  Fix: pass an existing file or directory. Relative paths "
            f"resolve against {_os.getcwd()}."
        )

    file_re = re.compile(pattern, re.IGNORECASE)

    if p.is_dir():
        files: List[Path] = []
        walker = p.rglob("*") if recursive else p.glob("*")
        for f in walker:
            if not f.is_file():
                continue
            if not file_re.search(f.name):
                continue
            if f.name in ignore_files:
                continue
            # Folders below `path` only: matching every part of the full
            # path skipped a whole project that sits under, say, env/.
            below = f.relative_to(p).parts
            if any(part in ignore_dirs for part in below[:-1]):
                continue
            if any(part.startswith(".") for part in below):   # hidden, as in R and Stata
                continue
            files.append(f)
    else:
        files = [p]

    rules = list(_BUILTIN_RULES) + [_as_rule(r) for r in (custom_rules or [])]
    compiled = [(r, re.compile(r.pattern)) for r in rules]

    violations: List[dict] = []

    for f in sorted(files):
        try:
            lines = f.read_text(encoding="utf-8").splitlines()
        except (OSError, UnicodeDecodeError):
            continue
        for i, raw in enumerate(lines, start=1):
            no_str = _strip_strings(raw)
            allow = _allowed_ids(no_str)     # in the comment, not in a string
            no_comment = _COMMENT_RE.sub("", no_str)
            raw_no_comment = _COMMENT_RE.sub("", raw)
            for rule, regex in compiled:
                if rule.id in allow or _exempt(rule, f):
                    continue
                if regex.search(raw_no_comment if rule.raw else no_comment):
                    violations.append({
                        "file": str(f),
                        "line": i,
                        "rule": rule.id,
                        "family": rule.family,
                        "message": rule.message,
                        "suggest": rule.suggest,
                        "snippet": raw.strip(),
                    })

    out = pd.DataFrame(
        violations,
        columns=["file", "line", "rule", "family",
                 "message", "suggest", "snippet"],
    )

    if verbose:
        print("\ncso-toolkit contract audit")
        print("-" * 72)
        print(f"Files scanned : {len(files)}")
        print(f"Violations    : {len(out)}")
        if len(out) > 0:
            print()
            for v in violations:
                print(f"[{v['rule']}] {v['file']}:{v['line']}")
                print(f"  {v['message']}")
                print(f"  > {v['snippet']}")
                print(f"  -> {v['suggest']}\n")
        else:
            print("[OK] Clean.")
        print("-" * 72)

    failing = [v for v in violations if v["family"] in ("io", "api")]   # an advisory rule does not count
    if error_on_violation and failing:
        in_files = sorted({v["file"] for v in failing})
        offenders = in_files[:5]
        more = f" (and {len(in_files) - 5} more)" if len(in_files) > 5 else ""
        offending_list = "\n    ".join(offenders)
        raise RuntimeError(
            f"[cso_toolkit.dw_test_scripts] Contract audit failed: "
            f"{len(failing)} io/api violation(s) across "
            f"{len(in_files)} file(s).\n"
            f"  Offending files{more}:\n    {offending_list}\n"
            "  Fix: replace raw IO / HTTP calls with their cso-toolkit "
            "equivalents (`dw_save` / `dw_use` / `dw_api_fetch`). For "
            "the rare legitimate exceptions, append "
            "`# cso-allow: <rule-id>` to the offending line."
        )

    return out
