"""Use case A: produce an indicator file.

A producer reads a frozen API download and an earlier input, checks the
keys, joins them, saves the result to the canonical working-data folder
(which writes the provenance sidecar and copies the file to Z:), compares
it with the previous vintage and checks the Z: copy.

Everything happens in a temporary folder that stands in for the Teams
folders and the Z: drive, so the script runs offline anywhere. Run it from
the repository root, with the package installed:
    python examples/a-produce-an-indicator/python.py
Twins: r.R and stata.do in this folder.
"""

import os
import shutil
import sys
import tempfile
import warnings
from pathlib import Path

import pandas as pd

from cso_toolkit import (_state, dw_api_fetch, dw_compare, dw_is_canonical, dw_isid,
                         dw_map_drive, dw_merge, dw_mkdir, dw_resolve_path, dw_root, dw_save,
                         dw_use, dw_use_fetch, dw_verbosity, dw_verify_z, dw_warnings)

fixtures = Path(os.environ.get("CSO_FIXTURES", "conformance/fixtures"))

# 1. The session: a producer, quiet, with every root in a temporary folder
dw_verbosity(verbose=False)
root = Path(tempfile.mkdtemp(prefix="use_case_a_"))
teams, z_drive = root / "teams", root / "z"
_state.configure(
    teamsFolder=str(teams), teamsFolderCanonical=str(teams),
    teamsRawData=str(teams / "raw"), teamsRawDataCanonical=str(teams / "raw"),
    teamsWrkData=str(teams / "wrk"), teamsWrkDataCanonical=str(teams / "wrk"),
    dwZDrive=str(z_drive), dw_z_available=True, dw_mode="producer")

# On a Windows laptop the network share behind Z: is mapped once, from the
# letter and share in user_config.yml. Here only a dry run, with the letter
# and share given, so nothing is mapped and no config is read.
if sys.platform == "win32":
    dw_map_drive(letter="Y:", unc=r"\\host\share", dryrun=True, force=True)

# 2. Where things go
assert Path(dw_root("wrk")) == teams / "wrk"
out_path = dw_resolve_path(name="dw_xx_example.csv", sector="xx", kind="wrk")

# 3. The inputs: an API download already frozen (dw_api_fetch() put
#    it there, with its Z: copy), and a country list
for side in (teams, z_drive):
    side.mkdir()
    dw_mkdir(side, "raw/_apis/wb")
    shutil.copy(fixtures / "compare_current.csv", side / "raw" / "_apis" / "wb" / "wb_example.csv")
with warnings.catch_warnings():
    warnings.simplefilter("ignore")
    obs = dw_api_fetch("wb", fetch_key="wb_example")
    coded = dw_warnings()["code"]  # this copy was put there by hand: it has no record
    # A script that only uses the copy reads it with dw_use_fetch(), which never
    # calls the API, and stops with the name of the script that fetches when there is none
    again = dw_use_fetch("wb", fetch_key="wb_example", script="01_fetch.py")
assert again.equals(obs)
names_tbl = pd.read_csv(fixtures / "merge_right.csv")

# 4. Check the keys, then join (one name per country)
dw_isid(obs, keys=["REF_AREA", "TIME_PERIOD"], where="API download")
joined = dw_merge(obs, names_tbl, by=["REF_AREA"], how="1:1")

# 5. Save: the sidecar is written and the file is copied to Z:
saved = dw_save(joined, name="dw_xx_example.csv", sector="xx", kind="wrk",
                isid=["REF_AREA", "TIME_PERIOD"],
                metadata={"title": "Example indicator", "vintage": "2026-12"})

# 6. Compare with the previous vintage
previous = pd.read_csv(fixtures / "compare_reference.csv")
cmp = dw_compare(dw_use(name="dw_xx_example.csv", sector="xx", kind="wrk"),
                 previous, by=["REF_AREA", "TIME_PERIOD"],
                 value_cols=["OBS_VALUE"], numeric_value_cols=["OBS_VALUE"])

# 7. Is the Z: copy the same file?
z = dw_verify_z(saved, compare="sha256")

summary = cmp["summary"].iloc[0]
result = pd.DataFrame({
    "step": ["saved_where_resolved", "canonical", "rows_saved", "sidecar",
             "added", "removed", "changed", "z_status", "coded_warnings"],
    "value": [str(Path(saved).resolve() == Path(out_path).resolve()).lower(),
              str(dw_is_canonical(saved)).lower(), len(joined),
              str(Path(saved + ".provenance.json").exists()).lower(),
              summary["added"], summary["removed"], summary["changed"], z["status"],
              ",".join(coded)]})
print(result.to_string(index=False))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
