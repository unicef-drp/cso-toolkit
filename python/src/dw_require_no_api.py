"""dw_require_no_api(): stop a reviewer session before a live API call.

Same behaviour as R's ``dw_require_no_api()`` and the Stata command.
"""
from __future__ import annotations

from typing import Optional

from . import _state


def dw_require_no_api(context: Optional[str] = None) -> dict:
    """Stop a reviewer session before a live API call.

    A reviewer reruns a pipeline from the producer's frozen caches, so a
    script that is about to reach a live API calls ``dw_require_no_api()``
    first. In a reviewer session (``dw_mode`` is ``"reviewer"``) it raises
    the toolkit's error envelope; in any other session, a producer's or one
    with no mode set, it returns and the script goes on.
    :func:`dw_api_fetch` makes the same check itself; this is for a network
    call the toolkit does not make, such as a direct download.

    A profile written by :func:`dw_profile_create` defines its own
    ``dw_require_no_api(context=None)``; it does the same.

    Parameters
    ----------
    context
        Optional. Where the call is made, such as ``"ed/06_pull_uis"``;
        shown in the error.

    Returns
    -------
    dict
        ``dw_mode`` (the session's mode, ``""`` if none) and ``context``.

    Raises
    ------
    PermissionError
        The session is in reviewer mode.

    Examples
    --------
    >>> from cso_toolkit import _state, dw_require_no_api
    >>> _state.configure(dw_mode="producer")
    >>> dw_require_no_api(context="xx/01_pull")["dw_mode"]
    'producer'
    >>> _state.configure(dw_mode="reviewer")
    >>> dw_require_no_api(context="xx/01_pull")
    Traceback (most recent call last):
    ...
    PermissionError: [cso_toolkit.dw_require_no_api] Reviewer mode forbids live API calls (context: xx/01_pull)...
    """
    mode = _state.dw_mode or ""
    if mode == "reviewer":
        ctx = f" (context: {context})" if context else ""
        raise PermissionError(
            f"[cso_toolkit.dw_require_no_api] Reviewer mode forbids live API calls{ctx}.\n"
            "  Why: reviewer sessions must read frozen producer caches to preserve vintage "
            "permanence; any live API call breaks provenance.\n"
            "  Fix: switch the call to dw_use() against the frozen cache, or re-run in producer mode.")
    return {"dw_mode": mode, "context": context}
