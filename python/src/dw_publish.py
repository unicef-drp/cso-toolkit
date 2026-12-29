"""dw_publish -- submit an existing artifact to the UNICEF Helix platform (dry run only).

Port of R's ``dw_publish()``. Ships the signature and the dry-run
validation path; a live submission (``dry_run=False``) raises the error
envelope until the Helix endpoint contract is agreed (issue #15).

Scope boundary, as in R: :func:`dw_save` writes to the Teams folder and the
Z: mirror (the filesystem); :func:`dw_publish` submits a file that already
exists to Helix (an API). Producer mode only: a reviewer session is refused
before any file is read.
"""

from __future__ import annotations

import os
from typing import Any, Dict, Optional, Union

from . import _state
from .dw_io import _TOOLKIT_VERSION
from .dw_project import _current_user, _now_iso, _sha256_file
from .dw_warnings import _stop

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

    Parameters
    ----------
    path
        A local artifact that exists, typically the output of
        :func:`dw_save`.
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
        ``bytes``, ``built_at`` in UTC, ``built_by``, ``toolkit``) and
        ``idempotent`` (``None`` in a dry run).

    Raises
    ------
    PermissionError
        Reviewer mode.
    ValueError
        A required argument is missing, empty or not a single string, or
        the endpoint is not ``"helix"``.
    FileNotFoundError
        ``path`` does not exist or is a folder.
    NotImplementedError
        ``dry_run=False``.

    Examples
    --------
    A dry run checks the file and returns the submission it would send:

    >>> import tempfile
    >>> import pandas as pd
    >>> from pathlib import Path
    >>> from cso_toolkit import dw_publish
    >>> f = Path(tempfile.mkdtemp()) / "dw_hva_u5mr.csv"
    >>> pd.DataFrame({"REF_AREA": ["AAA"], "OBS_VALUE": [1.0]}).to_csv(f, index=False)
    >>> out = dw_publish(str(f), indicator="U5MR", vintage="2025", sector="hva", verbose=False)
    >>> out["status"]
    'dry_run'
    """
    if _state._get("dw_mode") == "reviewer":
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_publish] Reviewer mode forbids API submissions to '{endpoint}'.\n"
            "  Why: only producer sessions hold Helix credentials and may submit deposits; "
            "reviewer sessions read frozen caches and publish nothing.\n"
            "  Fix: re-run this script in producer mode (_state.configure(dw_mode=\"producer\") "
            "in your profile), or ask the producer to publish.")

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
    if not os.path.isfile(path):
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
        "sha256": _sha256_file(path),
        "bytes": os.path.getsize(path),
        "built_at": _now_iso(),
        "built_by": user or None,
        "toolkit": _TOOLKIT_VERSION,
    }
    if dry_run:
        if v:
            print(f"[cso_toolkit.dw_publish] DRY RUN -- payload validated, nothing submitted "
                  f"(sha256 {payload['sha256'][:12]})")
        return {"submission_id": None, "status": "dry_run", "response_body": payload, "idempotent": None}
    raise NotImplementedError(
        f"[cso_toolkit.dw_publish] Live submission not yet implemented (endpoint = '{endpoint}').\n"
        "  Why: the Helix endpoint contract is still being negotiated with sector leads (see "
        "issue #15). dw_publish is a dry-run stub until then, so call sites can be wired today "
        "and the live branch lights up when #15 lands.\n"
        "  Fix: pass dry_run=True (the default) to validate the payload now. Track live-submission "
        "progress at https://github.com/unicef-drp/cso-toolkit/issues/15.")
