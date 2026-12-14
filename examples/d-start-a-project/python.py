"""Use case D: start a project.

Scaffold a new official-statistics project (it comes with a profile),
add a sector script and audit the scripts for reads and writes that
bypass the toolkit. An existing repository gets a profile and a sector
script on their own, and the profile is checked against the toolkit's
rules. A research project is scaffolded like an official-statistics one.

Everything is written in a temporary folder and nothing is installed, so
the script runs offline anywhere. Run it from the repository root, with
the package installed:
    python examples/d-start-a-project/python.py
Twin: r.R in this folder (Stata has no scaffolding commands).
"""

import os
import tempfile
from pathlib import Path

import pandas as pd

from cso_toolkit import (create_dw_sector_script, create_official_stats_project,
                         dw_profile_create, create_research_project, dw_create_sector_script,
                         dw_collaboration, dw_verbosity, dw_profile_review, dw_test_scripts)

dw_verbosity(verbose=False)
root = Path(tempfile.mkdtemp(prefix="use_case_d_"))

# 1. A new official-statistics project with one producer, and a sector
#    script laid out as in DW-Production
project = root / "xx-indicators"
made = create_official_stats_project(str(project), "single-producer",
                                     title="Example indicators pipeline")
script = create_dw_sector_script("Example sector", "xx", project_root=str(project))

# 2. Audit the sector's scripts for reads and writes that bypass the toolkit
codes = Path(script).parent
audit = dw_test_scripts(str(codes))

# 3. A script that reads a file directly is flagged
(codes / "quick.py").write_text('import pandas as pd\nx = pd.read_csv("inputs/a.csv")\n')
audit_after = dw_test_scripts(str(codes))

# 4. An existing repository: a profile and a generic sector script, then a
#    check of the profile against the toolkit's rules
existing = root / "existing-repo"
existing.mkdir()
profile = dw_profile_create("existing-repo", project_title="An existing repository",
                         output_path=str(existing))
dw_create_sector_script("Example sector", "xx", base_dir=str(existing))
review_existing = dw_profile_review(str(profile), verbose=False)

# 5. A research project is scaffolded the same way
research = root / "xx-research"
made_research = create_research_project(str(research), "single-producer",
                                        title="Example research project")

result = pd.DataFrame({
    "step": ["project_scaffolded", "collaboration", "violations_before",
             "violations_after", "flagged_file", "profile_failures",
             "research_scaffolded"],
    "value": [str(bool((made["status"] == "written").all())).lower(),
              dw_collaboration(root=str(project)),
              len(audit), len(audit_after), Path(audit_after["file"].iloc[0]).stem,
              int((review_existing["status"] == "fail").sum()),
              str(bool((made_research["status"] == "written").all())).lower()]})
print(result.to_string(index=False))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
