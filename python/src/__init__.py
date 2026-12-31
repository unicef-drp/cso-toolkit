"""cso-toolkit Python helpers.

Python port of the R helpers shipped at ``r/R/`` in the same repo.  Same
behaviour contract; mode-aware path routing, frozen external-API fetches,
provenance sidecars, and version-drift detection.

The two main entry points mirror their R counterparts:

>>> from cso_toolkit import dw_save, dw_use, dw_api_fetch
>>> df = dw_use(name="dw_ed_edu.csv", sector="ed", kind="wrk")

Session state (mode, paths, Z: drive availability) is configured via
:mod:`cso_toolkit._state` — typically once at profile load time.
"""

from __future__ import annotations

from . import _state  # re-export the configuration module

# IO helpers (dw_io.py)
from .dw_io import (
    dw_compare,
    dw_profile_diff,
    dw_default_unicef_allowlist,
    dw_is_canonical,
    dw_isid,
    dw_merge,
    dw_resolve_path,
    dw_root,
    dw_save,
    dw_stage,
    dw_toolkit_version,
    dw_use,
    dw_verbosity,
    dw_verify_z,
)

# Inputs from the canonical deposit (dw_deposit.py) and run provenance
# (dw_provenance.py); ports of the R helpers (#152)
from .dw_deposit import dw_check_deposit, dw_fetch_inputs
# Original source files, as published (dw_download.py)
from .dw_download import dw_download_files, dw_download_raw, dw_unzip
from .dw_mkdir import dw_mkdir
from .dw_map_drive import dw_map_drive
from .dw_provenance import dw_provenance_diff, dw_provenance_read
from .dw_warnings import (  # the classes, to catch by
    DwDeprecationWarning as DwDeprecationWarning, DwError as DwError, DwWarning as DwWarning, dw_warnings)

# Collaboration model (dw_project.py)
from .dw_project import (
    dw_collaboration,
    dw_current_user,
    dw_set_collaboration,
)
from .dw_require_no_api import dw_require_no_api

# API helpers (dw_api.py)
from .dw_api import (
    dw_api_fetch,
    dw_api_inventory,
    dw_use_fetch,
)

# The places of a file, and its record in Git (dw_places.py)
from .dw_places import dw_commit_manifests, dw_sync_places

# An old copy on Z:, replaced by a reviewer (dw_review.py)
from .dw_review import dw_replace_z

# Helix submission, dry run only (dw_publish.py)
from .dw_publish import dw_publish

# Sync helpers (cso_toolkit_sync.py)
from .cso_toolkit_sync import (
    cso_toolkit_check,
    cso_toolkit_diff,
    cso_toolkit_pull,
    cso_toolkit_sync,
    cso_toolkit_update,
)

# Aggregation helpers (aggregate_data.py)
from .aggregate_data import (
    dw_aggregate_data,
    dw_aggregate_data_v2,
    dw_apply_time_window,
    dw_generate_agg_footnote,
)

# Survey-weight redistribution
from .dw_nestweight import dw_nestweight

# Demographics helpers
from .dw_pop import dw_pop
from .dw_groupings import dw_groupings, dw_aggregate_groupings

# Markdown reporter
from .generate_markdown_report import (
    dw_generate_markdown_report,
    dw_process_all_csv_files,
)

# Scaffolding
from .create_sector_script import (
    create_dw_sector_script,
    dw_create_sector_script,
)
from .profile_helpers import (
    dw_profile_create,
    dw_profile_review,
)

# Repository scaffolding (create_project.py)
from .create_project import (
    create_official_stats_project,
    create_research_project,
)

# Contract auditor
from .test_scripts import dw_test_scripts

# Old names of functions, removed in v0.20.0 (#363) and v0.21.0 (#307): asking the
# package, or the module that defines the new name (where the old name lived
# up to v0.15.0), for one raises RemovedNameError with a message naming the
# function to call (_deprecation.py). Neither keeps the old names. Four old
# names are also names of this package's modules: calling such a module
# raises the same error.
import sys as _sys  # noqa: E402
import types as _types  # noqa: E402

from ._deprecation import (  # noqa: E402
    RENAMED as _RENAMED, RemovedNameModule as _RemovedNameModule,
    module_getattr as _module_getattr)

__getattr__ = _module_getattr(__name__)
for _module in sorted({globals()[_new].__module__ for _new in _RENAMED.values()}):
    _sys.modules[_module].__getattr__ = _module_getattr(_module)
for _old in _RENAMED:
    if isinstance(globals().get(_old), _types.ModuleType):
        globals()[_old].__class__ = _RemovedNameModule
del _module, _old, _sys, _types

__all__ = [
    "_state",
    # IO
    "dw_save", "dw_use", "dw_compare", "dw_profile_diff", "dw_merge", "dw_isid",
    "dw_verify_z", "dw_resolve_path", "dw_is_canonical", "dw_stage",
    "dw_root", "dw_default_unicef_allowlist",
    "dw_toolkit_version",
    "dw_verbosity", "dw_warnings",
    "dw_mkdir",
    "dw_map_drive",
    # Deposit inputs and run provenance
    "dw_fetch_inputs", "dw_check_deposit", "dw_provenance_read", "dw_provenance_diff",
    "dw_download_raw", "dw_download_files", "dw_unzip",
    "dw_sync_places", "dw_commit_manifests", "dw_replace_z",
    # Collaboration model
    "dw_collaboration", "dw_set_collaboration", "dw_current_user",
    # API
    "dw_api_fetch", "dw_api_inventory", "dw_use_fetch", "dw_publish",
    # Sync
    "cso_toolkit_check", "cso_toolkit_diff", "cso_toolkit_pull", "cso_toolkit_sync",
    "cso_toolkit_update",
    # Aggregation
    "dw_aggregate_data", "dw_aggregate_data_v2",
    "dw_apply_time_window", "dw_generate_agg_footnote",
    # Other
    "dw_nestweight",
    "dw_pop", "dw_groupings", "dw_aggregate_groupings",
    "dw_generate_markdown_report", "dw_process_all_csv_files",
    "dw_create_sector_script", "create_dw_sector_script",
    "dw_profile_create", "dw_profile_review",
    "create_research_project", "create_official_stats_project",
    "dw_test_scripts",
    "dw_require_no_api",
    # The old names of renamed functions were removed in v0.20.0 (#363): none
    # is listed here (a test checks).
]

__version__ = "0.24.0"
