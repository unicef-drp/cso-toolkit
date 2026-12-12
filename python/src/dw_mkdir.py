"""dw_mkdir -- create nested folders under an existing parent.

Port of Stata's ``dw_mkdir`` and R's ``dw_mkdir()``.
"""

from __future__ import annotations

import os
import re
from typing import Optional, Union

from . import _state

__all__ = ["dw_mkdir"]


def dw_mkdir(parent: Union[str, os.PathLike], newfolders: str, *,
             verbose: Optional[bool] = None, debug: Optional[bool] = None) -> str:
    """Create every missing folder of ``newfolders`` under ``parent``.

    Folders that already exist are left alone, so a second call does
    nothing. ``parent`` must exist: a missing parent usually means a typo,
    so the call raises the toolkit's error envelope and creates nothing.
    ``newfolders`` may use ``/`` or ``\\`` between folders.

    Parameters
    ----------
    parent
        An existing folder.
    newfolders
        The folders to create under ``parent``, such as ``"a/b/c"``.
    verbose, debug
        Progress messages and troubleshooting detail. ``None`` follows the
        session switch set by :func:`dw_verbosity`; debug implies verbose.

    Returns
    -------
    str
        The full path of the last folder, ``parent/newfolders`` with ``/``
        between folders.

    Raises
    ------
    FileNotFoundError
        ``parent`` does not exist.
    ValueError
        ``newfolders`` names no folder.
    OSError
        A folder cannot be created (a file of that name is in the way, or
        the location is not writable).

    Examples
    --------
    >>> import tempfile
    >>> from cso_toolkit import dw_mkdir
    >>> root = tempfile.mkdtemp()
    >>> out = dw_mkdir(root, "output/tables/2026", verbose=False)
    >>> out.endswith("/output/tables/2026")
    True
    """
    v, d = _state._vd(verbose, debug)
    if not isinstance(newfolders, str):
        raise ValueError(
            "[cso_toolkit.dw_mkdir] `newfolders` must be one path, such as \"a/b/c\".\n"
            "  Fix: pass the folders to create under `parent` as a single string.")
    parts = [p for p in re.split(r"[/\\]", newfolders) if p]
    if not parts:
        raise ValueError(
            "[cso_toolkit.dw_mkdir] `newfolders` names no folder.\n"
            "  Fix: pass the folders to create under `parent`, such as \"a/b/c\".")
    parent = os.fspath(parent)
    if not parent or not os.path.isdir(parent):
        raise FileNotFoundError(
            f"[cso_toolkit.dw_mkdir] Parent folder [{parent}] does not exist.\n"
            "  Fix: pass an existing folder as `parent`; dw_mkdir creates only the "
            "folders in `newfolders`.")
    path = re.sub(r"[/\\]+$", "", parent)
    for p in parts:
        path = f"{path}/{p}"
        if d:
            print(f"[cso_toolkit.dw_mkdir:debug] {path} {'exists' if os.path.isdir(path) else 'created'}")
        if not os.path.isdir(path):
            try:
                os.mkdir(path)
            except OSError as exc:
                raise OSError(
                    f"[cso_toolkit.dw_mkdir] Cannot create folder [{path}].\n"
                    f"  Why: {exc.strerror or exc}; a file of that name may exist, or the "
                    "folder may not be writable.\n"
                    "  Fix: remove or rename what is in the way, or choose another `parent`."
                ) from exc
    if v:
        print(f"[cso_toolkit.dw_mkdir] Folder [{path}] was created or already existed.")
    return path
