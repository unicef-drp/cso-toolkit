"""Use case G: describe and publish outputs.

Before outputs leave the project: a markdown report for each output file
(its countries, years and values), a list of the API fetches the outputs
were built from, a check that a remote input's address is on the
allowlist, and a dry run of the publication, which checks that the deposit
and Z: hold the same file and record, and returns the submission it would
send without contacting anything.

The outputs and fetches are made-up files in a temporary folder, so the
script runs offline anywhere. Run it from the repository root, with the
package installed:
    python examples/g-describe-and-publish/python.py
Twin: r.R in this folder. There is no Stata twin yet.
"""

import hashlib
import os
import re
import shutil
import tempfile
from pathlib import Path

import pandas as pd

from cso_toolkit import (_state, dw_api_inventory, dw_default_unicef_allowlist, dw_publish,
                         dw_save, dw_use, dw_verbosity, dw_generate_markdown_report,
                         dw_process_all_csv_files)

fixtures = Path(os.environ.get("CSO_FIXTURES", "conformance/fixtures"))
dw_verbosity(verbose=False)

# 1. A producer session with two outputs and two frozen API fetches
root = Path(tempfile.mkdtemp(prefix="use_case_g_"))
outputs = root / "outputs"
outputs.mkdir()
shutil.copy(fixtures / "report_input.csv", outputs / "dw_xx_education.csv")
shutil.copy(fixtures / "use_cases" / "national.csv", outputs / "dw_xx_example.csv")
teams, z = root / "teams", root / "z"
raw, wrk = teams / "raw", teams / "wrk"
z.mkdir()
(wrk / "xx").mkdir(parents=True)
for api in ("wb", "unsd_sdg"):
    (raw / "_apis" / api).mkdir(parents=True)
    pd.DataFrame({"REF_AREA": ["AAA"], "value": [1]}).to_csv(
        raw / "_apis" / api / f"{api}_example.csv", index=False)
_state.configure(teamsFolderCanonical=str(teams), teamsRawData=str(raw), teamsRawDataCanonical=str(raw),
                 teamsWrkData=str(wrk), teamsWrkDataCanonical=str(wrk),
                 dwZDrive=str(z), dw_z_available=True, dw_mode="producer")

# 2. A report for one output, then one for every output in the folder
dw_generate_markdown_report(str(outputs / "dw_xx_example.csv"), country_column="REF_AREA",
                         year_column="TIME_PERIOD", indicator_column="INDICATOR",
                         value_column="OBS_VALUE", output_path=str(root / "report"))
dw_process_all_csv_files(str(outputs), country_column="REF_AREA", year_column="TIME_PERIOD",
                      indicator_column="INDICATOR", value_column="OBS_VALUE",
                      output_path=str(root / "reports"))
reports = sorted(p.name for p in (root / "reports").glob("*.md"))

# 3. The API fetches the outputs were built from
caches = dw_api_inventory()


# 4. Remote inputs are read only from allowed addresses
def allowed(url):
    return any(re.search(p, url) for p in dw_default_unicef_allowlist())


unicef_url = "https://raw.githubusercontent.com/unicef-drp/example/main/data.csv"
other_url = "https://example.org/data.csv"

# 5. The producer's save puts the file and its record in the deposit and on
#    Z:, where a publication looks for them. Then a dry run: nothing is sent.
file = wrk / "xx" / "dw_xx_example.csv"
dw_save(dw_use(str(outputs / "dw_xx_example.csv")), str(file),
        isid=["REF_AREA", "TIME_PERIOD", "INDICATOR"])
sub = dw_publish(str(file), indicator="XX_EXAMPLE", vintage="2026", sector="xx")

result = pd.DataFrame({
    "step": ["report_written", "reports", "caches", "apis", "unicef_url_allowed",
             "other_url_allowed", "publish_status", "payload_hash_is_the_file",
             "payload_indicator"],
    "value": [str((root / "report" / "dw_xx_example.md").exists()).lower(),
              ",".join(reports), len(caches), ",".join(sorted(caches["api"].unique())),
              str(allowed(unicef_url)).lower(), str(allowed(other_url)).lower(),
              sub["status"],
              str(sub["response_body"]["sha256"]
                  == hashlib.sha256(file.read_bytes()).hexdigest()).lower(),
              sub["response_body"]["indicator"]]})
print(result.to_string(index=False))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
