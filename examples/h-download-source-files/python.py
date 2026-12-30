"""Use case H: bring in the files a source publishes.

A source publishes its files at web addresses. A producer downloads one,
then the whole list of an edition: each file is checked before it is saved
under the raw data folder, with a record of the download beside it and a
copy on Z:, and the list leaves a manifest beside the records of the runs.
Later the source corrects a file: the download stops, because a file that
is there is never replaced unless asked, and goes through once the
producer names the file. One of the files is a zip: its files are extracted
beside it, each with a record. Last, a reviewer downloads the same list into
a sandbox, to check that the deposit still holds what the source publishes.

The "site" is a folder of made-up files read through file:// addresses,
and every root is in a temporary folder, so the script runs offline
anywhere. Run it from the repository root, with the package installed:
    python examples/h-download-source-files/python.py
Twins: r.R and stata.do in this folder.
"""

import json
import os
import tempfile
from pathlib import Path

import pandas as pd

from cso_toolkit import (_state, dw_download_files, dw_download_raw, dw_provenance_read,
                         dw_unzip, dw_use, dw_verbosity)

fixtures = Path(os.environ.get("CSO_FIXTURES", "conformance/fixtures"))
dw_verbosity(verbose=False)

# 1. The session: a producer, with every root in a temporary folder. The
#    profile lists the sites downloads may come from, and says where the
#    records of the runs are kept.
root = Path(tempfile.mkdtemp(prefix="use_case_h_"))
teams, z_drive, project = root / "teams", root / "z", root / "project"
for d in (teams / "raw", z_drive, project):
    d.mkdir(parents=True)
site = (fixtures / "download").resolve().as_uri()
_state.configure(
    teamsFolder=str(teams), teamsFolderCanonical=str(teams),
    teamsRawData=str(teams / "raw"), teamsRawDataCanonical=str(teams / "raw"),
    dwZDrive=str(z_drive), dw_z_available=True, dw_mode="producer",
    rootFolder=str(project), dw_records_dir="records", dw_url_allowlist=["^file://"])

# 2. One file: checked, saved as published, recorded
first = dw_download_raw(f"{site}/population.csv.gz", "census/2024/population.csv.gz",
                        vintage="2024").iloc[0]

# 3. The files of the edition, from a list. The file that is already there
#    is found the same and kept; the manifest says what was done with each.
edition = pd.DataFrame({
    "key": ["population", "codes"],
    "url": [f"{site}/population.csv.gz", f"{site}/codes.zip"],
    "rel_path": ["census/2024/population.csv.gz", "census/2024/codes.zip"]})
got = dw_download_files(edition, sector="census", vintage="2024")
manifest = json.loads(Path(got.attrs["record"]).read_text(encoding="utf-8"))
saved = teams / "raw" / "census" / "2024" / "population.csv.gz"
downloads = len(dw_provenance_read(saved)["metadata"]["downloads"])

# 4. The source corrects the population file. The download stops: nothing
#    is replaced until the producer has looked and names the file.
edition.loc[0, "url"] = f"{site}/population_corrected.csv.gz"
try:
    dw_download_files(edition, sector="census", vintage="2024")
    stopped = False
except RuntimeError as e:
    stopped = "is different from the file already in" in str(e)
kept = saved.read_bytes() == (fixtures / "download" / "population.csv.gz").read_bytes()
again = dw_download_files(edition, sector="census", vintage="2024", overwrite=["population"])
last = dw_provenance_read(saved)["metadata"]["downloads"].iloc[-1]

# 5. The codes come in a zip. Its files go to a folder beside it, each with a
#    record that names the zip, and are read as any other file.
unzipped = dw_unzip("census/2024/codes.zip", files="codes.csv")
codes = dw_use(unzipped["path"].iloc[0])
from_zip = dw_provenance_read(unzipped["path"].iloc[0])["metadata"]["zip"]

# 6. A reviewer checks the deposit against the source: the files go to the
#    reviewer's sandbox, never to the deposit, and each says whether it
#    equals the deposit's file.
_state.configure(dw_mode="reviewer", teamsRawData=str(root / "sandbox" / "raw"))
check = dw_download_files(edition, sector="census", vintage="2024")

result = pd.DataFrame({
    "step": ["first_status", "list_status", "manifest_files", "z_copy", "downloads_recorded",
             "corrected_stops", "file_kept", "replaced_status", "replaced_file_recorded",
             "unzipped", "codes_read", "from_zip",
             "reviewer_status", "same_as_deposit", "manifests"],
    "value": [first["status"], ",".join(got["status"]), len(manifest["files"]),
              str((z_drive / "raw" / "census" / "2024" / "codes.zip").exists()).lower(),
              downloads, str(stopped).lower(), str(kept).lower(), ",".join(again["status"]),
              str(last["replaced_sha256"] == first["sha256"]).lower(),
              f"{unzipped['file'].iloc[0]} {unzipped['status'].iloc[0]}", len(codes), from_zip,
              ",".join(check["status"]),
              ",".join(str(bool(x)).lower() for x in check["same_as_deposit"]),
              len(list((project / "records" / "census" / "runs").iterdir()))]})
print(result.to_string(index=False))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
