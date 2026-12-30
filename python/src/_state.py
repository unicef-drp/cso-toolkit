"""Session-level state for cso-toolkit Python helpers.

The R helpers read mode-aware path globals from ``.GlobalEnv`` (set by
``profile_DW-Production.R``).  The Python equivalent reads them from
this module's globals, set by the consumer's profile
(``profile_DW-Production.py``).

Two equivalent ways to configure:

>>> from cso_toolkit import _state as state
>>> state.dw_mode = "producer"
>>> state.teamsWrkData = "/path/to/wrk"

Or via the :func:`configure` helper for batch setup:

>>> from cso_toolkit import _state as state
>>> state.configure(dw_mode="producer", teamsWrkData="/path/to/wrk")

All cso-toolkit helpers read through :func:`_get`, which returns ``None``
for unset names — equivalent to the R ``.try_get`` helper.
"""

from __future__ import annotations

from typing import Any, Optional

# ---------------------------------------------------------------------------
# Path roots (set by profile_<repo>.py)
# ---------------------------------------------------------------------------

#: Sandbox / mode-aware working-data root.
teamsWrkData: Optional[str] = None

#: Sandbox / mode-aware raw-data root.
teamsRawData: Optional[str] = None

#: Metadata root (sector schemas, codelists, ...).
dwMetaData: Optional[str] = None

#: Canonical (read-only) Teams root.
teamsFolder: Optional[str] = None

#: Canonical Teams root used by ``dw_is_canonical``.
teamsFolderCanonical: Optional[str] = None

#: Canonical working-data root used as the reviewer-mode read fallback.
teamsWrkDataCanonical: Optional[str] = None

#: Canonical raw-data root used as the reviewer-mode read fallback.
teamsRawDataCanonical: Optional[str] = None

# ---------------------------------------------------------------------------
# Mode contract
# ---------------------------------------------------------------------------

#: One of ``"producer"`` or ``"reviewer"``.  Set by the profile.
dw_mode: Optional[str] = None

#: When ``True``, helpers may hit external APIs.  Set by the profile
#: from ``dw_mode == "producer"``.
dw_apis_allowed: bool = False

#: Reviewer mode only: when ``True``, :func:`cso_toolkit.dw_use` stages
#: every local input into the sandbox with :func:`cso_toolkit.dw_stage`
#: unless a call passes ``stage=False``.  Mirrors the R profile's
#: ``dw_autostage``.  Off by default.
dw_autostage: Optional[bool] = None

# ---------------------------------------------------------------------------
# Z: drive mirror
# ---------------------------------------------------------------------------

#: The Z: copy of ``teamsFolderCanonical``: a mirror path is this root
#: followed by the path below ``teamsFolderCanonical``, and reviewer writes
#: under it are refused.  The template profile derives it as
#: ``<zDrive>/060.DW-MASTER`` (``zDrive`` defaults to ``"Z:/"``).
dwZDrive: Optional[str] = None

#: Set by the profile to ``True`` if Z: is reachable, ``False`` otherwise;
#: ``None`` when the profile says nothing of Z:, as an unset global in R and
#: Stata: a project without a Z: is not one whose Z: is away.
dw_z_available: Optional[bool] = None

# ---------------------------------------------------------------------------
# Manifest lookup
# ---------------------------------------------------------------------------

#: Path to the consumer's ``00_functions/`` folder (next to the vendored
#: helpers).  Used by :func:`cso_toolkit.cso_toolkit_sync` to find
#: ``.toolkit_manifest.yml``.
dwFunct: Optional[str] = None

# ---------------------------------------------------------------------------
# Remote-URL freeze (B1 from DW-Production alignment audit)
# ---------------------------------------------------------------------------

#: Sequence of regex patterns.  When :func:`cso_toolkit.dw_use` is
#: called with an ``http://`` or ``https://`` path, the URL must match
#: at least one entry here or the call refuses with the standard
#: error envelope.  Empty by default — consumers extend in their
#: profile, e.g.::
#:
#:     _state.configure(dw_url_allowlist=[
#:         r"^https://raw\.githubusercontent\.com/your-org/",
#:     ])
dw_url_allowlist: tuple = ()

#: Filesystem root for the frozen-cache that the remote-URL freeze
#: writes into.  Defaults to ``<githubFolder>/_frozen`` when
#: ``githubFolder`` is set, otherwise ``<cwd>/_frozen``.
dw_frozen_root: Optional[str] = None

#: Parent folder for the consumer's GitHub-cloned repos.  Used as a
#: fallback for ``dw_frozen_root`` resolution.
githubFolder: Optional[str] = None

# ---------------------------------------------------------------------------
# Collaboration model (cso_project.yml) — see cso_toolkit.dw_project
# ---------------------------------------------------------------------------

#: Repository root of the project.  Where :func:`cso_toolkit.dw_collaboration`
#: starts looking for ``cso_project.yml`` (else the working directory).
#: Mirrors the R profile's ``rootFolder`` global.
rootFolder: Optional[str] = None

#: ``"single-producer"`` or ``"multi-producer"``.  Resolved once per session
#: from ``cso_project.yml`` by :func:`cso_toolkit.dw_collaboration` (absent
#: file = single-producer).  Named like the R global, which cannot be called
#: ``dw_collaboration`` without shadowing the getter in a vendored session.
dw_collaboration_model: Optional[str] = None

#: Path of the ``cso_project.yml`` in force, or ``None``.
dw_project_file: Optional[str] = None

#: ISO-8601 UTC time the session state was set up; dates the
#: multi-producer concurrent-write guard in :func:`cso_toolkit.dw_save`.
dw_session_start: Optional[str] = None

# ---------------------------------------------------------------------------
# Verbosity — see cso_toolkit.dw_verbosity
# ---------------------------------------------------------------------------

#: Session switch for progress messages; ``None`` means on.  Set by
#: :func:`cso_toolkit.dw_verbosity`.  Mirrors R's ``dw.verbose`` option.
dw_verbose: Optional[bool] = None

#: Session switch for troubleshooting detail; ``None`` means off.  Set by
#: :func:`cso_toolkit.dw_verbosity`.  Mirrors R's ``dw.debug`` option.
dw_debug: Optional[bool] = None

#: Full commit hash of the Country and Region Metadata release that
#: :func:`cso_toolkit.dw_groupings` reads; ``None`` means the toolkit's
#: default release.  Mirrors R's ``dw.grouping_ref`` option.
dw_grouping_ref: Optional[str] = None

#: Folder for the project's records.  A reviewer's ``dw_save()`` keeps a
#: review file there, ``<folder>/review.yml``, one per folder of the working
#: data; ``None`` means none is written.  A relative folder is under
#: ``rootFolder``.  Mirrors R's ``dw_records_dir``.
dw_records_dir: Optional[str] = None

#: Largest deposited file, in bytes, that the reviewer's check hashes when
#: the deposit has no provenance record of it; ``None`` means 1 GiB.
#: Mirrors R's ``dw.review_hash_max`` option.
dw_review_hash_max: Optional[float] = None

#: Largest file, in bytes, whose rows the reviewer's check compares when
#: the bytes differ; ``None`` means 200 MiB.  Mirrors R's
#: ``dw.review_compare_max`` option.
dw_review_compare_max: Optional[float] = None

#: Which files a reviewer's run may add to Z: when they are not there:
#: ``"reproduced"`` (what ``None`` means), ``"all"`` or ``"none"``.  Mirrors
#: R's ``dw_fill_z``.
dw_fill_z: Optional[str] = None

#: Whether :func:`cso_toolkit.dw_use` leaves a record of a file of the deposit
#: that has none, and lists the files it reads; ``None`` means ``True``.
#: Mirrors R's ``dw_record_reads``.
dw_record_reads: Optional[bool] = None

#: How old a frozen fetch may be, in days, before a read says so: a mapping
#: of source to days (``{"uis": 365, "wb": 180}``), or one number for all;
#: ``None`` means no limit.  Mirrors R's ``dw_fetch_max_age``.
dw_fetch_max_age: Any = None

#: How many days apart the frozen fetches of one source may be made before a
#: run says so; ``None`` means 90.  Mirrors R's ``dw_fetch_max_spread``.
dw_fetch_max_spread: Optional[float] = None


# ---------------------------------------------------------------------------
# Configure helper
# ---------------------------------------------------------------------------

_PUBLIC_KEYS = (
    "teamsWrkData", "teamsRawData", "dwMetaData",
    "teamsFolder", "teamsFolderCanonical",
    "teamsWrkDataCanonical", "teamsRawDataCanonical",
    "dw_mode", "dw_apis_allowed", "dw_autostage",
    "dwZDrive", "dw_z_available",
    "dwFunct",
    "dw_url_allowlist", "dw_frozen_root", "githubFolder",
    "rootFolder", "dw_collaboration_model", "dw_project_file",
    "dw_session_start",
    "dw_verbose", "dw_debug", "dw_grouping_ref",
    "dw_records_dir", "dw_review_hash_max", "dw_review_compare_max",
    "dw_fill_z", "dw_record_reads", "dw_fetch_max_age", "dw_fetch_max_spread",
)


def configure(**kwargs: Any) -> None:
    """Batch-assign multiple session globals.

    The following keys are accepted (mirror the R-side
    ``profile_DW-Production.R`` globals one-for-one):

    ===========================  ===================  =====================
    Key                          Type                 Purpose
    ===========================  ===================  =====================
    ``teamsWrkData``             ``str``              Mode-aware working
                                                      data root.
    ``teamsRawData``             ``str``              Mode-aware raw data
                                                      root.
    ``dwMetaData``               ``str``              Metadata root.
    ``teamsFolder``              ``str``              Canonical Teams root
                                                      (sandbox base).
    ``teamsFolderCanonical``     ``str``              Canonical Teams root
                                                      used by
                                                      ``dw_is_canonical``.
    ``teamsWrkDataCanonical``    ``str``              Canonical working
                                                      root (reviewer-mode
                                                      read fallback).
    ``teamsRawDataCanonical``    ``str``              Canonical raw root
                                                      (reviewer-mode read
                                                      fallback).
    ``dw_mode``                  ``"producer"`` |     Session mode.
                                 ``"reviewer"``
    ``dw_apis_allowed``          ``bool``             Whether helpers may
                                                      hit external APIs.
    ``dw_autostage``             ``bool``             Reviewer mode: stage
                                                      every ``dw_use`` input
                                                      into the sandbox.
    ``dwZDrive``                 ``str``              Z: copy of
                                                      ``teamsFolderCanonical``
                                                      (``<zDrive>/060.DW-MASTER``
                                                      in the template).
    ``dw_z_available``           ``bool``             Whether Z: is
                                                      reachable.
    ``dwFunct``                  ``str``              Path to the
                                                      consumer's
                                                      ``00_functions/``
                                                      folder.
    ``dw_url_allowlist``         sequence of ``str``  Regexes a ``dw_use``
                                                      URL must match.
    ``dw_frozen_root``           ``str``              Frozen-cache root for
                                                      ``dw_use`` URLs.
    ``githubFolder``             ``str``              Fallback parent of
                                                      ``_frozen``.
    ``rootFolder``               ``str``              Where the
                                                      ``cso_project.yml``
                                                      search starts.
    ``dw_collaboration_model``   ``str``              Set by
                                                      ``dw_collaboration()``;
                                                      not by hand.
    ``dw_project_file``          ``str``              Set by
                                                      ``dw_collaboration()``;
                                                      not by hand.
    ``dw_session_start``         ``str``              Set by
                                                      ``dw_collaboration()``;
                                                      not by hand.
    ``dw_verbose``               ``bool``             Progress messages
                                                      (``None``: on). Set
                                                      with
                                                      ``dw_verbosity()``.
    ``dw_debug``                 ``bool``             Troubleshooting
                                                      detail (``None``:
                                                      off). Set with
                                                      ``dw_verbosity()``.
    ``dw_grouping_ref``          ``str``              Release commit that
                                                      ``dw_groupings()``
                                                      reads (``None``: the
                                                      default release).
    ``dw_records_dir``           ``str``              Folder for records:
                                                      the review files of a
                                                      reviewer's
                                                      ``dw_save()``
                                                      (``None``: none).
    ``dw_review_hash_max``       ``float``            Largest deposited
                                                      file the check hashes
                                                      (``None``: 1 GiB).
    ``dw_review_compare_max``    ``float``            Largest file whose
                                                      rows the check
                                                      compares (``None``:
                                                      200 MiB).
    ``dw_fill_z``                ``str``              Which files a
                                                      reviewer's run may
                                                      add to Z:
                                                      (``None``:
                                                      ``"reproduced"``).
    ``dw_record_reads``          ``bool``             Whether a read leaves
                                                      a record of a file
                                                      that has none
                                                      (``None``: yes).
    ``dw_fetch_max_age``         mapping or           Days before a frozen
                                 ``float``            fetch is old, for each
                                                      source or for all
                                                      (``None``: no limit).
    ``dw_fetch_max_spread``      ``float``            Days between the
                                                      frozen fetches of one
                                                      source before a run
                                                      says so (``None``:
                                                      90).
    ===========================  ===================  =====================

    Raises
    ------
    AttributeError
        For unknown keys, so typos surface immediately rather than
        silently creating new attributes.

    Examples
    --------
    Configure a producer-mode session:

    >>> from cso_toolkit import _state
    >>> _state.configure(
    ...     teamsWrkData="/path/to/wrk",
    ...     teamsRawData="/path/to/raw",
    ...     teamsRawDataCanonical="/path/to/raw-canonical",
    ...     dw_mode="producer",
    ...     dw_apis_allowed=True,
    ... )
    """
    for key, value in kwargs.items():
        if key not in _PUBLIC_KEYS:
            raise AttributeError(
                f"[cso_toolkit._state.configure] Unknown key {key!r}.\n"
                f"  Allowed keys: {', '.join(_PUBLIC_KEYS)}\n"
                "  Fix: check spelling; the most common typos are "
                "lowercase variants of the camelCase Teams* keys."
            )
        globals()[key] = value


def _mode(fn: str) -> Optional[str]:
    """The session's mode: ``"producer"``, ``"reviewer"``, ``"publisher"`` or ``None``.

    Every function that asks for the mode asks here, so that a mode that is
    none of the three raises, and is not taken for one that is allowed more
    (#604). ``None`` is a session that sets no mode. As R's ``.dw_mode()``.
    """
    mode = _get("dw_mode")
    if mode in (None, ""):
        return None
    if mode in ("producer", "reviewer", "publisher"):
        return str(mode)
    raise ValueError(
        f'[cso_toolkit.{fn}] Unknown dw_mode "{mode}".\n'
        "  Why: the mode decides what a session may read and write, so another word is not guessed at.\n"
        "  Fix: set dw_mode to producer, reviewer or publisher.")


def _reads_deposit(fn: str) -> bool:
    """Whether this session reads the deposit first and never the network."""
    return _mode(fn) in ("reviewer", "publisher")


def _get(name: str, default: Any = None) -> Any:
    """Safe accessor.  Equivalent to R's ``.try_get`` helper.

    Returns ``default`` (default ``None``) ONLY when ``name`` is not
    bound or is bound to ``None``.  Falsy-but-not-None values
    (``False``, ``0``, ``""``) are returned as-is — important so that
    e.g. ``dw_apis_allowed = False`` is observable as ``False``, not
    silently coerced to the default.

    Parameters
    ----------
    name
        Name of a state global.
    default
        Value returned when ``name`` is unset or bound to ``None``.
    """
    value = globals().get(name)
    return value if value is not None else default


def _vd(verbose: Optional[bool] = None, debug: Optional[bool] = None) -> "tuple[bool, bool]":
    """Resolve one call's ``verbose`` and ``debug`` against the session.

    ``None`` follows the session switch set by
    :func:`cso_toolkit.dw_verbosity` (verbose on, debug off when unset).
    Debug implies verbose.  Equivalent to R's ``.dw_vd()``.

    Returns
    -------
    tuple of bool
        ``(verbose, debug)``, both resolved.
    """
    d = bool(debug) if debug is not None else bool(_get("dw_debug", False))
    v = bool(verbose) if verbose is not None else bool(_get("dw_verbose", True))
    return (v or d), d
