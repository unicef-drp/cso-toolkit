"""dw_map_drive -- map the network drive from the user config (Windows).

Port of Stata's ``dw_map_drive`` and R's ``dw_map_drive()``.
"""

from __future__ import annotations

import getpass
import os
import subprocess
import sys
from pathlib import Path
from typing import Dict, List, Optional, Union

from . import _state
from .dw_warnings import _warn

__all__ = ["dw_map_drive"]


def _is_windows() -> bool:
    return sys.platform == "win32"


def _drive_letter(letter: Optional[str]) -> str:
    """``"z"``, ``"Z:/"`` -> ``"Z:"``; empty or ``None`` -> ``"Z:"``."""
    if not letter:
        letter = "Z:"
    return letter[0].upper() + ":"


def _drive_available(letter: str, timeout: float = 3) -> bool:
    """Whether ``letter`` has a drive behind it, answered within ``timeout``.

    ``os.path.isdir`` on a letter that is mapped to a share that cannot be
    reached (Z: off the VPN) can wait for the whole network timeout, so the
    letter is asked with ``vol`` in a child process with a time limit (#617),
    as the generated profile does. No answer in time counts as no drive.
    """
    try:
        proc = subprocess.run(["cmd", "/c", "vol", letter[:2]], capture_output=True, timeout=timeout)
    except (subprocess.TimeoutExpired, OSError):
        return False
    return proc.returncode == 0


def _net_use(args: List[str]) -> List[str]:
    """Run ``net use`` with ``args``; its output lines (stdout and stderr)."""
    res = subprocess.run(["net", "use", *args], capture_output=True, text=True)
    return (res.stdout + res.stderr).splitlines()


def _drive_remote(letter: str) -> str:
    """The "Remote name" behind ``letter`` from ``net use <letter>``, or ``""``."""
    for line in _net_use([letter]):
        if "Remote name" in line:
            return line.split("Remote name", 1)[1].strip()
    return ""


def _drive_config(config: Optional[Union[str, os.PathLike]] = None) -> Dict[str, Optional[str]]:
    """``dwZDrive`` and ``dwZDriveUNC`` from the user config.

    Each key is read from the user's block first, then from the top level,
    as the profile's ``user_setting()`` does. The user is USERNAME, then
    LOGNAME, USER, LNAME, then the system user. ``config=None`` reads
    ``<USERPROFILE or HOME>/.config/user_config.yml`` if it exists.
    """
    if config is None:
        home = os.environ.get("USERPROFILE") or os.environ.get("HOME") or os.path.expanduser("~")
        path = Path(home) / ".config" / "user_config.yml"
        if not path.exists():
            return {}
    else:
        path = Path(config)
        if not path.exists():
            raise FileNotFoundError(
                f"[cso_toolkit.dw_map_drive] Config file not found: {path}\n"
                "  Fix: pass the path of your user_config.yml, or pass `letter` and `unc`.")
    try:
        import yaml
    except ImportError as exc:  # pragma: no cover - the [yaml] extra is installed in tests
        raise ImportError(
            "[cso_toolkit.dw_map_drive] Reading user_config.yml needs PyYAML.\n"
            "  Fix: pip install \"cso-toolkit[yaml]\", or pass `letter` and `unc`.") from exc
    cfg = yaml.safe_load(path.read_text(encoding="utf-8"))
    if not isinstance(cfg, dict):
        cfg = {}
    user = next((os.environ[v] for v in ("USERNAME", "LOGNAME", "USER", "LNAME") if os.environ.get(v)),
                None) or getpass.getuser()
    block = cfg.get(user) if isinstance(cfg.get(user), dict) else {}

    def get(key: str) -> Optional[str]:
        x = block.get(key) if block.get(key) is not None else cfg.get(key)
        return None if x is None else str(x)

    return {"dwZDrive": get("dwZDrive"), "dwZDriveUNC": get("dwZDriveUNC")}


def dw_map_drive(letter: Optional[str] = None, unc: Optional[str] = None,
                 config: Optional[Union[str, os.PathLike]] = None, *,
                 persistent: bool = True, force: bool = False, dryrun: bool = False,
                 discover: bool = False, verbose: Optional[bool] = None,
                 debug: Optional[bool] = None) -> Dict[str, str]:
    """Map the configured network drive (default ``Z:``) with ``net use``.

    The letter and the share come from ``letter`` and ``unc``, else from
    ``dwZDrive`` and ``dwZDriveUNC`` in ``user_config.yml`` (the user's block
    first, then the top level, as the profile reads it). Safe by default: a
    letter that is already there is left alone when it points to the same
    share or to no share (a local disk); one that points elsewhere is
    remapped only with ``force=True``. Windows only.

    Parameters
    ----------
    letter
        The drive letter, such as ``"Z:"`` or ``"z"``. ``None`` reads
        ``dwZDrive`` from the config, else ``"Z:"``.
    unc
        The share, such as ``r"\\\\host\\share"``. ``None`` reads
        ``dwZDriveUNC`` from the config.
    config
        The user config file. ``None``:
        ``<USERPROFILE or HOME>/.config/user_config.yml``, if it exists.
    persistent
        Keep the mapping after a restart (default).
    force
        Remap a letter that points to another share.
    dryrun
        Show the ``net use`` commands and change nothing.
    discover
        Only report the share behind ``letter`` (default ``"Z:"``), for
        copying into ``dwZDriveUNC``.
    verbose, debug
        Progress messages and troubleshooting detail. ``None`` follows the
        session switch set by :func:`dw_verbosity`; debug implies verbose.

    Returns
    -------
    dict
        ``status`` (``"mapped"``, ``"already-mapped"``, ``"dryrun"``,
        ``"failed"`` or ``"discover"``), ``letter`` (upper case, with a
        colon) and ``unc`` (for ``discover``, the share found, ``""`` if
        none). A failed mapping also warns with what ``net use`` said.

    Raises
    ------
    OSError
        Not on Windows.
    ValueError
        No share to map, or the letter points to another share and
        ``force`` is not set.
    FileNotFoundError
        ``config`` was given and does not exist.

    Examples
    --------
    Show what would be run; nothing is mapped (Windows):

    >>> from cso_toolkit import dw_map_drive
    >>> res = dw_map_drive(letter="y", unc="//host/share", dryrun=True)   # doctest: +SKIP
    >>> res["status"], res["letter"]                                      # doctest: +SKIP
    ('dryrun', 'Y:')
    """
    v, d = _state._vd(verbose, debug)

    def say(msg: str) -> None:
        if v:
            print(f"[cso_toolkit.dw_map_drive] {msg}")

    if not _is_windows():
        raise OSError(
            f"[cso_toolkit.dw_map_drive] Maps a Windows network drive; this session is {sys.platform}.\n"
            "  Fix: mount the share with your system's own tools.")
    if discover:
        letter = _drive_letter(letter)
        remote = _drive_remote(letter)
        if remote:
            say(f"{letter} is mapped to: {remote}  -> add to user_config.yml:  dwZDriveUNC: '{remote}'")
        else:
            say(f"No mapping found on {letter}.")
        return {"status": "discover", "letter": letter, "unc": remote}
    if letter is None or unc is None:
        cfg = _drive_config(config)
        if d:
            print(f"[cso_toolkit.dw_map_drive:debug] config: dwZDrive={cfg.get('dwZDrive') or ''} | "
                  f"dwZDriveUNC={cfg.get('dwZDriveUNC') or ''}")
        if letter is None:
            letter = cfg.get("dwZDrive")
        if unc is None:
            unc = cfg.get("dwZDriveUNC")
    letter = _drive_letter(letter)
    if not unc:
        raise ValueError(
            "[cso_toolkit.dw_map_drive] No share to map.\n"
            f"  Fix: set 'dwZDriveUNC' in your user_config.yml, or pass `unc`. If {letter} is "
            "already mapped, run dw_map_drive(discover=True) to read its share.")

    def result(status: str) -> Dict[str, str]:
        return {"status": status, "letter": letter, "unc": unc}

    avail = _drive_available(letter)
    current = _drive_remote(letter)
    if d:
        print(f"[cso_toolkit.dw_map_drive:debug] {letter}: available={avail} | current share={current}")
    if avail:
        if current == unc or not current:
            say(f"{letter} already mapped: nothing to do.")
            return result("already-mapped")
        if not force:
            raise ValueError(
                f"[cso_toolkit.dw_map_drive] {letter} is mapped to a different share ({current}).\n"
                f"  Fix: pass force=True to remap it to {unc}.")
    del_args = [letter, "/delete", "/y"]
    map_args = [letter, unc, f"/persistent:{'yes' if persistent else 'no'}"]
    remap = avail and force
    if dryrun:
        if remap:
            say("[dryrun] net use " + " ".join(del_args))
        say(f'[dryrun] net use {letter} "{unc}" {map_args[2]}')
        return result("dryrun")
    if remap:
        _net_use(del_args)
    out = _net_use(map_args)
    # A share just mapped over a slow connection gets longer to answer
    if _drive_available(letter, timeout=15):
        say(f"Mapped {letter} -> {unc} (persistent: {bool(persistent)}).")
        return result("mapped")
    _warn(
        "DRIVE_NOT_MAPPED", "dw_map_drive",
        f"Failed to map {letter} -> {unc}. net use said:\n  " + "\n  ".join(out),
        why="Windows could not reach the share, or was refused.",
        fix="check the share name and that you are on the network (VPN), then run again.")
    return result("failed")
