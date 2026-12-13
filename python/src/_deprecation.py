"""Old names of renamed functions (#363).

Up to v0.15.0 some functions had other names. They were renamed so that
every exported function starts with ``dw_`` and a family of functions puts
the family first (``dw_profile_*``, ``dw_provenance_*``). Each old name still
works: it runs the function under its new name, with the same arguments,
and warns once a session (a ``FutureWarning``, which Python shows by
default). The old names will be removed in a later minor release.

Mirror: the old names in the R package, documented in ``?csotoolkit-deprecated``.
"""
from __future__ import annotations

import functools
import warnings
from typing import Callable, Dict, Set

# old name -> new name; the same table as R's ?csotoolkit-deprecated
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

# Old names that have already warned in this session.
_seen: Set[str] = set()


def _deprecate_once(old: str, new: str) -> None:
    if old in _seen:
        return
    _seen.add(old)
    warnings.warn(
        f"[cso_toolkit.{old}] {old}() is deprecated; use {new}(), the same function under its new name.\n"
        f"  Fix: rename the call to {new}(). {old}() will be removed in a later minor release.",
        FutureWarning, stacklevel=3)


def renamed(old: str, function: Callable) -> Callable:
    """The function under its old name: warns once a session, then runs it."""
    new = function.__name__

    @functools.wraps(function)
    def old_name(*args, **kwargs):
        _deprecate_once(old, new)
        return function(*args, **kwargs)

    old_name.__name__ = old_name.__qualname__ = old
    old_name.__doc__ = (f"Deprecated: the old name of :func:`{new}`, which see.\n\n"
                        f"Runs {new}() with the same arguments and warns once a session.\n")
    return old_name
