"""dw_require_no_api(): stop before a live API call unless this is a producer's session.

Same behaviour as R's ``dw_require_no_api()`` and the Stata command.
"""
from __future__ import annotations

from typing import Optional

from . import _state
from .dw_warnings import _stop


def dw_require_no_api(context: Optional[str] = None) -> dict:
    """Stop before a live API call unless this is a producer's session.

    A reviewer reruns a pipeline from the producer's frozen fetches, so a
    script that is about to reach a live API calls ``dw_require_no_api()``
    first.  It returns, and the script goes on, only in a session that may
    call an API: ``dw_mode`` is ``"producer"`` and ``dw_apis_allowed`` is
    ``True``, as the profile sets them.  In any other session it raises the
    toolkit's error envelope: a reviewer's, one with no mode set, and one
    where a script switched live calls off with ``dw_apis_allowed=False``.

    :func:`dw_api_fetch` follows the same rule when it is about to call an
    API; this is for a network call the toolkit does not make, such as a
    direct download.

    A profile written by :func:`dw_profile_create` defines its own
    ``dw_require_no_api(context=None)``.  It stops a reviewer's session.

    Parameters
    ----------
    context
        Optional. Where the call is made, such as ``"ed/06_pull_uis"``;
        shown in the error.

    Returns
    -------
    dict
        ``dw_mode`` (``"producer"``) and ``context``.

    Raises
    ------
    PermissionError
        The session is not a producer's, or ``dw_apis_allowed`` is not true.

    Examples
    --------
    >>> from cso_toolkit import _state, dw_require_no_api
    >>> _state.configure(dw_mode="producer", dw_apis_allowed=True)
    >>> dw_require_no_api(context="xx/01_pull")["dw_mode"]
    'producer'
    >>> _state.configure(dw_mode="reviewer")
    >>> dw_require_no_api(context="xx/01_pull")
    Traceback (most recent call last):
    ...
    cso_toolkit.dw_warnings.DwPermissionError: [cso_toolkit.dw_require_no_api] NETWORK_NOT_ALLOWED: Reviewer mode forbids live API calls (context: xx/01_pull)...
    """
    from .dw_api import _live_refusal

    refusal = _live_refusal()
    mode = _state._mode("dw_require_no_api") or ""
    if refusal is not None:
        ctx = f" (context: {context})" if context else ""
        raise _stop("NETWORK_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.dw_require_no_api] {refusal} forbids live API calls{ctx}.\n"
            + ("  Why: reviewer sessions must read frozen producer caches to preserve vintage "
               "permanence; any live API call breaks provenance.\n"
               "  Fix: switch the call to dw_use() against the frozen cache, or re-run in producer mode."
               if mode == "reviewer" else
               "  Why: a live call needs a producer's session: dw_mode is producer and dw_apis_allowed is True.\n"
               "  Fix: run the profile, which sets both; or read a frozen copy with dw_api_fetch() or dw_use()."))
    return {"dw_mode": mode, "context": context}
