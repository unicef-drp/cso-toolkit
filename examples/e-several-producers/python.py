"""Use case E: work with several producers.

A project switches from one producer to several. From then on dw_save()
guards each output: it refuses to replace a file that was changed outside
dw_save() (or written by another producer since this session started),
until the producer has looked and says so with ``takeover=True``, which
the new provenance sidecar records.

The project is a temporary folder, so the script runs offline anywhere.
Run it from the repository root, with the package installed:
    python examples/e-several-producers/python.py
Twins: r.R and stata.do in this folder.
"""

import os
import tempfile
from pathlib import Path

import pandas as pd

from cso_toolkit import (_state, dw_collaboration, dw_provenance_read, dw_save,
                         dw_set_collaboration, dw_verbosity)

dw_verbosity(verbose=False)

# 1. A project folder; the session's root points at it
root = Path(tempfile.mkdtemp(prefix="use_case_e_"))
(root / "output").mkdir()
_state.configure(rootFolder=str(root))
before = dw_collaboration(root=str(root))

# 2. Two producers from now on
dw_set_collaboration("multi-producer", root=str(root), members=["alice", "bob"])
after = dw_collaboration(root=str(root), refresh=True)

# 3. A first write, then a change made by hand outside dw_save()
out = str(root / "output" / "totals.csv")
dw_save(pd.DataFrame({"REF_AREA": ["AAA", "BBB"], "OBS_VALUE": [1, 2]}), out)
with open(out, "a", encoding="utf-8") as f:
    f.write("CCC,3\n")

# 4. The next write is refused: nobody recorded that change
try:
    dw_save(pd.DataFrame({"REF_AREA": ["AAA", "BBB"], "OBS_VALUE": [1, 5]}), out,
            overwrite=True)
    refused = False
except Exception as e:  # the refusal names the out-of-band change
    refused = "out-of-band change" in str(e)

# 5. After checking the file, the producer takes it over; the sidecar says so
dw_save(pd.DataFrame({"REF_AREA": ["AAA", "BBB"], "OBS_VALUE": [1, 5]}), out,
        overwrite=True, takeover=True)
sidecar = dw_provenance_read(out)

result = pd.DataFrame({
    "step": ["model_before", "model_after", "out_of_band_write_refused",
             "takeover_recorded", "takeover_overrode", "sidecar_collaboration"],
    "value": [before, after, str(refused).lower(),
              str(sidecar.get("takeover") is not None).lower(),
              ",".join(sidecar["takeover"]["overrode"]),
              sidecar["collaboration"]]})
print(result.to_string(index=False))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
