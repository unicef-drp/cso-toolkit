"""Use case G: describe and publish outputs.

Before outputs leave the project: a markdown report for each output file
(its countries, years and values), a list of the API caches the outputs
were built from, a check that a remote input's address is on the
allowlist, and a dry run of the publication, which checks the file and
returns the submission it would send without contacting anything.

The outputs and caches are made-up files in a temporary folder, so the
script runs offline anywhere. Run it from the repository root, with the
package installed:
    python examples/g-describe-and-publish/python.py
Twin: r.R in this folder (Stata has no reporting or publishing commands).
"""

import hashlib
import os
import re
import shutil
import tempfile
from pathlib import Path

import pandas as pd

from cso_toolkit import (_state, dw_api_inventory, dw_default_unicef_allowlist, dw_publish,
                         dw_verbosity, dw_generate_markdown_report, dw_process_all_csv_files)

fixtures = Path(os.environ.get("CSO_FIXTURES", "conformance/fixtures"))
dw_verbosity(verbose=False)

# 1. A producer session with two outputs and two API caches
root = Path(tempfile.mkdtemp(prefix="use_case_g_"))
outputs = root / "outputs"
outputs.mkdir()
shutil.copy(fixtures / "report_input.csv", outputs / "dw_xx_education.csv")
shutil.copy(fixtures / "use_cases" / "national.csv", outputs / "dw_xx_example.csv")
raw = root / "raw"
for api in ("wb", "unsd_sdg"):
    (raw / "_apis" / api).mkdir(parents=True)
    pd.DataFrame({"REF_AREA": ["AAA"], "value": [1]}).to_csv(
        raw / "_apis" / api / f"{api}_example.csv", index=False)
_state.configure(teamsRawData=str(raw), teamsRawDataCanonical=str(raw), dw_mode="producer")

# 2. A report for one output, then one for every output in the folder
dw_generate_markdown_report(str(outputs / "dw_xx_example.csv"), country_column="REF_AREA",
                         year_column="TIME_PERIOD", indicator_column="INDICATOR",
                         value_column="OBS_VALUE", output_path=str(root / "report"))
dw_process_all_csv_files(str(outputs), country_column="REF_AREA", year_column="TIME_PERIOD",
                      indicator_column="INDICATOR", value_column="OBS_VALUE",
                      output_path=str(root / "reports"))
reports = sorted(p.name for p in (root / "reports").glob("*.md"))

# 3. The API caches the outputs were built from
caches = dw_api_inventory()


# 4. Remote inputs are read only from allowed addresses
def allowed(url):
    return any(re.search(p, url) for p in dw_default_unicef_allowlist())


unicef_url = "https://raw.githubusercontent.com/unicef-drp/example/main/data.csv"
other_url = "https://example.org/data.csv"

# 5. A dry run of the publication: nothing is sent
file = outputs / "dw_xx_example.csv"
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
