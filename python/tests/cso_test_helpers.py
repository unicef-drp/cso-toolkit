"""Helpers the test files share: git, the shared fixtures, the error envelope and
optional test dependencies.

pytest puts this folder on sys.path (python/tests has no __init__.py), so a
test file imports them with ``from cso_test_helpers import git, fixture_path``.
The module name is long on purpose: tools/check runs several test folders in
one pytest session, and a short name such as ``helpers`` could collide.
Mirror: r/tests/testthat/helper-git.R, r/tests/testthat/helper-fixtures.R,
expect_envelope() in r/tests/testthat/helper-state.R, stata/tests/_helpers.do.
"""
from __future__ import annotations

import importlib
import os
import subprocess
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
# The shared synthetic fixtures; conformance/fixtures/manifest.json says what
# each one is for. R reads a copy (tools/sync_fixtures.py); Python reads these.
FIXTURES = REPO / "conformance" / "fixtures"


def git(d: Path, *args: str) -> str:
    """git -C <d> <args>, with a fixed identity and no line-ending conversion.

    A test's commits are then the same on every machine. Fails the test with
    git's message when git fails; returns its output, stripped, otherwise.
    """
    res = subprocess.run(["git", "-C", str(d), "-c", "user.name=test",
                          "-c", "user.email=test@example.org", "-c", "core.autocrlf=false",
                          *args], capture_output=True, text=True)
    assert res.returncode == 0, res.stderr
    return res.stdout.strip()


def fixture_path(*parts: str) -> Path:
    """Path to a shared fixture. A missing fixture is an error, never a skip."""
    p = FIXTURES.joinpath(*parts)
    if not p.exists():
        raise FileNotFoundError(f"fixture not found: {'/'.join(parts)} (looked in {FIXTURES})")
    return p


def fixture_bytes(*parts: str) -> bytes:
    """The bytes of a shared fixture, as written."""
    return fixture_path(*parts).read_bytes()


def assert_envelope(exc, fn: str) -> str:
    """Assert that an error or warning carries the toolkit's envelope; return its text.

    The envelope starts ``[cso_toolkit.<fn>]`` and has a ``Fix:`` line. ``exc``
    is an exception, a warning or the message itself. A KeyError's ``str()``
    adds quotes, so the message is read from ``args[0]`` when there is one.
    Mirror of R's ``expect_envelope()``.
    """
    if isinstance(exc, str):
        msg = exc
    elif getattr(exc, "args", None) and isinstance(exc.args[0], str):
        msg = exc.args[0]
    else:
        msg = str(exc)
    assert msg.startswith(f"[cso_toolkit.{fn}]"), msg[:160]
    assert "Fix:" in msg, msg[:300]
    return msg


# --- The API-surface lock ----------------------------------------------------
# tools/api_surface.py imports these to write the "python" section of
# conformance/fixtures/expected/api_surface.json; test_api_surface.py compares
# the live package with it. Mirror: r/tests/testthat/helper-api_surface.R.

def api_surface_args(func) -> list:
    """One function's parameters as text: ``x``, ``path=None``, ``*args``, ``**kwargs``.

    A bare ``*`` marks where keyword-only parameters start, as in the signature.
    Annotations are left out: the lock is about names and defaults, and how
    Python prints an annotation changes between versions.
    """
    import inspect

    out, star = [], False
    for p in inspect.signature(func).parameters.values():
        if p.kind is inspect.Parameter.VAR_POSITIONAL:
            star = True
            out.append("*" + p.name)
            continue
        if p.kind is inspect.Parameter.VAR_KEYWORD:
            out.append("**" + p.name)
            continue
        if p.kind is inspect.Parameter.KEYWORD_ONLY and not star:
            out.append("*")
            star = True
        out.append(p.name if p.default is inspect.Parameter.empty else f"{p.name}={p.default!r}")
    return out


def api_surface_python(module) -> dict:
    """Every name in ``module.__all__`` that is callable, with its parameters, sorted."""
    return {name: api_surface_args(getattr(module, name))
            for name in sorted(module.__all__) if callable(getattr(module, name))}


def api_surface_diff(have: dict, want: dict) -> list:
    """What differs between the live surface (``have``) and the file's (``want``)."""
    out = [f"new export, not in the file: {f}({', '.join(have[f])})"
           for f in sorted(set(have) - set(want))]
    out += [f"in the file, no longer exported: {f}" for f in sorted(set(want) - set(have))]
    out += [f"{f}: the file has ({', '.join(want[f])}), the code has ({', '.join(have[f])})"
            for f in sorted(set(have) & set(want)) if list(have[f]) != list(want[f])]
    return out


# --- A synthetic region release ----------------------------------------------
# For the dw_groupings() and dw_aggregate_groupings() tests. The real release
# file is private, so no row of it is kept here: these have its column layout
# and made-up memberships. Mirror: r/tests/testthat/helper-groupings.R.

REGION_RELEASE_COLUMNS = [
    "source_agency", "aggregate_type", "aggregate_type_id", "aggregate_version",
    "valid_from", "valid_to", "is_latest", "native_aggregate_name",
    "native_aggregate_code", "native_country_name", "unicef_root_code",
    "unicef_aggregate_code", "unicef_country_name", "country_iso3",
    "country_iso2", "country_m49", "unicef_iso3_ext", "source_of_data",
    "source_of_data_type", "relevant_for",
]


def grouping_ref(ch: str = "a") -> str:
    """A made-up commit hash for a synthetic release: one hexadecimal character, forty times."""
    return ch * 40


def region_release_path(frozen_root, ref: str) -> Path:
    """Where the toolkit keeps the release file of commit ``ref`` under ``frozen_root``."""
    return (Path(frozen_root) / "raw.githubusercontent.com" / "unicef-drp"
            / "Country-and-Region-Metadata-API-DB" / ref / "country_region.csv")


def region_release_frame(**cols):
    """A frame in the release layout from a short description.

    ``REF_AREA`` and ``GROUP`` are needed; ``GROUPING`` (default
    ``"TEST_GROUPING"``), ``GROUP_NAME`` (default ``"Region <GROUP>"``),
    ``COUNTRY`` (the source's name), ``UNICEF_NAME`` and ``is_latest``
    (default ``"True"``) are optional. A single value is repeated.
    """
    import pandas as pd
    n = max(len(v) if isinstance(v, (list, tuple)) else 1 for v in cols.values())

    def pick(name, default):
        v = cols.get(name, default)
        return list(v) if isinstance(v, (list, tuple)) else [v] * n

    out = pd.DataFrame({c: [""] * n for c in REGION_RELEASE_COLUMNS})
    out["is_latest"] = pick("is_latest", "True")
    out["unicef_root_code"] = pick("GROUPING", "TEST_GROUPING")
    out["aggregate_type_id"] = out["unicef_root_code"]
    out["unicef_aggregate_code"] = pick("GROUP", "")
    out["native_aggregate_name"] = (pick("GROUP_NAME", "") if "GROUP_NAME" in cols
                                    else [f"Region {g}" for g in out["unicef_aggregate_code"]])
    out["country_iso3"] = pick("REF_AREA", "")
    out["native_country_name"] = pick("COUNTRY", "")
    out["unicef_country_name"] = pick("UNICEF_NAME", "")
    return out


def write_region_release(root, frame=None, ref: str = "a" * 40, raw=None, sidecar: bool = True,
                         set_session: bool = True) -> Path:
    """Freeze a synthetic release under ``<root>/_frozen`` for commit ``ref``.

    Writes ``frame`` (or ``raw`` as it is) with its provenance record
    (``sidecar=False`` leaves the record out), and, with ``set_session``,
    points ``dw_frozen_root`` at it and makes ``ref`` the session's release.
    The test session's state is restored after each test (conftest.py).
    Returns the path of the file.
    """
    import hashlib
    import json
    from cso_toolkit import _state
    frozen_root = Path(root) / "_frozen"
    path = region_release_path(frozen_root, ref)
    path.parent.mkdir(parents=True, exist_ok=True)
    (raw if raw is not None else frame).to_csv(path, index=False, encoding="utf-8", lineterminator="\n")
    if sidecar:
        Path(f"{path}.provenance.json").write_text(
            json.dumps({"sha256": hashlib.sha256(path.read_bytes()).hexdigest()}), encoding="utf-8")
    if set_session:
        _state.configure(dw_frozen_root=str(frozen_root), dw_grouping_ref=ref)
    return path


# --- A project that sets places -----------------------------------------------

def fetch_clone(root, places: bool = True, mode: str = "producer") -> Path:
    """A producer's clone ``a``, a Teams folder and a Z: folder, for the tests
    of the fetches and downloads in a project that sets ``places``.

    Mirror: ``.fetch_clone()`` in r/tests/testthat/helper-places.R.
    """
    import cso_toolkit as m
    from cso_toolkit import _state
    d = Path(root).resolve()
    for x in ("a/01/raw", "a/01/wrk", "box", "teams/raw", "teams/wrk", "z/raw"):
        (d / x).mkdir(parents=True)
    git(d / "a", "init", "-q")
    block = "places:\n  default: repo\n  repo_raw: 01/raw\n  repo_wrk: 01/wrk\n" if places else ""
    (d / "a/cso_project.yml").write_text("schema: cso_project/1\n" + block, encoding="utf-8")
    (d / "a/.gitignore").write_text("01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n", encoding="utf-8")
    teams = (d / "teams").as_posix()
    _state.configure(rootFolder=(d / "a").as_posix(), dw_mode=mode, dw_apis_allowed=mode == "producer",
                     teamsFolder=teams, teamsFolderCanonical=teams,
                     teamsRawData=teams + "/raw" if mode == "producer" else (d / "box").as_posix(),
                     teamsRawDataCanonical=teams + "/raw", teamsWrkData=teams + "/wrk", teamsWrkDataCanonical=teams + "/wrk",
                     dwZDrive=(d / "z").as_posix(), dw_z_available=True, dw_records_dir=None)
    m.dw_warnings(clear=True)
    return d


# The environment variable that makes a missing test dependency an error
# (#474). CI and `sh tools/check --full` set it.
STRICT_DEPS = "CSO_STRICT_DEPS"
# The extra of python/pyproject.toml that installs each optional module a test
# file needs, and the install line CI uses for all of them.
TEST_DEP_EXTRAS = {"requests": "http", "yaml": "yaml"}
ALL_TEST_DEPS = 'pip install -e "./python[yaml,excel,parquet,http,test]"'


def require_test_dep(module: str):
    """Import an optional module a test file needs, or skip the whole file.

    Call it at the top of the file, in place of ``pytest.importorskip``:
    ``requests = require_test_dep("requests")``. Without the module the file
    skips, so a plain ``pytest`` on a light install still runs. With
    ``CSO_STRICT_DEPS=1`` the missing module is an error instead, naming the
    package to install, so a run that is meant to be full (CI, ``sh tools/check
    --full``) cannot pass with a file left out. A missing fixture is never a
    skip either (``fixture_path``).
    """
    try:
        return importlib.import_module(module)
    except ImportError:
        extra = TEST_DEP_EXTRAS.get(module)
        how = f'pip install -e "./python[{extra}]"' if extra else f"pip install {module}"
        msg = (f"the test dependency {module} is not installed. Install it with {how}, "
               f"or every test dependency with {ALL_TEST_DEPS}.")
        if os.environ.get(STRICT_DEPS) == "1":
            pytest.fail(f"{STRICT_DEPS}=1 and {msg}", pytrace=False)
        pytest.skip(msg, allow_module_level=True)
