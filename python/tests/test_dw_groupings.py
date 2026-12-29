"""Tests for dw_groupings() (#40, #361, #339).

The release file is private, so every test reads a synthetic file in its
layout (cso_test_helpers.region_release_frame). No test goes to the network:
the one fetch is replaced by a stand-in, and so is the request for the
file's git blob id (#528).
Mirror: r/tests/testthat/test-dw_groupings.R.
"""
from __future__ import annotations

import hashlib
import importlib
import json
import shutil
import tempfile
import warnings

import pandas as pd
import pytest

from cso_toolkit import _state, dw_groupings
from cso_test_helpers import (REGION_RELEASE_COLUMNS, assert_envelope, grouping_ref,
                              region_release_frame, region_release_path, write_region_release)

mod = importlib.import_module("cso_toolkit.dw_groupings")


def pairs(out: pd.DataFrame) -> list:
    return [f"{g} {r}" for g, r in zip(out["GROUP"], out["REF_AREA"])]


def members(out: pd.DataFrame, group: str) -> list:
    return sorted(out.loc[out["GROUP"] == group, "REF_AREA"])


def q(*a, **k):
    return dw_groupings(*a, verbose=False, **k)


def sha(path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def release_file(tmp_path, group: str = "A"):
    """A synthetic release file, written once, for a stand-in fetch to copy."""
    f = tmp_path / f"release_{group}.csv"
    region_release_frame(REF_AREA="KEN", GROUP=group).to_csv(f, index=False)
    return f


def copy_of(src):
    def fetch(ref, dest):
        shutil.copyfile(src, dest)
        return True
    return fetch


def test_one_row_per_current_group_and_country_sorted_with_the_release_codes(tmp_path):
    write_region_release(tmp_path, region_release_frame(
        REF_AREA=["KEN", "AGO", "KEN", "BFA", "KEN", "FRA", "", "MLI"],
        GROUP=["R_ESA", "R_ESA", "R_SSA", "R_SSA", "R_ESA", "R_OLD", "R_ESA", ""],
        GROUPING="G_UNICEF",
        is_latest=["True", "True", "True", "True", "True", "False", "True", "True"]))
    out = q()
    assert list(out.columns) == ["GROUPING", "GROUP", "GROUP_NAME", "REF_AREA", "REF_AREA_NAME", "derived"]
    # KEN is in R_ESA twice: one row. R_OLD is not current. Rows without an
    # ISO3 code or a group code are dropped.
    assert pairs(out) == ["R_ESA AGO", "R_ESA KEN", "R_SSA BFA", "R_SSA KEN"]
    assert out["GROUPING"].unique().tolist() == ["G_UNICEF"]
    assert out["GROUP_NAME"].iloc[0] == "Region R_ESA"
    assert not out["derived"].any()


def test_codes_are_read_as_text(tmp_path):
    # "NA" is a code, not a missing value, and "072" keeps its zero.
    raw = region_release_frame(REF_AREA=["NAM", "BWA", "KEN"], GROUP=["NA", "072", "NA"],
                               GROUP_NAME=["NA", "007", "NA"], GROUPING="NA")
    raw["country_iso2"] = ["NA", "BW", "KE"]
    raw["country_m49"] = ["516", "072", "404"]
    write_region_release(tmp_path, raw=raw)
    out = q()
    assert [" ".join(r) for r in zip(out["GROUPING"], out["GROUP"], out["GROUP_NAME"], out["REF_AREA"])] == \
        ["NA 072 007 BWA", "NA NA NA KEN", "NA NA NA NAM"]
    assert out["derived"].dtype == bool
    assert all(isinstance(v, str) for c in ("GROUPING", "GROUP", "GROUP_NAME", "REF_AREA", "REF_AREA_NAME")
               for v in out[c])


def test_the_map_is_sorted_byte_by_byte(tmp_path):
    # In byte order every capital letter comes before every small one.
    write_region_release(tmp_path, region_release_frame(
        REF_AREA="KEN", GROUP=["a_low", "B_UP", "_under"], GROUPING=["g", "G", "G"]))
    out = q()
    assert [f"{a} {b}" for a, b in zip(out["GROUPING"], out["GROUP"])] == ["G B_UP", "G _under", "g a_low"]


def test_a_group_has_one_name_the_words_its_names_share_at_the_start(tmp_path):
    write_region_release(tmp_path, region_release_frame(
        REF_AREA=["AGO", "NPL", "HTI", "KEN", "FRA", "BRA", "PER"],
        GROUP=["R_LDC", "R_LDC", "R_LDC", "R_ONE", "R_ONE", "R_NONE", "R_NONE"],
        GROUP_NAME=["LDC Africa", "LDC Asia", "LDC Americas", "Only name", "Only name", "North", "South"]))
    out = q()

    def names_of(g):
        return out.loc[out["GROUP"] == g, "GROUP_NAME"].unique().tolist()

    assert names_of("R_LDC") == ["LDC"]
    assert names_of("R_ONE") == ["Only name"]
    assert names_of("R_NONE") == [""]
    assert len(out[["GROUP", "GROUP_NAME"]].drop_duplicates()) == 3


def test_a_country_has_its_unicef_name_on_every_row_and_never_a_source_name(tmp_path):
    write_region_release(tmp_path, region_release_frame(
        REF_AREA=["KEN", "KEN", "AGO", "BFA"], GROUP=["R_ESA", "R_SSA", "R_ESA", "R_SSA"],
        GROUPING=["G_ONE", "G_TWO", "G_ONE", "G_TWO"],
        COUNTRY=["Kenya (source A)", "KENYA (source B)", "Angola (source A)", "Burkina (source B)"],
        UNICEF_NAME=["Kenya", "", " Angola ", ""]))
    out = q()
    assert out.loc[out["REF_AREA"] == "KEN", "REF_AREA_NAME"].tolist() == ["Kenya", "Kenya"]
    assert out.loc[out["REF_AREA"] == "AGO", "REF_AREA_NAME"].tolist() == ["Angola"]
    assert out.loc[out["REF_AREA"] == "BFA", "REF_AREA_NAME"].tolist() == [""]
    assert out["REF_AREA_NAME"].notna().all()
    # The name is taken over the whole release: KEN's named row is in G_ONE.
    one = q("G_TWO")
    assert [f"{a} {b}" for a, b in zip(one["REF_AREA"], one["REF_AREA_NAME"])] == ["BFA ", "KEN Kenya"]


def test_a_code_with_two_unicef_names_takes_the_first_in_byte_order_with_a_warning(tmp_path):
    write_region_release(tmp_path, region_release_frame(
        REF_AREA=["KEN", "KEN", "AGO"], GROUP=["R_A", "R_B", "R_A"], UNICEF_NAME=["Kenya", "KENYA", "Angola"]))
    with pytest.warns(UserWarning, match="more than one UNICEF name") as w:
        out = q()
    msg = assert_envelope(str(w[0].message), "dw_groupings")
    assert msg.startswith("[cso_toolkit.dw_groupings] GROUP_SEVERAL_NAMES: 1 country code")
    assert "release: KEN\n" in msg
    assert out.loc[out["REF_AREA"] == "KEN", "REF_AREA_NAME"].unique().tolist() == ["KENYA"]
    assert out.loc[out["REF_AREA"] == "AGO", "REF_AREA_NAME"].tolist() == ["Angola"]


def test_a_release_file_without_the_unicef_names_is_refused(tmp_path):
    raw = region_release_frame(REF_AREA="KEN", GROUP="R_A").drop(columns="unicef_country_name")
    write_region_release(tmp_path, raw=raw)
    with pytest.raises(ValueError, match="lacks recognised columns: unicef_country_name") as e:
        q()
    assert_envelope(e.value, "dw_groupings")


def test_a_group_code_in_two_groupings_keeps_its_members_in_each(tmp_path):
    write_region_release(tmp_path, region_release_frame(
        REF_AREA=["KEN", "UGA", "KEN", "TZA"], GROUP="SHARED", GROUPING=["G_A", "G_A", "G_B", "G_B"]))
    out = q()
    assert [f"{a} {b}" for a, b in zip(out["GROUPING"], out["REF_AREA"])] == \
        ["G_A KEN", "G_A UGA", "G_B KEN", "G_B TZA"]
    assert q("G_B")["REF_AREA"].tolist() == ["KEN", "TZA"]


def test_a_file_with_no_current_membership_is_refused_with_the_envelope(tmp_path):
    header_only = region_release_frame(REF_AREA="KEN", GROUP="A").iloc[0:0]
    write_region_release(tmp_path / "a", raw=header_only)
    for derive in (True, False):
        with pytest.raises(ValueError, match="has no current membership") as e:
            q(derive=derive)
        assert "Rows: 0." in assert_envelope(e.value, "dw_groupings")
    # Current rows are marked "True"; another spelling is not guessed at.
    write_region_release(tmp_path / "b", region_release_frame(REF_AREA=["KEN", "UGA"], GROUP="A",
                                                              is_latest=["T", "1"]))
    with pytest.raises(ValueError, match="has no current membership") as e:
        q()
    assert "Rows: 2. Rows with is_latest = True: 0." in assert_envelope(e.value, "dw_groupings")
    # Case and blanks around the mark do not matter.
    write_region_release(tmp_path / "c", region_release_frame(REF_AREA=["KEN", "UGA"], GROUP="A",
                                                              is_latest=["TRUE", " true "]))
    assert q()["REF_AREA"].tolist() == ["KEN", "UGA"]


@pytest.mark.parametrize("bad", [1, "yes", None, [True, False]])
def test_derive_and_overwrite_must_be_true_or_false(tmp_path, bad):
    write_region_release(tmp_path, region_release_frame(REF_AREA="KEN", GROUP="A"))
    for arg in ("derive", "overwrite"):
        with pytest.raises(ValueError, match=f"`{arg}` must be True or False") as e:
            q(**{arg: bad})
        assert_envelope(e.value, "dw_groupings")


def test_groupings_keeps_the_groupings_asked_for_and_refuses_one_the_release_lacks(tmp_path):
    write_region_release(tmp_path, region_release_frame(
        REF_AREA=["KEN", "KEN", "FRA"], GROUP=["R_ESA", "INC_LM", "INC_H"],
        GROUPING=["G_UNICEF", "G_INCOME", "G_INCOME"]))
    assert len(q()) == 3
    assert q("G_INCOME")["GROUP"].tolist() == ["INC_H", "INC_LM"]
    assert len(q(["G_INCOME", "G_UNICEF"])) == 3
    with pytest.raises(ValueError, match=r"Unknown grouping\(s\): G_NONE") as e:
        q(["G_INCOME", "G_NONE"])
    assert "Groupings of this release: G_INCOME, G_UNICEF" in assert_envelope(e.value, "dw_groupings")
    for bad in ([], 1, [None]):
        with pytest.raises(ValueError, match="`groupings` must be") as e:
            q(bad)
        assert_envelope(e.value, "dw_groupings")


def gaps_frame(**extra) -> pd.DataFrame:
    return region_release_frame(
        REF_AREA=["DZA", "EGY", "", "KEN", "AUS", "NZL", "FJI", "AUS", "NZL"],
        COUNTRY=["Algeria", "Egypt", "Sahrawi Republic", "Kenya", "Australia", "New Zealand", "Fiji",
                 "Australia", "New Zealand"],
        GROUP=["AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "AU_EASTERN_AFRICA",
               "UNSDG_OCEANIA", "UNSDG_OCEANIA", "UNSDG_OCEANIA",
               "UNSDG_AUSTRALIANEWZEALAND", "UNSDG_AUSTRALIANEWZEALAND"],
        GROUPING=["AU_AFRICA"] * 4 + ["UNSDG_REGION_GLOBAL"] * 5, **extra)


def test_the_three_gaps_of_the_release_are_filled_by_rule_and_marked_as_derived(tmp_path):
    write_region_release(tmp_path, gaps_frame())
    out = q()
    assert members(out, "AU_NORTHERN_AFRICA") == ["DZA", "EGY", "ESH"]
    assert members(out, "AU_AFRICA") == ["DZA", "EGY", "ESH", "KEN"]
    assert out.loc[out["GROUP"] == "AU_AFRICA", "GROUPING"].unique().tolist() == ["AU_AFRICA"]
    assert out.loc[out["GROUP"] == "AU_AFRICA", "GROUP_NAME"].unique().tolist() == ["African Union"]
    assert members(out, "UNSDG_OCEANIAexAUSNZL") == ["FJI"]
    assert out.loc[out["GROUP"] == "UNSDG_OCEANIAexAUSNZL", "GROUPING"].unique().tolist() == \
        ["UNSDG_REGION_GLOBAL"]
    assert sorted(pairs(out[out["derived"]])) == sorted(
        ["AU_NORTHERN_AFRICA ESH"] + [f"AU_AFRICA {c}" for c in ("DZA", "EGY", "ESH", "KEN")]
        + ["UNSDG_OCEANIAexAUSNZL FJI"])
    assert members(out, "UNSDG_OCEANIA") == ["AUS", "FJI", "NZL"]


def test_the_derived_rows_carry_the_name_of_the_country_other_rows(tmp_path):
    write_region_release(tmp_path, gaps_frame(UNICEF_NAME=["Algeria", "Egypt", "", "Kenya", "Australia",
                                                           "New Zealand", "Fiji", "Australia", "New Zealand"]))
    out = q()
    au = out[out["GROUP"] == "AU_AFRICA"]
    assert au["derived"].all()
    assert [f"{a}={n}" for a, n in zip(au["REF_AREA"], au["REF_AREA_NAME"])] == \
        ["DZA=Algeria", "EGY=Egypt", "ESH=", "KEN=Kenya"]
    assert out.loc[out["GROUP"] == "UNSDG_OCEANIAexAUSNZL", "REF_AREA_NAME"].tolist() == ["Fiji"]
    assert (out.groupby("REF_AREA")["REF_AREA_NAME"].nunique() == 1).all()


def test_derive_false_returns_the_release_as_published(tmp_path):
    write_region_release(tmp_path, gaps_frame())
    out = q(derive=False)
    assert not out["derived"].any()
    assert not out["GROUP"].isin(["AU_AFRICA", "UNSDG_OCEANIAexAUSNZL"]).any()
    assert "ESH" not in set(out["REF_AREA"])
    assert len(out) == 8


def test_a_rule_stops_once_the_release_carries_the_code_or_the_member(tmp_path):
    filled = pd.concat([gaps_frame(), region_release_frame(
        REF_AREA=["ESH", "DZA", "PNG"], COUNTRY=["Western Sahara", "Algeria", "Papua New Guinea"],
        GROUP=["AU_NORTHERN_AFRICA", "AU_AFRICA", "UNSDG_OCEANIAexAUSNZL"],
        GROUPING=["AU_AFRICA", "AU_AFRICA", "UNSDG_REGION_GLOBAL"])], ignore_index=True)
    write_region_release(tmp_path, filled)
    out = q()
    assert not out["derived"].any()
    assert members(out, "AU_NORTHERN_AFRICA") == ["DZA", "EGY", "ESH"]
    assert members(out, "AU_AFRICA") == ["DZA"]
    assert members(out, "UNSDG_OCEANIAexAUSNZL") == ["PNG"]


def test_a_region_file_without_the_release_columns_is_refused(tmp_path):
    write_region_release(tmp_path, raw=pd.DataFrame({"code": ["BFA"], "grp": ["WCA"]}))
    with pytest.raises(ValueError, match="lacks recognised columns") as e:
        q()
    assert "Got: code, grp" in assert_envelope(e.value, "dw_groupings")


def test_the_sahrawi_rule_applies_in_the_au_grouping_only_and_to_a_respelled_name(tmp_path):
    write_region_release(tmp_path, region_release_frame(
        REF_AREA=["DZA", "", "MAR", ""],
        COUNTRY=["Algeria", "Sahrawi Arab Democratic Republic", "Morocco", "Sahrawi Republic"],
        GROUP=["AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "OTHER_NORTH", "OTHER_NORTH"],
        GROUPING=["AU_AFRICA", "AU_AFRICA", "G_OTHER", "G_OTHER"]))
    out = q()
    assert members(out, "AU_NORTHERN_AFRICA") == ["DZA", "ESH"]
    assert members(out, "OTHER_NORTH") == ["MAR"]


def test_au_africa_is_derived_while_the_release_gives_that_code_no_member_with_an_iso3(tmp_path):
    write_region_release(tmp_path, region_release_frame(
        REF_AREA=["DZA", "KEN", ""], COUNTRY=["Algeria", "Kenya", "African Union"],
        GROUP=["AU_NORTHERN_AFRICA", "AU_EASTERN_AFRICA", "AU_AFRICA"], GROUPING="AU_AFRICA"))
    out = q()
    assert members(out, "AU_AFRICA") == ["DZA", "KEN"]
    assert out.loc[out["GROUP"] == "AU_AFRICA", "derived"].all()


def test_the_oceania_rule_follows_oceania_grouping_and_makes_no_empty_group(tmp_path):
    moved = gaps_frame()
    moved.loc[moved["unicef_root_code"] == "UNSDG_REGION_GLOBAL", "unicef_root_code"] = "G_MOVED"
    write_region_release(tmp_path / "a", moved)
    out = q()
    assert out.loc[out["GROUP"] == "UNSDG_OCEANIAexAUSNZL", "GROUPING"].unique().tolist() == ["G_MOVED"]
    m = q("G_MOVED")
    assert m.loc[m["GROUP"] == "UNSDG_OCEANIAexAUSNZL", "REF_AREA"].tolist() == ["FJI"]
    # Oceania with Australia and New Zealand alone: nothing is left to derive.
    only = gaps_frame()
    write_region_release(tmp_path / "b", only[only["country_iso3"] != "FJI"])
    out = q()
    assert "UNSDG_OCEANIAexAUSNZL" not in set(out["GROUP"])
    assert members(out, "UNSDG_OCEANIA") == ["AUS", "NZL"]


def test_ref_is_a_full_commit_hash_and_the_session_setting_names_the_release(tmp_path):
    write_region_release(tmp_path, region_release_frame(REF_AREA="KEN", GROUP="A"), ref=grouping_ref("a"))
    write_region_release(tmp_path, region_release_frame(REF_AREA="KEN", GROUP="B"), ref=grouping_ref("b"))
    assert q()["GROUP"].tolist() == ["B"]                                   # the setting, made last
    assert q(ref=grouping_ref("a"))["GROUP"].tolist() == ["A"]
    assert q(ref=grouping_ref("A"))["GROUP"].tolist() == ["A"]              # read in lower case
    for bad in ("", "a/b", "a b", ["x", "y"], 7, "main", "v1.0", "efc7276", ".", "..",
                grouping_ref("a") + ".", grouping_ref("a") + "\n", "g" * 40):
        with pytest.raises(ValueError, match="`ref` must be the full commit hash") as e:
            q(ref=bad)
        assert_envelope(e.value, "dw_groupings")
    _state.configure(dw_grouping_ref="main")
    with pytest.raises(ValueError, match="`ref` must be the full commit hash"):
        q()


@pytest.mark.parametrize("mode", ["producer", "reviewer"])
def test_the_default_release_is_refused_when_its_bytes_are_not_the_release(tmp_path, mode):
    ref = mod._DEFAULT_REF
    path = write_region_release(tmp_path, region_release_frame(REF_AREA="KEN", GROUP="A"), ref=ref)
    _state.configure(dw_grouping_ref=None, dw_mode=mode)
    with pytest.raises(ValueError, match="is not the release of 2026-12-22") as e:
        q()
    msg = assert_envelope(e.value, "dw_groupings")
    assert mod._RELEASES[ref]["sha256"] in msg
    assert sha(path) in msg
    # The same commit in capitals is the same release, with the same check.
    with pytest.raises(ValueError, match="is not the release of 2026-12-22"):
        q(ref=ref.upper())


def test_another_release_is_read_only_against_a_provenance_record_that_vouches_for_it(tmp_path):
    path = write_region_release(tmp_path, region_release_frame(REF_AREA="KEN", GROUP="A"), sidecar=False)
    sidecar = path.parent / (path.name + ".provenance.json")

    def no_record():
        with pytest.raises(ValueError, match="has no provenance record to check it against") as e:
            q()
        assert_envelope(e.value, "dw_groupings")

    no_record()                                                  # no sidecar
    sidecar.write_text("not json {", encoding="utf-8"); no_record()
    sidecar.write_text(json.dumps({"url": "x"}), encoding="utf-8"); no_record()
    sidecar.write_text(json.dumps({"sha256": 12345}), encoding="utf-8"); no_record()
    sidecar.write_text(json.dumps({"sha256": ""}), encoding="utf-8"); no_record()
    sidecar.write_text(json.dumps({"sha256": sha(path).upper()}), encoding="utf-8")
    assert q()["GROUP"].tolist() == ["A"]
    sidecar.write_text(json.dumps({"sha256": "0" * 64}), encoding="utf-8")
    for mode in ("producer", "reviewer"):
        _state.configure(dw_mode=mode)
        with pytest.raises(ValueError, match="does not match its provenance record") as e:
            q()
        assert_envelope(e.value, "dw_groupings")


def test_reviewer_mode_reads_a_frozen_release_and_never_fetches_a_missing_one(tmp_path, monkeypatch):
    write_region_release(tmp_path, region_release_frame(REF_AREA="KEN", GROUP="A"))
    _state.configure(dw_mode="reviewer")

    def no_network(*a, **k):
        raise AssertionError("the network was used")

    monkeypatch.setattr(mod, "_download", no_network)
    monkeypatch.setattr(mod, "_remote_blob", no_network)
    assert q()["GROUP"].tolist() == ["A"]
    with pytest.raises(PermissionError, match="A reviewer session does not replace the frozen region release"):
        q(overwrite=True)
    with pytest.raises(PermissionError, match="Reviewer mode forbids fetching from the network") as e:
        q(ref=grouping_ref("0"))
    assert f"{grouping_ref('0')}/country_region.csv" in assert_envelope(e.value, "dw_groupings")


def test_producer_mode_fetches_a_missing_release_once_freezes_it_and_writes_provenance(tmp_path, monkeypatch):
    _state.configure(dw_mode="producer", dw_frozen_root=str(tmp_path / "_frozen"),
                     dw_grouping_ref=grouping_ref("f"))
    calls = []
    fetched = []

    def fetch(ref, dest):
        calls.append(ref)
        region_release_frame(REF_AREA="KEN", GROUP=f"FETCH{len(calls)}").to_csv(dest, index=False)
        fetched.append(dest)
        return True

    monkeypatch.setattr(mod, "_download", fetch)
    monkeypatch.setattr(mod, "_remote_blob", lambda ref: mod._git_blob_id(fetched[-1]))
    assert q()["GROUP"].tolist() == ["FETCH1"]
    path = region_release_path(tmp_path / "_frozen", grouping_ref("f"))
    assert path.is_file()
    prov = json.loads((path.parent / (path.name + ".provenance.json")).read_text(encoding="utf-8"))
    assert prov["url"] == ("https://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/"
                           f"{grouping_ref('f')}/country_region.csv")
    assert prov["sha256"] == sha(path)
    assert prov["git_blob"] == mod._git_blob_id(path)
    # A second call reads the frozen file; overwrite=True fetches again.
    assert q()["GROUP"].tolist() == ["FETCH1"] and len(calls) == 1
    assert q(overwrite=True)["GROUP"].tolist() == ["FETCH2"] and len(calls) == 2
    # The second fetch rewrote the record, so the new file reads against it.
    prov = json.loads((path.parent / (path.name + ".provenance.json")).read_text(encoding="utf-8"))
    assert prov["sha256"] == sha(path)
    assert q()["GROUP"].tolist() == ["FETCH2"] and len(calls) == 2


def test_a_fetch_that_fails_says_how_to_get_access_and_leaves_nothing_frozen(tmp_path, monkeypatch):
    _state.configure(dw_mode="producer", dw_frozen_root=str(tmp_path / "_frozen"),
                     dw_grouping_ref=grouping_ref("e"))
    monkeypatch.setattr(mod, "_download", lambda ref, dest: False)
    with pytest.raises(RuntimeError, match="Could not fetch the region release") as e:
        q()
    msg = assert_envelope(e.value, "dw_groupings")
    assert "gh auth login" in msg and "GH_TOKEN" in msg
    assert not region_release_path(tmp_path / "_frozen", grouping_ref("e")).exists()


def test_a_fetched_file_that_is_not_the_release_file_is_not_frozen_for_any_release(tmp_path, monkeypatch):
    _state.configure(dw_mode="producer", dw_frozen_root=str(tmp_path / "_frozen"))

    def page(ref, dest):
        with open(dest, "w", encoding="utf-8") as f:
            f.write("<html>blocked by a proxy</html>\n")
        return True

    monkeypatch.setattr(mod, "_download", page)
    for ref in (grouping_ref("d"), mod._DEFAULT_REF):
        with pytest.raises(RuntimeError, match="Could not fetch the region release") as e:
            q(ref=ref)
        assert_envelope(e.value, "dw_groupings")
        path = region_release_path(tmp_path / "_frozen", ref)
        assert not path.exists()
        assert not (path.parent / (path.name + ".provenance.json")).exists()


def test_a_fetched_default_release_with_the_wrong_bytes_is_refused_and_not_frozen(tmp_path, monkeypatch):
    _state.configure(dw_mode="producer", dw_frozen_root=str(tmp_path / "_frozen"), dw_grouping_ref=None)
    monkeypatch.setattr(mod, "_download", lambda ref, dest: region_release_frame(
        REF_AREA="KEN", GROUP="A").to_csv(dest, index=False) or True)
    monkeypatch.setattr(mod, "_remote_blob", lambda ref: None)   # no blob id: the recorded SHA-256 decides
    with pytest.raises(ValueError, match="The fetched file is not the release of 2026-12-22") as e:
        q()
    msg = assert_envelope(e.value, "dw_groupings")
    assert "was not frozen" in msg
    assert tempfile.gettempdir().lower() not in msg.lower()      # no path of a deleted temporary file
    path = region_release_path(tmp_path / "_frozen", mod._DEFAULT_REF)
    assert not path.exists()
    assert not (path.parent / (path.name + ".provenance.json")).exists()


def test_the_git_blob_id_is_the_one_git_computes(tmp_path):
    hello = tmp_path / "hello.txt"; hello.write_bytes(b"hello\n")
    empty = tmp_path / "empty.txt"; empty.write_bytes(b"")
    # The ids `git hash-object` gives for these bytes.
    assert mod._git_blob_id(hello) == "ce013625030ba8dba906f756967f9e9ca394464a"
    assert mod._git_blob_id(empty) == "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"


def test_github_answer_gives_the_blob_id_also_without_the_file_content():
    blob = "ab" * 20

    def answer(**k):
        return json.dumps(k)

    # A large file: the answer carries the id but not the content.
    assert mod._blob_from_answer(answer(type="file", name="country_region.csv", sha=blob,
                                        size=5000000, content="", encoding="none")) == blob
    assert mod._blob_from_answer(answer(type="file", sha=blob, content="aXNfbGF0ZXN0\n",
                                        encoding="base64").encode()) == blob
    assert mod._blob_from_answer(answer(type="dir", sha=blob)) is None
    assert mod._blob_from_answer(answer(type="file", content="")) is None
    assert mod._blob_from_answer(answer(type="file", sha=blob.upper())) is None
    assert mod._blob_from_answer(answer(type="file", sha=blob[:7])) is None
    assert mod._blob_from_answer('[{"type": "file", "sha": "x"}]') is None
    assert mod._blob_from_answer("<html>sign in</html>") is None
    assert mod._blob_from_answer("") is None


def test_a_fetch_whose_git_blob_id_is_its_commit_is_frozen_with_the_id_in_its_record(tmp_path, monkeypatch):
    _state.configure(dw_mode="producer", dw_frozen_root=str(tmp_path / "_frozen"))
    src = release_file(tmp_path)
    asked = []

    def remote(ref):
        asked.append(ref)
        return mod._git_blob_id(src)

    monkeypatch.setattr(mod, "_download", copy_of(src))
    monkeypatch.setattr(mod, "_remote_blob", remote)
    assert q(ref=grouping_ref("9"))["GROUP"].tolist() == ["A"]
    assert asked == [grouping_ref("9")]
    path = region_release_path(tmp_path / "_frozen", grouping_ref("9"))
    prov = json.loads((path.parent / (path.name + ".provenance.json")).read_text(encoding="utf-8"))
    assert prov["git_blob"] == mod._git_blob_id(path)
    assert list(prov)[:3] == ["url", "sha256", "git_blob"]


def test_a_fetch_whose_git_blob_id_is_not_its_commit_is_refused_and_not_frozen_for_any_release(
        tmp_path, monkeypatch):
    _state.configure(dw_mode="producer", dw_frozen_root=str(tmp_path / "_frozen"))
    src = release_file(tmp_path)
    monkeypatch.setattr(mod, "_download", copy_of(src))
    monkeypatch.setattr(mod, "_remote_blob", lambda ref: "0" * 40)
    for ref in (grouping_ref("8"), mod._DEFAULT_REF):
        with pytest.raises(ValueError, match=f"is not the file of commit {ref}") as e:
            q(ref=ref)
        msg = assert_envelope(e.value, "dw_groupings")
        assert "was not frozen" in msg and "0" * 40 in msg and mod._git_blob_id(src) in msg
        assert tempfile.gettempdir().lower() not in msg.lower()      # no path of a deleted temporary file
        path = region_release_path(tmp_path / "_frozen", ref)
        assert not path.exists()
        assert not (path.parent / (path.name + ".provenance.json")).exists()


def test_with_no_blob_id_from_github_a_recorded_release_is_checked_and_another_commit_stops(
        tmp_path, monkeypatch):
    _state.configure(dw_mode="producer", dw_frozen_root=str(tmp_path / "_frozen"))
    src = release_file(tmp_path)
    recorded = grouping_ref("7")
    monkeypatch.setitem(mod._RELEASES, recorded, {"date": "2026-01-01", "sha256": sha(src)})
    monkeypatch.setattr(mod, "_download", copy_of(src))
    monkeypatch.setattr(mod, "_remote_blob", lambda ref: None)
    # Another commit: nothing to check the file against, so nothing is frozen.
    other = grouping_ref("6")
    with pytest.raises(RuntimeError, match=f"could not be checked against commit {other}") as e:
        q(ref=other)
    msg = assert_envelope(e.value, "dw_groupings")
    assert "gh auth login" in msg and "GH_TOKEN" in msg
    path = region_release_path(tmp_path / "_frozen", other)
    assert not path.exists()
    assert not (path.parent / (path.name + ".provenance.json")).exists()
    # A recorded release: checked against its SHA-256 and frozen, with no git_blob.
    assert q(ref=recorded)["GROUP"].tolist() == ["A"]
    path = region_release_path(tmp_path / "_frozen", recorded)
    assert path.is_file()
    prov = json.loads((path.parent / (path.name + ".provenance.json")).read_text(encoding="utf-8"))
    assert "git_blob" not in prov
    # ... and refused when its bytes are not the recorded ones.
    monkeypatch.setitem(mod._RELEASES, recorded, {"date": "2026-01-01", "sha256": "0" * 64})
    with pytest.raises(ValueError, match="The fetched file is not the release of 2026-01-01") as e:
        q(ref=recorded, overwrite=True)
    assert_envelope(e.value, "dw_groupings")


def test_the_blob_id_request_tries_each_route(monkeypatch):
    # The routes themselves, without the network: the API without a token
    # fails, there is no gh, and the token route returns GitHub's answer.
    blob = "cd" * 20
    seen = {}

    class Resp:
        status = 200

        def __init__(self, body):
            self._b = body

        def read(self, *a):
            return self._b

        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

    def urlopen(req):
        if isinstance(req, str):
            raise OSError("404: the repository is private")
        seen["auth"] = req.get_header("Authorization")
        seen["url"] = req.full_url
        return Resp(json.dumps({"type": "file", "sha": blob, "content": "", "encoding": "none"}).encode())

    monkeypatch.setattr(mod.shutil, "which", lambda name: None)
    monkeypatch.setattr(mod.urllib.request, "urlopen", urlopen)
    for k in ("GH_TOKEN", "GITHUB_TOKEN", "GITHUB_PAT"):
        monkeypatch.delenv(k, raising=False)
    assert mod._remote_blob(grouping_ref("a")) is None              # no token: no route left
    monkeypatch.setenv("GH_TOKEN", "t0ken")
    assert mod._remote_blob(grouping_ref("a")) == blob
    assert seen["auth"] == "Bearer t0ken"
    assert seen["url"].endswith(f"/contents/country_region.csv?ref={grouping_ref('a')}")


def test_a_download_counts_only_when_it_starts_with_the_release_header(tmp_path):
    page = tmp_path / "page.html"; page.write_text("<html>\nsign in\n", encoding="utf-8")
    empty = tmp_path / "empty.csv"; empty.write_bytes(b"")
    good = tmp_path / "good.csv"; region_release_frame(REF_AREA="KEN", GROUP="A").to_csv(good, index=False)
    bare = tmp_path / "bare.csv"; bare.write_text(",".join(mod._COLUMNS) + "\n", encoding="utf-8")
    short = tmp_path / "short.csv"; short.write_text("is_latest,unicef_root_code\n", encoding="utf-8")
    assert not mod._layout_ok(page)
    assert not mod._layout_ok(empty)
    assert not mod._layout_ok(short)
    assert not mod._layout_ok(tmp_path / "missing.csv")
    assert mod._layout_ok(good)
    assert mod._layout_ok(bare)
    assert set(mod._COLUMNS) <= set(REGION_RELEASE_COLUMNS)


def test_download_tries_each_route_and_counts_only_a_file_with_the_header(tmp_path, monkeypatch):
    # The routes themselves, without the network: the public URL answers with
    # a web page, there is no gh, and the token route returns the file.
    dest = tmp_path / "dl.csv"
    good = region_release_frame(REF_AREA="KEN", GROUP="A").to_csv(index=False).encode()

    def public(url, filename):
        with open(filename, "wb") as f:
            f.write(b"<html>sign in</html>\n")

    class Resp:
        status = 200

        def __init__(self, body):
            self._b = body

        def read(self, *a):
            b, self._b = self._b, b""
            return b

        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

    seen = {}

    def urlopen(req):
        seen["auth"] = req.get_header("Authorization")
        return Resp(good)

    monkeypatch.setattr(mod.urllib.request, "urlretrieve", public)
    monkeypatch.setattr(mod.shutil, "which", lambda name: None)
    monkeypatch.setattr(mod.urllib.request, "urlopen", urlopen)
    for k in ("GH_TOKEN", "GITHUB_TOKEN", "GITHUB_PAT"):
        monkeypatch.delenv(k, raising=False)
    assert mod._download(grouping_ref("a"), dest) is False         # no token: no route left
    monkeypatch.setenv("GITHUB_TOKEN", "t0ken")
    assert mod._download(grouping_ref("a"), dest) is True
    assert seen["auth"] == "Bearer t0ken"
    assert mod._layout_ok(dest)


def test_messages_follow_verbose(tmp_path, capsys):
    write_region_release(tmp_path, region_release_frame(REF_AREA="KEN", GROUP="A"))
    dw_groupings(verbose=True)
    assert "[cso_toolkit.dw_groupings] returned 1 groups in 1 groupings (1 memberships)" in capsys.readouterr().out
    dw_groupings(verbose=False)
    assert capsys.readouterr().out == ""
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        dw_groupings(verbose=False, debug=True)
    assert "[cso_toolkit.dw_groupings:debug] frozen file:" in capsys.readouterr().out
