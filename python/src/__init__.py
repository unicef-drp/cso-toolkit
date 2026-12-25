"""cso-toolkit Python helpers.

Python port of the R helpers shipped at ``r/R/`` in the same repo.  Same
behaviour contract; mode-aware path routing, cached external-API access,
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
from .dw_mkdir import dw_mkdir
from .dw_map_drive import dw_map_drive
from .dw_provenance import dw_provenance_diff, dw_provenance_read

# Collaboration model (dw_project.py)
from .dw_project import (
    dw_collaboration,
    dw_set_collaboration,
)
from .dw_require_no_api import dw_require_no_api

# API helpers (dw_api.py)
from .dw_api import (
    dw_api_cached,
    dw_api_fetch,
    dw_api_inventory,
)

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

# Old names of renamed functions (#363): each warns once a session, then
# runs the function under its new name (_deprecation.py).
# Each is also set in the module that defines the new name, where the old
# name lived up to v0.15.0, so `from cso_toolkit.<module> import <old name>`
# keeps working; the package and the module share one wrapper.
import sys as _sys  # noqa: E402

from ._deprecation import RENAMED as _RENAMED, renamed as _renamed  # noqa: E402

for _old, _new in _RENAMED.items():
    globals()[_old] = _renamed(_old, globals()[_new])
    setattr(_sys.modules[globals()[_new].__module__], _old, globals()[_old])
del _old, _new, _sys

__all__ = [
    "_state",
    # IO
    "dw_save", "dw_use", "dw_compare", "dw_profile_diff", "dw_merge", "dw_isid",
    "dw_verify_z", "dw_resolve_path", "dw_is_canonical", "dw_stage",
    "dw_root", "dw_default_unicef_allowlist",
    "dw_toolkit_version",
    "dw_verbosity",
    "dw_mkdir",
    "dw_map_drive",
    # Deposit inputs and run provenance
    "dw_fetch_inputs", "dw_check_deposit", "dw_provenance_read", "dw_provenance_diff",
    # Collaboration model
    "dw_collaboration", "dw_set_collaboration",
    # API
    "dw_api_fetch", "dw_api_cached", "dw_api_inventory", "dw_publish",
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
    # Old names of renamed functions; each warns once a session (#363).
    # The same names as _deprecation.RENAMED (a test checks).
    "aggregate_data", "aggregate_data_v2", "apply_time_window", "generate_agg_footnote",
    "generate_markdown_report", "process_all_csv_files", "create_sector_script",
    "test_scripts", "create_profile", "dw_create_profile", "review_profile",
    "dw_review_profile", "dw_read_provenance", "dw_diff_profile",
]

__version__ = "0.19.3"
