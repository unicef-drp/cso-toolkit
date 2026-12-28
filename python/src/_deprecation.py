"""Old names of renamed functions, removed in v0.20.0 (#363).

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
"""
from __future__ import annotations

import types
from typing import Any, Callable, Dict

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
}

# The release that removed them.
REMOVED_IN = "v0.20.0"


class RemovedNameError(ImportError):
    """A name removed from cso_toolkit; the message names the function to call.

    An ``ImportError``, not an ``AttributeError``: in ``from cso_toolkit
    import <old name>`` Python replaces an ``AttributeError`` with its own
    "cannot import name", which would hide the message.
    """


def removed_message(old: str) -> str:
    """The message for a removed old name, as R's stub words it."""
    new = RENAMED[old]
    return (f"[cso_toolkit.{old}] {old}() was removed in {REMOVED_IN}; use {new}(), "
            f"the same function under its new name.\n"
            f"  Fix: rename the call to {new}().")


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
