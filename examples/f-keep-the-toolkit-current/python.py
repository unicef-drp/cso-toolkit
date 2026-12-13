"""Use case F: keep the vendored toolkit current.

A project vendors a copy of the toolkit at one release. Later the
producer checks which release the copy is, sees what the next release
changes, previews the update, and applies it.

The toolkit source is this repository's own checkout, read at two of its
release tags, and the project is a temporary folder, so the script runs
offline. It needs git and the tags v0.14.0 and v0.15.0 (a shallow clone
has no tags: run ``git fetch --tags``). Run it from the repository root,
with the package installed:
    python examples/f-keep-the-toolkit-current/python.py
Twin: r.R in this folder (Stata has no vendoring commands).
"""

import os
import subprocess
import tempfile
from pathlib import Path

import pandas as pd

import cso_toolkit
from cso_toolkit import (_state, create_research_project, cso_toolkit_check, cso_toolkit_diff,
                         cso_toolkit_pull, cso_toolkit_sync, cso_toolkit_update,
                         dw_toolkit_version, dw_verbosity)

dw_verbosity(verbose=False)
toolkit = Path(".").resolve().as_posix()

# 1. A research project that vendors the toolkit at v0.14.0, in its first
#    commit
project = Path(tempfile.mkdtemp(prefix="use_case_f_")) / "xx-research"
create_research_project(str(project), "single-producer", vendor=True,
                        toolkit_source=toolkit, toolkit_version="v0.14.0", git=True)


def git(*args):
    subprocess.run(["git", "-C", str(project), "-c", "user.name=example",
                    "-c", "user.email=example@example.org", "-c", "core.autocrlf=false",
                    *args], check=True)


git("add", "-A")
git("commit", "--quiet", "-m", "Start the project")
# Updating the vendored copy is a producer's decision: what a producer's
# profile sets
_state.configure(dwFunct=str(project / "00_functions"), dw_mode="producer",
                 dw_apis_allowed=True)

# 2. Which release is the copy, and is it behind v0.15.0?
status = cso_toolkit_check(target_version="v0.15.0")

# 3. What v0.15.0 changes in the vendored files
changes = cso_toolkit_diff("v0.15.0", toolkit_source=toolkit, verbose=False)

# 4. Preview the update: the branch, the files and the commit it would make
plan = cso_toolkit_update("v0.15.0", dry_run=True, toolkit_source=toolkit, verbose=False)

# 5. Apply it by hand, without a branch or a commit
pulled = cso_toolkit_pull("v0.15.0", confirm=False, toolkit_source=toolkit, verbose=False)
after = cso_toolkit_check(target_version="v0.15.0")

# 6. A second sync to the same release has nothing to do
again = cso_toolkit_sync("v0.15.0", confirm=False, toolkit_source=toolkit, verbose=False)

result = pd.DataFrame({
    "step": ["pinned_before", "behind_target", "files_that_change", "update_from",
             "update_to", "files_updated", "pinned_after", "behind_after",
             "second_sync", "running_version_matches_package"],
    "value": [status["pinned_version"], str(status["behind_target"]).lower(),
              int((changes["status"] == "changed").sum()), plan["from"], plan["to"],
              int((pulled["action"] == "updated").sum()), after["pinned_version"],
              str(after["behind_target"]).lower(),
              "nothing to do" if again is None else "changed",
              str(dw_toolkit_version() == cso_toolkit.__version__).lower()]})
print(result.to_string(index=False))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
