"""Use case C: review someone's run.

A producer has deposited two input files and an output on Teams, with a
copy on Z:. A reviewer copies the inputs into a local folder, checks them
against the deposit, replaces an old copy of the output on Z:, takes a
copy of the output into the sandbox, reruns the step, and compares the rerun with the producer's
output: the inputs recorded in the two provenance sidecars, then the
values.

The deposit is the made-up one in conformance/fixtures/deposit/, and every
folder is temporary, so the script runs offline anywhere. Run it from the
repository root, with the package installed:
    python examples/c-review-a-run/python.py
Twins: r.R and stata.do in this folder.
"""

import hashlib
import os
import re
import shutil
import tempfile
import time
import warnings
from pathlib import Path

import pandas as pd

from cso_toolkit import (_state, dw_check_deposit, dw_compare, dw_profile_diff,
                         dw_fetch_inputs, dw_provenance_diff, dw_provenance_read,
                         dw_replace_z, dw_require_no_api, dw_save, dw_stage, dw_verbosity)

fixtures = Path(os.environ.get("CSO_FIXTURES", "conformance/fixtures"))
dw_verbosity(verbose=False)


def the_step(files):
    """The step under review: one row per country, the sum of its input values."""
    rows = pd.concat([pd.read_csv(f) for f in files])
    out = rows.groupby("Country", as_index=False)["Value"].sum()
    return out.rename(columns={"Country": "REF_AREA", "Value": "OBS_VALUE"})


# 1. The folders: Teams (the deposit), its Z: copy, and the reviewer's
#    sandbox and local input folder
root = Path(tempfile.mkdtemp(prefix="use_case_c_"))
teams, sandbox, z_drive = root / "teams", root / "sandbox", root / "z"
local_inputs = root / "local" / "inputs"
shutil.copytree(fixtures / "deposit" / "teams" / "inputs", teams / "inputs")
sandbox.mkdir()
z_drive.mkdir()
_state.configure(teamsFolderCanonical=str(teams), teamsRawDataCanonical=str(teams),
                 teamsWrkDataCanonical=str(teams), dwZDrive=str(z_drive),
                 dw_z_available=True)

# 2. What the producer did: ran the step on the deposited inputs and saved
#    the output with the inputs it used in its provenance sidecar. The first
#    time one input was missing; the second time Z: was not connected, which
#    dw_save() warns about, so Z: still has the first output.
_state.configure(dw_mode="producer", teamsFolder=str(teams), teamsRawData=str(teams),
                 teamsWrkData=str(teams))
deposited = sorted(p for p in (teams / "inputs").rglob("*.csv")
                   if re.search(r"_20[0-9]{2}\.csv$", p.name))
producer_inputs = pd.DataFrame({
    "file": [p.relative_to(teams / "inputs").as_posix() for p in deposited],
    "sha256": [hashlib.sha256(p.read_bytes()).hexdigest() for p in deposited]})
dw_save(the_step(deposited[:1]), str(teams / "out" / "totals.csv"),
        metadata={"inputs": producer_inputs[:1]})
time.sleep(1.1)  # the records have the time to the second
_state.configure(dw_z_available=False)
with warnings.catch_warnings():
    warnings.simplefilter("ignore")
    dw_save(the_step(deposited), str(teams / "out" / "totals.csv"),
            metadata={"inputs": producer_inputs}, overwrite=True, force=True)
_state.configure(dw_z_available=True)

# 3. The reviewer's session: reads canonical folders, writes to the sandbox
_state.configure(dw_mode="reviewer", teamsFolder=str(sandbox), teamsRawData=str(sandbox),
                 teamsWrkData=str(sandbox))
# A reviewer never calls a live API: the guard stops the session first
try:
    dw_require_no_api(context="xx/live_fetch")
    live_api_refused = False
except PermissionError:
    live_api_refused = True

# 4. Copy the inputs from the deposit, then check them against it
manifest = dw_fetch_inputs(local_root=str(local_inputs), rel_dir="inputs",
                           pattern=r"_20[0-9]{2}\.csv$", teams_root=str(teams))
check = dw_check_deposit([str(local_inputs / f) for f in manifest["file"]],
                         local_root=str(local_inputs), rel_dir="inputs",
                         teams_root=str(teams))

# 5. Z: has the producer's first output: replace it with the deposit's file.
#    Then a copy of the output in the sandbox, checked against Z:
canonical_out = teams / "out" / "totals.csv"
old_copy = dw_replace_z(canonical_out)
staged = dw_stage(str(canonical_out))

# 6. Rerun the step on the local inputs and save it in the sandbox, under
#    its own name so it does not replace the staged copy
rerun = dw_save(the_step([local_inputs / f for f in manifest["file"]]),
                str(sandbox / "out" / "totals_rerun.csv"),
                metadata={"inputs": manifest[["file", "sha256"]]})

# 7. Same inputs? Same values? The two files are read here and passed as
#    data frames: given a sandbox path, a reviewer's dw_use() reads the
#    canonical copy first.
previous = dw_provenance_read(str(canonical_out))
inputs = dw_provenance_diff(previous, rerun)
cmp = dw_compare(pd.read_csv(rerun), pd.read_csv(staged), by=["REF_AREA"],
                 numeric_value_cols=["OBS_VALUE"])
profile = dw_profile_diff(cmp, by=["REF_AREA"], numeric_value_cols=["OBS_VALUE"])

summary = cmp["summary"].iloc[0]
result = pd.DataFrame({
    "step": ["live_api_refused", "inputs_fetched", "inputs_match_deposit", "staged_in_sandbox",
             "old_copy_on_z", "inputs_status", "inputs_changed", "rows_in_rerun", "added",
             "removed", "changed"],
    "value": [str(live_api_refused).lower(), len(manifest), str(bool(check["ok"].all())).lower(),
              str(Path(staged).resolve().is_relative_to(sandbox.resolve())).lower(),
              old_copy["status"], inputs["status"], str(bool(inputs["inputs_changed"])).lower(),
              summary["current_rows"], summary["added"], summary["removed"],
              summary["changed"]]})
print(result.to_string(index=False))
print("\n".join(profile["text"]))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
