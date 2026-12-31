"""Tests for dw_aggregate_groupings() (#18, #27, #339).

Strategy: drop a fixture CSV at the cache path of the World Bank population
fetch and freeze a synthetic region release (cso_test_helpers), then run the
merge, aggregate and append steps without the network.
Mirror: r/tests/testthat/test-dw_aggregate_groupings.R. R's old name
dw_regions(), removed in v0.20.0, was R's only: test-defunct_names.R.
"""
from __future__ import annotations

import hashlib
import importlib
import json
import warnings

import pandas as pd
import pytest

from cso_toolkit import _state, dw_aggregate_groupings, dw_warnings
from cso_test_helpers import assert_envelope, grouping_ref, region_release_frame, write_region_release

mod = importlib.import_module("cso_toolkit.dw_groupings")

# Fixture arithmetic: WCA = BFA, MLI, NER, SEN with values 0.50, 0.45, 0.60,
# 0.55 and populations 23, 23, 27, 17 million -> 47.4 / 90; ESA = TCD.


def pop_fixture() -> pd.DataFrame:
    return pd.DataFrame({
        "iso3c": ["BFA", "MLI", "NER", "TCD", "SEN"],
        "country": ["Burkina Faso", "Mali", "Niger", "Chad", "Senegal"],
        "date": [2023] * 5,
        "value": [23e6, 23e6, 27e6, 18e6, 17e6],
    })


def taxonomy_fixture() -> dict:
    return {"REF_AREA": ["BFA", "MLI", "NER", "TCD", "SEN", "AGO", "MOZ"],
            "GROUP": ["WCA", "WCA", "WCA", "ESA", "WCA", "ESA", "ESA"]}


def national(**extra) -> pd.DataFrame:
    out = pd.DataFrame({
        "REF_AREA": ["BFA", "MLI", "NER", "TCD", "SEN"],
        "INDICATOR": ["MyInd"] * 5,
        "TIME_PERIOD": [2023] * 5,
        "OBS_VALUE": [0.50, 0.45, 0.60, 0.30, 0.55],
    })
    for k, v in extra.items():
        out[k] = v
    return out


@pytest.fixture()
def seeded(tmp_path):
    """The population cache and the region release, frozen; returns a setup function."""
    def setup(groupings: dict | None = None, raw: pd.DataFrame | None = None):
        wb = tmp_path / "_apis" / "wb"
        wb.mkdir(parents=True, exist_ok=True)
        pop = wb / "wb_population_sp_pop_totl.csv"
        pop_fixture().to_csv(pop, index=False)
        (wb / f"{pop.name}.provenance.json").write_text(
            json.dumps({"sha256": hashlib.sha256(pop.read_bytes()).hexdigest()}))
        write_region_release(tmp_path, region_release_frame(**(groupings or taxonomy_fixture())))
        if raw is not None:
            write_region_release(tmp_path, raw=raw)
        _state.configure(teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path),
                         dw_apis_allowed=False)
        return tmp_path
    return setup


def q(*a, **k):
    k.setdefault("pop_source", "wb")
    return dw_aggregate_groupings(*a, verbose=False, **k)


def value_of(out: pd.DataFrame, area: str, col: str = "OBS_VALUE"):
    vals = out.loc[out["REF_AREA"] == area, col].tolist()
    assert len(vals) == 1, (area, vals)
    return vals[0]


def new_areas(out: pd.DataFrame, data: pd.DataFrame | None = None) -> set:
    return set(out["REF_AREA"]) - set((national() if data is None else data)["REF_AREA"])


def fake_fetch(monkeypatch, frame: pd.DataFrame, calls: list | None = None) -> None:
    """Stand-ins for the fetch and for GitHub's blob id of the file it wrote (#528)."""
    fetched: list = []

    def download(ref, dest):
        if calls is not None:
            calls.append(ref)
        frame.to_csv(dest, index=False, encoding="utf-8", lineterminator="\n")
        fetched.append(dest)
        return True

    monkeypatch.setattr(mod, "_download", download)
    monkeypatch.setattr(mod, "_remote_blob", lambda ref: mod._git_blob_id(fetched[-1]))


def test_appends_regional_aggregate_rows_to_country_level_input(seeded):
    seeded()
    out = q(national(), value="OBS_VALUE")
    assert isinstance(out, pd.DataFrame)
    assert len(out) > len(national())
    region_rows = out[out["REF_AREA"].isin(["WCA", "ESA"])]
    assert len(region_rows) == 2
    # The regional values land in the caller's value column (#27).
    assert region_rows["OBS_VALUE"].notna().all()
    assert region_rows["OBS_VALUE"].between(0, 1).all()
    # Population-weighted; the unweighted mean would be 0.525. ESA has TCD only.
    assert value_of(out, "WCA") == pytest.approx(47.4 / 90, abs=1e-9)
    assert value_of(out, "ESA") == pytest.approx(0.30, abs=1e-9)


def test_renames_aggregate_to_the_callers_value_column(seeded):
    seeded()
    out = q(national(), value="OBS_VALUE")
    assert "OBS_VALUE" in out.columns
    assert "Aggregate" not in out.columns
    region_rows = out[out["REF_AREA"].isin(["WCA", "ESA"])]
    # Without the row count an empty selection would pass the next check.
    assert len(region_rows) == 2
    assert not region_rows["OBS_VALUE"].isna().any()


def test_refuses_a_value_name_that_is_an_aggregate_metadata_column(seeded):
    seeded()
    d = pd.DataFrame({"REF_AREA": ["BFA", "MLI"], "INDICATOR": ["A", "A"],
                      "TIME_PERIOD": [2023, 2023], "Pop_Covered": [0.5, 0.5]})
    with pytest.raises(ValueError) as e:
        q(d, value="Pop_Covered")
    assert "Pop_Covered" in assert_envelope(e.value, "dw_aggregate_groupings")


def test_refuses_data_without_a_by_column(seeded):
    seeded()
    no_tp = pd.DataFrame({"REF_AREA": ["BFA", "MLI"], "INDICATOR": ["A", "A"], "OBS_VALUE": [0.5, 0.5]})
    with pytest.raises(ValueError) as e:
        q(no_tp, value="OBS_VALUE")
    assert "TIME_PERIOD" in assert_envelope(e.value, "dw_aggregate_groupings")


def test_refuses_data_without_the_value_column(seeded):
    seeded()
    bad = pd.DataFrame({"REF_AREA": ["BFA", "MLI"], "INDICATOR": ["A", "B"]})
    with pytest.raises(ValueError) as e:
        q(bad, value="OBS_VALUE")
    assert "OBS_VALUE" in assert_envelope(e.value, "dw_aggregate_groupings")


def test_warns_when_a_country_code_is_in_no_region(seeded):
    seeded()
    d = pd.DataFrame({"REF_AREA": ["BFA", "XXX"], "INDICATOR": ["MyInd"] * 2,
                      "TIME_PERIOD": [2023] * 2, "OBS_VALUE": [0.50, 0.10]})
    with pytest.warns(UserWarning, match="in no group of any grouping"):
        out = q(d, value="OBS_VALUE")
    # XXX is still a country row of the output.
    assert "XXX" in set(out["REF_AREA"])


def test_accepts_a_sector_specific_weight_column(seeded):
    seeded()
    out = q(national(births_under5=[1.0e6, 0.9e6, 1.1e6, 0.6e6, 0.5e6]), value="OBS_VALUE",
            weight="births_under5")
    assert len(out[out["REF_AREA"].isin(["WCA", "ESA"])]) == 2
    # Weighted by births (1.0, 0.9, 1.1, 0.5 million in WCA), not by population
    # (47.4 / 90) and not unweighted (0.525).
    assert value_of(out, "WCA") == pytest.approx(1.84 / 3.5, abs=1e-9)


def test_refuses_an_unknown_weight_column(seeded):
    seeded()
    d = pd.DataFrame({"REF_AREA": ["BFA", "MLI"], "INDICATOR": ["A", "A"],
                      "TIME_PERIOD": [2023, 2023], "OBS_VALUE": [0.5, 0.5]})
    with pytest.raises(ValueError) as e:
        q(d, value="OBS_VALUE", weight="no_such_column")
    assert "no_such_column" in assert_envelope(e.value, "dw_aggregate_groupings")


def test_reviewer_mode_with_empty_caches_raises_the_envelope(tmp_path):
    # Nothing is seeded: the caches are missing on purpose.
    _state.configure(teamsRawData=str(tmp_path), teamsRawDataCanonical=str(tmp_path),
                     dw_apis_allowed=False, dw_frozen_root=str(tmp_path / "_frozen"), dw_mode="reviewer")
    d = pd.DataFrame({"REF_AREA": ["BFA"], "INDICATOR": ["A"], "TIME_PERIOD": [2023], "OBS_VALUE": [0.5]})
    with pytest.raises(PermissionError) as e:
        q(d, value="OBS_VALUE")
    assert "Reviewer mode forbids fetching from the network" in assert_envelope(e.value, "dw_groupings")


# ---- QA revisit, apis-aggregation-vendoring gaps 27, 40, 41 and 73 ----

def test_refuses_a_non_frame_and_a_region_file_without_recognised_columns(seeded):
    seeded()
    with pytest.raises(TypeError) as e:
        q(national().to_dict("list"), value="OBS_VALUE")
    assert "`data` must be a data frame" in assert_envelope(e.value, "dw_aggregate_groupings")
    seeded(raw=pd.DataFrame({"code": ["BFA"], "grp": ["WCA"]}))
    with pytest.raises(ValueError) as e:
        q(national(), value="OBS_VALUE")
    msg = assert_envelope(e.value, "dw_groupings")
    assert "lacks recognised columns" in msg
    assert "Got: code, grp" in msg


def test_rows_of_the_release_without_a_region_code_are_dropped_and_their_countries_named(seeded):
    seeded({"REF_AREA": ["BFA", "MLI", "NER", "TCD", "SEN"], "GROUP": ["WCA", "WCA", "", "ESA", ""]})
    with pytest.warns(UserWarning) as rec:
        out = q(national(), value="OBS_VALUE")
    msg = assert_envelope(rec[0].message, "dw_aggregate_groupings")
    assert "2 country code(s) in no group of any grouping" in msg
    assert "NER, SEN" in msg
    assert new_areas(out) == {"WCA", "ESA"}
    assert value_of(out, "WCA") == pytest.approx((0.50 * 23 + 0.45 * 23) / 46, abs=1e-9)


def test_every_grouping_is_aggregated_by_default_and_a_country_counts_in_each_region(seeded):
    # WCA and ESA split the five countries; SSA, in the same grouping, holds
    # all of them; INC_LOW, in a second grouping, holds two.
    seeded({"REF_AREA": ["BFA", "MLI", "NER", "SEN", "TCD", "BFA", "MLI", "NER", "SEN", "TCD", "NER", "TCD"],
            "GROUP": ["WCA"] * 4 + ["ESA"] + ["SSA"] * 5 + ["INC_LOW"] * 2,
            "GROUPING": ["TEST_REGIONS"] * 10 + ["TEST_INCOME"] * 2})
    out = q(national(), value="OBS_VALUE")
    assert new_areas(out) == {"WCA", "ESA", "SSA", "INC_LOW"}
    assert len(out) == 9
    assert value_of(out, "WCA") == pytest.approx(47.4 / 90, abs=1e-9)
    assert value_of(out, "ESA") == pytest.approx(0.30, abs=1e-9)
    assert value_of(out, "SSA") == pytest.approx((47.4 + 0.30 * 18) / 108, abs=1e-9)
    assert value_of(out, "INC_LOW") == pytest.approx((0.60 * 27 + 0.30 * 18) / 45, abs=1e-9)
    # One grouping only.
    with pytest.warns(UserWarning, match=r"3 country code\(s\) in no group of grouping\(s\) TEST_INCOME"):
        one = q(national(), value="OBS_VALUE", groupings="TEST_INCOME")
    assert new_areas(one) == {"INC_LOW"}
    # A grouping the release does not have.
    with pytest.raises(ValueError) as e:
        q(national(), value="OBS_VALUE", groupings="UNICEF_REP_REG_GLOBAL")
    msg = assert_envelope(e.value, "dw_groupings")
    assert "Unknown grouping(s): UNICEF_REP_REG_GLOBAL" in msg
    assert "TEST_INCOME, TEST_REGIONS" in msg


def test_ref_reads_another_frozen_release(seeded):
    d = seeded()
    write_region_release(d, region_release_frame(REF_AREA=["BFA", "TCD"], GROUP="OTHER"),
                         ref=grouping_ref("d"), set_session=False)
    assert _state.dw_grouping_ref == grouping_ref("a")
    with pytest.warns(UserWarning, match=r"3 country code\(s\) in no group of any grouping"):
        out = q(national(), value="OBS_VALUE", ref=grouping_ref("d"))
    assert new_areas(out) == {"OTHER"}
    assert value_of(out, "OTHER") == pytest.approx((0.50 * 23 + 0.30 * 18) / 41, abs=1e-9)


def test_the_unmapped_country_warning_carries_the_envelope_and_the_count(seeded):
    seeded()
    d = national()
    d.loc[1, "REF_AREA"] = "XXX"
    with pytest.warns(UserWarning) as rec:
        out = q(d, value="OBS_VALUE")
    msg = assert_envelope(rec[0].message, "dw_aggregate_groupings")
    assert "1 country code(s) in no group of any grouping" in msg
    assert "excluded from the group aggregates: XXX" in msg
    assert value_of(out, "WCA") == pytest.approx((0.50 * 23 + 0.60 * 27 + 0.55 * 17) / 67, abs=1e-9)


def test_country_rows_come_back_unchanged_first_with_no_weight_or_aggregate_column(seeded):
    seeded()
    data = national()
    out = q(data, value="OBS_VALUE")
    pd.testing.assert_frame_equal(out.iloc[:len(data)][list(data.columns)].reset_index(drop=True), data)
    assert out["REF_AREA"].iloc[len(data):].tolist() == ["ESA", "WCA"]
    assert not any(c in out.columns for c in ("Aggregate", "__cso_population", "__cso_tp"))
    assert all(c in out.columns for c in data.columns)


def test_a_year_without_population_takes_each_countrys_latest(seeded):
    # The population cache has 2023 only; data for 2024 uses it.
    seeded()
    out = q(national().assign(TIME_PERIOD=2024), value="OBS_VALUE")
    assert value_of(out, "WCA") == pytest.approx(47.4 / 90, abs=1e-9)


def test_without_time_period_the_population_merges_on_ref_area_alone(seeded):
    seeded()
    out = q(national().drop(columns="TIME_PERIOD"), value="OBS_VALUE", by="INDICATOR")
    assert value_of(out, "WCA") == pytest.approx(47.4 / 90, abs=1e-9)
    assert len(out) == 7


def test_years_given_as_text_give_the_same_regional_values(seeded):
    seeded()
    d = national()
    d["TIME_PERIOD"] = d["TIME_PERIOD"].astype(str)
    out = q(d, value="OBS_VALUE")
    assert value_of(out, "WCA") == pytest.approx(47.4 / 90, abs=1e-9)


def test_a_value_column_other_than_obs_value_is_weighted_by_population(seeded):
    seeded()
    d = national().rename(columns={"OBS_VALUE": "rate"})
    d["OBS_VALUE"] = [1, 1, 1, 1, 1000]   # an unrelated column in the data
    out = q(d, value="rate")
    assert value_of(out, "WCA", "rate") == pytest.approx(47.4 / 90, abs=1e-9)
    # And with no OBS_VALUE in the data at all.
    d = d.drop(columns="OBS_VALUE")
    out = q(d, value="rate")
    assert value_of(out, "WCA", "rate") == pytest.approx(47.4 / 90, abs=1e-9)
    assert "OBS_VALUE" not in out.columns


def test_method_is_passed_on_to_aggregate_data_v2(seeded):
    seeded()
    w = [1.0] * 5
    out = q(national(units=w), value="OBS_VALUE", weight="units", method="mean")
    assert value_of(out, "WCA") == pytest.approx(0.525, abs=1e-9)
    out = q(national(units=w), value="OBS_VALUE", weight="units", method="total")
    assert value_of(out, "WCA") == pytest.approx(2.10, abs=1e-9)


@pytest.mark.parametrize("bad", [[], 1, [None]])
def test_groupings_is_validated_under_its_own_name(seeded, bad):
    seeded()
    with pytest.raises(ValueError) as e:
        q(national(), value="OBS_VALUE", groupings=bad)
    assert "`groupings` must be a list of grouping codes" in assert_envelope(e.value, "dw_aggregate_groupings")


@pytest.mark.parametrize("bad", [1, "yes", None, 0])
def test_overwrite_is_validated_under_its_own_name(seeded, bad):
    seeded()
    with pytest.raises(ValueError) as e:
        q(national(), value="OBS_VALUE", overwrite=bad)
    assert "`overwrite` must be True or False" in assert_envelope(e.value, "dw_aggregate_groupings")


def test_overwrite_fetches_the_release_again_in_producer_mode_and_only_then(seeded, monkeypatch):
    d = seeded()
    _state.configure(dw_mode="producer", dw_frozen_root=str(d / "_frozen"))
    calls: list = []
    fake_fetch(monkeypatch, region_release_frame(REF_AREA=["BFA", "TCD"], GROUP="FETCHED"), calls)
    out = q(national(), value="OBS_VALUE")
    assert calls == []                      # the frozen copy is read
    assert "WCA" in set(out["REF_AREA"])
    with pytest.warns(UserWarning, match=r"3 country code\(s\) in no group of any grouping"):
        out = q(national(), value="OBS_VALUE", overwrite=True)
    assert len(calls) == 1
    assert new_areas(out) == {"FETCHED"}


def test_a_first_fetch_and_the_request_to_deposit_are_shown_and_verbose_false_hides_them(
        seeded, monkeypatch, capsys):
    d = seeded()
    _state.configure(dw_mode="producer", dw_frozen_root=str(d / "_frozen"))
    fake_fetch(monkeypatch, region_release_frame(**taxonomy_fixture()))
    capsys.readouterr()
    dw_aggregate_groupings(national(), value="OBS_VALUE", ref=grouping_ref("c"), verbose=True, pop_source="wb")
    shown = "".join(capsys.readouterr())
    assert "fetching the region release" in shown
    assert "deposit it with country_region.csv.provenance.json" in shown
    q(national(), value="OBS_VALUE", ref=grouping_ref("9"))
    assert "dw_groupings" not in "".join(capsys.readouterr())


def test_the_release_is_fetched_without_dw_apis_allowed_and_never_in_reviewer_mode(seeded, monkeypatch):
    # A frozen remote file follows dw_use(<url>): reviewer mode alone forbids
    # the fetch. The population cache still needs no network here.
    d = seeded()
    calls: list = []
    fake_fetch(monkeypatch, region_release_frame(**taxonomy_fixture()), calls)
    _state.configure(dw_mode="producer", dw_apis_allowed=False, dw_frozen_root=str(d / "_frozen"))
    q(national(), value="OBS_VALUE", ref=grouping_ref("c"))
    assert len(calls) == 1
    _state.configure(dw_mode="reviewer", dw_apis_allowed=True)
    with pytest.raises(PermissionError) as e:
        q(national(), value="OBS_VALUE", ref=grouping_ref("9"))
    assert "Reviewer mode forbids fetching from the network" in assert_envelope(e.value, "dw_groupings")
    assert len(calls) == 1


def test_a_region_code_in_two_groupings_is_refused_until_one_grouping_is_named(seeded):
    seeded({"REF_AREA": ["BFA", "MLI", "BFA", "TCD"], "GROUP": "SHARED",
            "GROUPING": ["G_A", "G_A", "G_B", "G_B"]})
    with pytest.raises(ValueError) as e:
        q(national(), value="OBS_VALUE")
    assert "1 group code(s) belong to more than one grouping of this release: SHARED" in \
        assert_envelope(e.value, "dw_aggregate_groupings")
    with pytest.warns(UserWarning, match=r"3 country code\(s\) in no group of grouping\(s\) G_B"):
        out = q(national(), value="OBS_VALUE", groupings="G_B")
    assert value_of(out, "SHARED") == pytest.approx((0.50 * 23 + 0.30 * 18) / 41, abs=1e-9)


def test_no_warning_when_every_country_is_mapped(seeded):
    seeded()
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        q(national(), value="OBS_VALUE")


def test_the_world_banks_weights_are_estimates_without_asking_and_a_projection_of_them_stops(seeded):
    seeded()
    df = national(TIME_PERIOD=2025)
    dw_warnings(clear=True)
    q(df, value="OBS_VALUE", pop_source="wb")
    w = dw_warnings(clear=True)
    assert list(w.loc[w["code"] == "POP_OPTIONS", "message"]) == [
        "weight=population; pop_source=wb; pop_type=estimate (default); for 2025 each country has its latest population."]
    with pytest.raises(ValueError, match="The World Bank source has no projections here"):
        q(df, value="OBS_VALUE", pop_source="wb", pop_type="projection")


def test_the_uns_weights_are_estimates_unless_the_call_asks_for_a_projection_and_other_years_stop(seeded):
    root = seeded()
    (root / "_apis" / "csv").mkdir()
    pd.DataFrame({"REF_AREA": ["BFA", "BFA", "MLI", "MLI"], "INDICATOR": "DM_POP_TOT", "RESIDENCE": "_T", "SEX": "_T",
                  "AGE": "_T", "TIME_PERIOD": [2023, 2025] * 2, "OBS_VALUE": [10, 10, 30, 10], "UNIT_MULTIPLIER": 3,
                  "OBS_STATUS": ["PRED", "PR"] * 2}).to_csv(root / "_apis" / "csv" / "un_population_total.csv", index=False)

    def x(*years):
        return pd.DataFrame({"REF_AREA": ["BFA", "MLI"] * len(years), "INDICATOR": "X",
                             "TIME_PERIOD": [y for y in years for _ in range(2)], "OBS_VALUE": [1.0, 3.0] * len(years)})

    def wca(data, **k):
        out = q(data, value="OBS_VALUE", pop_source="un", **k)
        return sorted(out.loc[out["REF_AREA"] == "WCA", "OBS_VALUE"])

    both = ["estimate", "projection"]
    bare = x(2025).drop(columns="TIME_PERIOD")
    assert wca(x(2023)) == pytest.approx([2.5])
    assert wca(x(2025), pop_type="projection") == pytest.approx([2])
    assert wca(x(2023, 2025), pop_type=both) == pytest.approx([2, 2.5])
    # Without TIME_PERIOD: the latest estimate
    assert wca(bare, by="INDICATOR") == pytest.approx([2.5])

    def stops(text, data, **k):
        with pytest.raises(ValueError) as e:
            wca(data, **k)
        assert text in assert_envelope(e.value, "dw_aggregate_groupings")

    ahead = ("The UN's last estimate is for 2023; 2025 would be a projection.\n"
             '  Fix: pass pop_type = "projection" to ask for it, or pop_type = [')
    stops(ahead, x(2025))
    stops(ahead, x(2023, 2025))
    stops("The UN has estimates, not projections, up to 2023; the call asks for 2023.\n"
          '  Fix: pass pop_type = "estimate"', x(2023, 2025), pop_type="projection")
    stops("The UN has no population for 2101", x(2101), pop_type=both)
    stops("A projection needs a year.\n  Fix: give the data a TIME_PERIOD", bare, by="INDICATOR", pop_type="projection")
    stops('`pop_type` must be "estimate", "projection" or both', x(2023), pop_type="actual")
    with pytest.raises(ValueError, match='`pop_source` must be "un" or "wb"'):
        q(x(2023), value="OBS_VALUE", pop_source="who")
    # A row whose TIME_PERIOD is not a year has no weight, and does not stop
    assert wca(x(2023, None), by="INDICATOR") == pytest.approx([2.5])
