"""Use case B: regional and global aggregates.

From national values to regional and world aggregates: the latest value
per country inside a time window, population weights from the frozen
UN estimates, the regions from the pinned grouping release, the
weighted means with their coverage, the footnote that goes with them, and
the saved result. The same aggregates come from dw_aggregate_groupings()
in one call, which the script checks.

The release, the frozen population and the national values are made-up
files from conformance/fixtures/use_cases/, set up in a temporary folder,
so the script runs offline anywhere. Run it from the repository root, with
the package installed:
    python examples/b-regional-aggregates/python.py
Twin: r.R in this folder. There is no Stata twin yet.
"""

import hashlib
import json
import os
import shutil
import tempfile
from pathlib import Path

import pandas as pd

from cso_toolkit import (_state, dw_aggregate_data, dw_aggregate_data_v2, dw_apply_time_window,
                         dw_aggregate_groupings, dw_groupings, dw_merge, dw_nestweight, dw_pop,
                         dw_save, dw_verbosity, dw_generate_agg_footnote)

fixtures = Path(os.environ.get("CSO_FIXTURES", "conformance/fixtures")) / "use_cases"

# 1. The session: a producer, quiet, offline, with every root in a temporary
#    folder; the frozen population and a frozen grouping release are put
#    there, each with the record of what it holds
dw_verbosity(verbose=False)
root = Path(tempfile.mkdtemp(prefix="use_case_b_"))
(root / "raw" / "_apis" / "csv").mkdir(parents=True)
population = root / "raw" / "_apis" / "csv" / "un_population_total.csv"
shutil.copy(fixtures / "population.csv", population)

ref = "a" * 40  # the release's commit; a real one is a git hash
release = (root / "frozen" / "raw.githubusercontent.com" / "unicef-drp"
           / "Country-and-Region-Metadata-API-DB" / ref / "country_region.csv")
release.parent.mkdir(parents=True)
shutil.copy(fixtures / "groupings_release.csv", release)
for f in (population, release):
    sha = hashlib.sha256(f.read_bytes()).hexdigest()
    Path(str(f) + ".provenance.json").write_text(json.dumps({"sha256": sha}))
_state.configure(
    teamsRawData=str(root / "raw"), teamsRawDataCanonical=str(root / "raw"),
    teamsWrkData=str(root / "wrk"), teamsWrkDataCanonical=str(root / "wrk"),
    dw_mode="producer", dw_apis_allowed=False,
    dw_frozen_root=str(root / "frozen"), dw_grouping_ref=ref)

# 2. The inputs: population in 2023 and the countries of each region
pop = dw_pop(source="un", year=2023, verbose=False).rename(columns={"OBS_VALUE": "population"})
regions = dw_groupings("MY_REGIONS")
regions = pd.DataFrame({"REF_AREA": regions["REF_AREA"], "region": regions["GROUP"]})

# 3. The latest value per country and indicator in 2018-2023. The table
#    holds two indicators, so `by="INDICATOR"` gives each its own latest
#    year; without it, a country would keep only its latest row of either.
#    CCC's older value is kept on purpose (an exemption). The rest of the
#    example uses XX_EXAMPLE, which FFF has none of in the window.
national = pd.read_csv(fixtures / "national.csv")
latest = dw_apply_time_window(national, start_year=2018, end_year=2023, exemptions=["CCC"],
                              by="INDICATOR")
latest = latest[latest["INDICATOR"] == "XX_EXAMPLE"].copy()
latest["TIME_PERIOD"] = 2023  # reported as the window's last year

# 4. Weights and regions, one row each per country
latest = dw_merge(latest, pop[["REF_AREA", "population"]], by=["REF_AREA"], how="1:1")
latest = dw_merge(latest, regions, by=["REF_AREA"], how="1:1")

# 5. Population-weighted means by region and for the world, with coverage.
#    FFF has a population but no value, so it lowers the coverage.
frame = regions.merge(pop[["REF_AREA", "population"]], on="REF_AREA")
frame = frame.merge(latest[["REF_AREA", "OBS_VALUE"]], on="REF_AREA", how="left")
agg = dw_aggregate_data_v2(frame, value="OBS_VALUE", weight="population", by=["region"])
first = dw_aggregate_data(frame, value="OBS_VALUE", weight="population", by=["region"],
                       method="weighted_mean")

# 6. The same regional means in one call, from the release and the frozen
#    population
one_call = dw_aggregate_groupings(latest, value="OBS_VALUE", groupings="MY_REGIONS",
                                  pop_source="un")

# 7. The footnote for the world aggregate
world = agg[agg["region"] == "WORLD"].iloc[0]
footnote = dw_generate_agg_footnote(country_coverage=world["Country_Coverage"],
                                 total_countries=world["Total_Countries"],
                                 pop_coverage=world["Pop_Covered"],
                                 start_year=2018, end_year=2023, exemptions=["CCC"])

# 8. A national value from survey rows: dw_nestweight() moves each stratum's
#    weight onto the rows with an observed value before the weighted mean
survey = pd.DataFrame({"stratum": ["s1", "s1", "s1", "s2", "s2"],
                       "stunted": [1, None, 0, 1, 0],
                       "w": [2, 1, 1, 1, 3]})
survey = dw_nestweight(survey, value="stunted", by="stratum", weight="w", verbose=False)
ok = survey["stunted"].notna()
survey_rate = ((survey.loc[ok, "stunted"] * survey.loc[ok, "weight_adj"]).sum()
               / survey.loc[ok, "weight_adj"].sum())

# 9. Save the aggregates
saved = dw_save(agg, name="dw_xx_regions.csv", sector="xx", kind="wrk",
                isid=["region"], metadata={"vintage": "2026-12"})


def value_of(d, code, col):
    return d.loc[d.iloc[:, 0] == code, col].iloc[0]


def fmt(x):
    return f"{x:.4f}"


result = pd.DataFrame({
    "step": ["countries_in_window", "north", "south", "world", "world_pop_covered",
             "world_countries", "north_first_version", "north_one_call",
             "south_one_call", "survey_rate", "footnote", "saved"],
    "value": [len(latest),
              fmt(value_of(agg, "NORTH", "Aggregate")),
              fmt(value_of(agg, "SOUTH", "Aggregate")),
              fmt(world["Aggregate"]),
              fmt(world["Pop_Covered"]),
              f"{world['Country_Coverage']}/{world['Total_Countries']}",
              fmt(value_of(first, "NORTH", "Aggregate")),
              fmt(value_of(one_call, "NORTH", "OBS_VALUE")),
              fmt(value_of(one_call, "SOUTH", "OBS_VALUE")),
              fmt(survey_rate),
              footnote,
              Path(saved).name]})
print(result.to_string(index=False))
if os.environ.get("CSO_EXAMPLE_RESULT"):
    result.to_csv(os.environ["CSO_EXAMPLE_RESULT"], index=False)
