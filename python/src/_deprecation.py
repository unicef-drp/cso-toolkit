"""Old names of functions and arguments, removed in v0.20.0 (#363) and v0.21.0 (#307, #615).

Up to v0.15.0 some functions had other names. They were renamed so that
every exported function starts with ``dw_`` and a family of functions puts
the family first (``dw_profile_*``, ``dw_provenance_*``). The old names warned
once a session from v0.16.0 and were removed in v0.20.0.

The package keeps none of them. Asking the package, or the module where an
old name lived up to v0.15.0, for one raises :class:`RemovedNameError`, whose
message names the function to call: ``cso_toolkit.aggregate_data_v2(...)``
and ``from cso_toolkit import aggregate_data_v2`` both say to use
``dw_aggregate_data_v2()``, instead of a bare "has no attribute" or
"cannot import name".

Four old names are also the names of modules of the package
(``aggregate_data``, ``create_sector_script``, ``generate_markdown_report``,
``test_scripts``), so ``cso_toolkit.<name>`` is that module. Calling one of
those modules raises the same error, so ``cso_toolkit.aggregate_data(df)``
and ``from cso_toolkit import aggregate_data`` followed by a call also name
the function to call; the module itself works as before.

Mirror: R keeps each old name as a stub that stops with the same message,
documented in ``?csotoolkit-defunct``. The list that consumers' updates read
is conformance/removed_names.json; tests check that this table follows it.

Arguments renamed in v0.21.0 stay as a last keyword of their function, with
:data:`RENAMED_ARG` as the default: a call that uses one raises
:class:`RenamedArgumentError`, whose message gives the new name.
"""
from __future__ import annotations

import types
from typing import Any, Callable, Dict

from . import _state

# old name -> new name; the same table as R's ?csotoolkit-defunct (R also
# has dw_regions -> dw_aggregate_groupings, a name Python never had)
RENAMED: Dict[str, str] = {
    "aggregate_data": "dw_aggregate_data",
    "aggregate_data_v2": "dw_aggregate_data_v2",
    "apply_time_window": "dw_apply_time_window",
    "generate_agg_footnote": "dw_generate_agg_footnote",
    "generate_markdown_report": "dw_generate_markdown_report",
    "process_all_csv_files": "dw_process_all_csv_files",
    "create_sector_script": "dw_create_sector_script",
    "test_scripts": "dw_test_scripts",
    "create_profile": "dw_profile_create",
    "dw_create_profile": "dw_profile_create",
    "review_profile": "dw_profile_review",
    "dw_review_profile": "dw_profile_review",
    "dw_read_provenance": "dw_provenance_read",
    "dw_diff_profile": "dw_profile_diff",
    "dw_api_cached": "dw_api_fetch",
}

# The release that removed them, and the one that removed those not listed there.
REMOVED_IN = "v0.20.0"
_REMOVED_LATER = {"dw_api_cached": "v0.21.0"}

# The advice for a name whose replacement is another function, not the same
# one renamed.
_OTHER_FUNCTION = {
    "dw_api_cached": "call dw_api_fetch() with the same api and key: it reads the frozen copy, "
                     "and in a reviewer session it never calls the API.",
}


class RemovedNameError(ImportError):
    """A name removed from cso_toolkit; the message names the function to call.

    An ``ImportError``, not an ``AttributeError``: in ``from cso_toolkit
    import <old name>`` Python replaces an ``AttributeError`` with its own
    "cannot import name", which would hide the message.
    """


def removed_message(old: str) -> str:
    """The message for a removed old name, as R's stub words it."""
    new = RENAMED[old]
    since = _REMOVED_LATER.get(old, REMOVED_IN)
    if old in _OTHER_FUNCTION:
        return (f"[cso_toolkit.{old}] {old}() was removed in {since}; use {new}().\n"
                f"  Fix: {_OTHER_FUNCTION[old]}")
    return (f"[cso_toolkit.{old}] {old}() was removed in {since}; use {new}(), "
            f"the same function under its new name.\n"
            f"  Fix: rename the call to {new}().")


class _NotGiven:
    """The default of an argument's old name: the call did not use it."""

    def __repr__(self) -> str:
        return "<renamed>"


RENAMED_ARG: Any = _NotGiven()


class RenamedArgumentError(TypeError):
    """A call used an argument's old name; the message gives the new one."""


def args_renamed(fn: str, renamed: Dict[str, str], given: Dict[str, Any]) -> None:
    """Raise when a call used an argument's old name, as R's
    ``.dw_args_renamed()``. ``renamed`` maps old names to new ones; ``given``
    holds the values the call passed under the old names."""
    used = [(old, new) for old, new in renamed.items() if given.get(old, RENAMED_ARG) is not RENAMED_ARG]
    if used:
        from .dw_warnings import _stop
        raise _stop("ARGUMENT_RENAMED", RenamedArgumentError,
            f"[cso_toolkit.{fn}] " + " and ".join(f"`{o}` was renamed `{n}`" for o, n in used)
            + " in v0.21.0.\n  Fix: write "
            + " and ".join(f"`{n}=` in place of `{o}=`" for o, n in used) + ".")


def reviewer_no_overwrite(fn: str, what: str, overwrite: Any = True) -> None:
    """Raise when a reviewer or publisher session asks to replace data: only a
    producer replaces it (#307, #604, #615). As R's
    ``.dw_reviewer_no_overwrite()``."""
    mode = _state._mode(fn)
    if overwrite and mode in ("reviewer", "publisher"):
        from .dw_warnings import _stop
        raise _stop("WRITE_NOT_ALLOWED", PermissionError,
            f"[cso_toolkit.{fn}] A {mode} session does not replace {what}.\n"
            f"  Why: `overwrite` is for the producer; a {mode} works from what the producer deposited.\n"
            "  Fix: call without `overwrite`, or ask the producer to replace it.")


def not_publisher(fn: str, what: str) -> None:
    """Raise in a publisher's session, which checks what was deposited and
    writes the record of the publication, nothing else (#604). ``what`` says
    what the function does, as in "saves no data". As R's
    ``.dw_not_publisher()``."""
    if _state._mode(fn) != "publisher":
        return
    from .dw_warnings import _stop
    raise _stop("WRITE_NOT_ALLOWED", PermissionError,
        f"[cso_toolkit.{fn}] A publisher session {what}.\n"
        "  Why: publishing checks what the producer deposited and a reviewer confirmed; the one thing it "
        "writes is the record of the publication (dw_publish()).\n"
        "  Fix: run this in a producer or a reviewer session (set dw_mode).")


class RemovedNameModule(types.ModuleType):
    """A module named like a removed function: calling it raises RemovedNameError.

    The package sets it as the class of each such module, which otherwise
    works as before.
    """

    def __call__(self, *args: Any, **kwargs: Any) -> Any:
        raise RemovedNameError(removed_message(self.__name__.rsplit(".", 1)[-1]))


def module_getattr(module_name: str) -> Callable[[str], Any]:
    """A module ``__getattr__`` that raises RemovedNameError for an old name.

    Python calls it only for a name the module does not have; any name other
    than an old one gets the usual ``AttributeError``, so ``hasattr()`` and
    ``getattr(module, name, default)`` behave as before for those.
    """
    def __getattr__(name: str) -> Any:
        if name in RENAMED:
            raise RemovedNameError(removed_message(name))
        raise AttributeError(f"module {module_name!r} has no attribute {name!r}")

    return __getattr__
