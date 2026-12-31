"""Use case I: keep the files in the repository, and commit their records.

A project says in cso_project.yml that the original of each data file is
kept in the repository, where Git ignores it, with copies on Teams and Z:.
A producer placed a small table on Teams by hand: dw_sync_places() copies it
to the other places and writes its record. The producer reads the table and
saves an indicator, which goes to the three places in one call. The copy on
Z: goes missing, and a second synchronisation puts it back. Last,
dw_commit_manifests() commits the records, and none of the data.

Every root is in a temporary folder, so the script runs offline anywhere;
it needs git. Run it from the repository root, with the package installed:
    python examples/i-keep-files-in-the-repository/python.py
Twins: r.R and stata.do in this folder.
"""

import os
import subprocess
import tempfile
from pathlib import Path

import pandas as pd

from cso_toolkit import (_state, dw_commit_manifests, dw_provenance_read, dw_save,
                         dw_sync_places, dw_use, dw_verbosity)

dw_verbosity(verbose=False)


# 1. The project: its settings say where the originals are kept, and its
#    .gitignore leaves the data out and lets the records in.
root = Path(tempfile.mkdtemp(prefix="use_case_i_"))
teams, z_drive, project = root / "teams", root / "z", root / "project"
for d in (teams / "raw" / "ed", teams / "wrk", z_drive, project):
    d.mkdir(parents=True)
(project / "cso_project.yml").write_text("""schema: cso_project/1
places:
  default: repo
  repo_raw: data/raw
  repo_wrk: data/wrk
""", encoding="utf-8")
(project / ".gitignore").write_text("""data/**
!data/**/
!data/**/*.provenance.json
.dw_base/
""", encoding="utf-8")


def git(*args):
    return subprocess.run(["git", "-C", str(project), *args], check=True, capture_output=True, text=True).stdout


git("init", "-q")
git("config", "user.name", "Producer")
git("config", "user.email", "producer@example.org")
git("add", "-A")
git("commit", "-q", "-m", "Start the project")

_state.configure(
    rootFolder=str(project), dw_mode="producer",
    teamsFolder=str(teams), teamsFolderCanonical=str(teams),
    teamsRawData=str(teams / "raw"), teamsRawDataCanonical=str(teams / "raw"),
    teamsWrkData=str(teams / "wrk"), teamsWrkDataCanonical=str(teams / "wrk"),
    dwZDrive=str(z_drive), dw_z_available=True)

# 2. A table that the producer placed on Teams by hand. A dry run says what
#    would be done; the call copies the table and writes its record.
(teams / "raw" / "ed" / "targets.csv").write_text("REF_AREA,TARGET\nAAA,90\nBBB,80\n", encoding="utf-8")
plan = dw_sync_places(teams / "raw" / "ed", by_hand="teams", dry_run=True)
before = (project / "data" / "raw" / "ed" / "targets.csv").exists()
placed = dw_sync_places(teams / "raw" / "ed", by_hand="teams").iloc[0]
after = (project / "data" / "raw" / "ed" / "targets.csv").exists()

# 3. Read the table and save an indicator: one call, three places
targets = dw_use(teams / "raw" / "ed" / "targets.csv")
targets["MET"] = [1, 0]
dw_save(targets, name="dw_ed_targets.csv", sector="ed", kind="wrk", isid=["REF_AREA"])
rel = Path("wrk") / "ed" / "dw_ed_targets.csv"
in_places = [n for n, f in (("repo", project / "data" / rel), ("teams", teams / rel), ("z", z_drive / rel)) if f.exists()]
record = dw_provenance_read(project / "data" / rel)

# 4. The copy on Z: goes missing. Synchronise the folder: it is back, and a
#    second call finds nothing to do.
(z_drive / rel).unlink()
again = dw_sync_places(teams / "wrk" / "ed").iloc[0]
last = dw_sync_places(teams / "wrk" / "ed").iloc[0]

# 5. Commit the records, and none of the data
to_commit = dw_commit_manifests(dry_run=True)["files"]
commit = dw_commit_manifests("Manifests of the first round")
tracked = [f for f in git("ls-files", "data").splitlines()]
left = dw_commit_manifests(dry_run=True)["files"]

result = pd.DataFrame({
    "step": ["dry_run", "copied_by_dry_run", "placed", "placed_record", "copied_to", "in_repository",
             "saved_in", "record_path", "z_missing", "z_back", "then",
             "to_commit", "committed", "data_committed", "left"],
    "value": [plan["status"].iloc[0], str(before).lower(), placed["status"], placed["record"], placed["made"],
              str(after).lower(), " ".join(in_places), record["path"],
              again["status"], again["made"], last["status"],
              len(to_commit), len(commit["files"]),
              sum(not f.endswith(".provenance.json") for f in tracked), len(left)]})
print(result.to_string(index=False))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
