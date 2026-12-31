*! test_examples.do -- the examples in the Stata help files run.
*
* Every help file in stata/src/ has an Examples section, and the calls it
* shows run here as written, in a temporary folder that stands in for the
* Teams roots ($teamsWrkData and the others). Two calls are not run: the
* dw_map_drive calls that map a drive (only its dryrun is), and dw_use's
* verify_z(sha256), which needs a Z: mirror. QA plan, section 5.5. Mirror:
* R runs its @examples in R CMD check; python/tests/test_examples.py runs
* the docstring examples.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_examples.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_examples_`stamp'"
capture mkdir "`d'"
foreach sub in raw wrk wrk_canonical tmp {
    capture mkdir "`d'/`sub'"
}
global dw_mode "producer"
global teamsRawData "`d'/raw"
global teamsRawDataCanonical "`d'/raw"
global teamsWrkData "`d'/wrk"
global teamsWrkDataCanonical "`d'/wrk_canonical"
global wrkdir "`d'/wrk/ws"
global tempdir "`d'/tmp"

* DOC-01. Every help file has an Examples section that shows at least one call.
local helps : dir "`repo'/stata/src" files "*.sthlp"
foreach h of local helps {
    local t = fileread("`repo'/stata/src/`h'")
    if strpos(`"`t'"', "{title:Examples}") == 0 | strpos(`"`t'"', "{cmd:. ") == 0 {
        display as error "`h' has no Examples section with a call"
        exit 9
    }
}

* DOC-02. dw_collaboration: a folder without cso_project.yml is single-producer
* dw_collaboration
dw_collaboration, root("`d'")
assert "`r(model)'" == "single-producer"

* DOC-03. dw_mkdir: the nested folders are made
* dw_mkdir
dw_mkdir, parent("$teamsRawData") newfolders("ws/output/final")
return list
local created `"`r(folder)'"'
mata: st_local("ok", strofreal(direxists("`d'/raw/ws/output/final")))
assert `ok' == 1

* DOC-04. dw_save in producer mode: the file and its sidecar are written
* dw_save: producer-mode save with full metadata
clear
quietly set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
gen str5 INDICATOR = "WS_01"
gen int TIME_PERIOD = 2024
gen double OBS_VALUE = _n
gen str4 DATA_SOURCE = "JMP"
capture mkdir "$teamsWrkData/ws"
dw_save, filename(dw_ws_water) path("$teamsWrkData/ws") idvars(REF_AREA INDICATOR TIME_PERIOD) ///
    title("WASH indicators - UNICEF DW format") ///
    producer("01_dw_prep/012_codes/ws/02_aggregate.do") ///
    sources("JMP 2024; MICS6 latest") ///
    contact("@karavan88") ///
    vintage("2026-05")
confirm file "$teamsWrkData/ws/dw_ws_water.dta"
confirm file "$teamsWrkData/ws/dw_ws_water.dta.provenance.json"
* ... and in the deposit
confirm file "$teamsWrkDataCanonical/ws/dw_ws_water.dta"
confirm file "$teamsWrkDataCanonical/ws/dw_ws_water.dta.provenance.json"

* DOC-05. dw_save in reviewer mode: allow_canonical_write writes into a canonical root
* dw_save: reviewer-mode bootstrap into a canonical root
clear
quietly set obs 1
gen key = 1
global dw_mode "reviewer"
capture mkdir "$teamsRawDataCanonical/_apis"
capture mkdir "$teamsRawDataCanonical/_apis/bootstrap"
dw_save, filename(seed) path("$teamsRawDataCanonical/_apis/bootstrap") ///
    idvars(key) allow_canonical_write
confirm file "$teamsRawDataCanonical/_apis/bootstrap/seed.dta"
global dw_mode "producer"

* DOC-06. dw_use: the file is read, and cols() reads the named variables only
* dw_use
clear
quietly set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
gen str5 INDICATOR = "ED_01"
gen double OBS_VALUE = _n
gen int TIME_PERIOD = 2024
capture mkdir "$teamsWrkData/ed"
dw_save, filename(dw_ed_edu) path("$teamsWrkData/ed") idvars(REF_AREA INDICATOR)
clear
dw_use , filename("dw_ed_edu.dta") path("$teamsWrkData/ed")
assert _N == 2
clear
dw_use , filename("dw_ed_edu.dta") path("$teamsWrkData/ed") cols(REF_AREA INDICATOR OBS_VALUE)
confirm variable REF_AREA INDICATOR OBS_VALUE
capture confirm variable TIME_PERIOD
assert _rc != 0

* DOC-07. dw_compare: one changed row is counted and the report is written
* dw_compare: a fresh run against the canonical deposit
capture mkdir "$teamsWrkDataCanonical/ws"
copy "$teamsWrkData/ws/dw_ws_water.dta" "$teamsWrkDataCanonical/ws/dw_ws.dta", replace
use "$teamsWrkData/ws/dw_ws_water.dta", clear
quietly replace OBS_VALUE = 9 in 2
save "$wrkdir/dw_ws.dta", replace
dw_compare, current("$wrkdir/dw_ws.dta") ///
    reference("$teamsWrkDataCanonical/ws/dw_ws.dta") ///
    idvars(REF_AREA INDICATOR TIME_PERIOD) ///
    valuevars(OBS_VALUE DATA_SOURCE) tol(1e-5) ///
    label("ws prod vs canonical") ///
    report("$tempdir/ws_compare.md")
assert r(n_changed_rows) == 1 & r(n_changed) == 1
confirm file "$tempdir/ws_compare.md"

* DOC-08. dw_load_config: filepath() reads the mode from a test config
* dw_load_config: the test-fixture form
tempname fh
file open `fh' using "`d'/tmp/dw_test_config.yml", write text replace
file write `fh' "dw_mode: producer" _n
file close `fh'
dw_load_config , filepath("`d'/tmp/dw_test_config.yml")
assert "$dw_mode" == "producer"

* DOC-09. dw_map_drive: the dryrun returns its status (Windows only)
* dw_map_drive: a dryrun of the explicit form (the other calls map a drive)
if "`c(os)'" == "Windows" {
    * explicit letter and share, so no user config is read
    dw_map_drive , letter(Y:) unc(\\host\share) dryrun force
    assert "`r(status)'" == "dryrun"
}

* DOC-10. dw_require_no_api: a producer session passes
* dw_require_no_api: passes in a producer session
global dw_mode "producer"
global dw_apis_allowed "true"
dw_require_no_api , context("ed/06_pull_uis")
local cache_path "`d'/raw/_apis/uis/missing.csv"
local sector "ed"
capture confirm file "`cache_path'"
if _rc != 0 {
    dw_require_no_api , context("`sector'/live_fetch")
    // ... live API call goes here ...
}

* DOC-10b. dw_require_no_api: a reviewer session stops with 459
* ... and stops a reviewer session with r(459)
global dw_mode "reviewer"
capture dw_require_no_api , context("ed/06_pull_uis")
assert _rc == 459
global dw_mode "producer"

* DOC-11. dw_save to CSV: overwrite replaces the file of an earlier run
* dw_save: the same data as CSV, replacing an earlier run's file
use "$teamsWrkData/ws/dw_ws_water.dta", clear
dw_save, filename(dw_ws_water.csv) path("$teamsWrkData/ws") idvars(REF_AREA INDICATOR TIME_PERIOD) overwrite
dw_save, filename(dw_ws_water.csv) path("$teamsWrkData/ws") idvars(REF_AREA INDICATOR TIME_PERIOD) overwrite force
assert "`r(format)'" == "csv"

* DOC-12. dw_verbosity: each switch sets r(verbose) and r(debug)
* dw_verbosity
dw_verbosity, noverbose
assert r(verbose) == 0
dw_verbosity, debug
assert r(verbose) == 1 & r(debug) == 1
dw_verbosity, verbose nodebug
assert r(verbose) == 1 & r(debug) == 0

* DOC-13. dw_toolkit_version: a version is returned
* dw_toolkit_version
dw_toolkit_version
display "made with cso-toolkit `r(version)'"
assert "`r(version)'" != ""

* DOC-14. dw_root: the wrk and raw roots are returned
* dw_root
dw_root wrk
display "`r(root)'"
assert "`r(root)'" == "$teamsWrkData"
dw_root raw
assert "`r(root)'" == "$teamsRawData"

* DOC-15. dw_resolve_path: name(), sector(), vintage() and kind() give the path
* dw_resolve_path
dw_resolve_path, name(dw_ed_edu.csv) sector(ed) kind(wrk)
assert "`r(path)'" == "$teamsWrkData/ed/dw_ed_edu.csv"
dw_resolve_path, name(uis.csv) sector(ed) vintage(2026-05) kind(raw)
assert "`r(path)'" == "$teamsRawData/ed/2026-05/uis.csv"
dw_resolve_path, path(ed/dw_ed_edu.csv)
display "`r(path)'"

* DOC-16. dw_is_canonical: a path in the deposit is canonical, one in the temporary folder is not
* dw_is_canonical
dw_is_canonical "$teamsWrkDataCanonical/ed/dw_ed_edu.csv"
if r(canonical) == 1 display "in the deposit"
assert r(canonical) == 1
dw_is_canonical "`c(tmpdir)'/x.csv"
assert r(canonical) == 0

* DOC-17. dw_isid: a unique key passes; a key variable that is absent stops with 111
* dw_isid
clear
set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
dw_isid REF_AREA
capture dw_isid REF_AREA TIME_PERIOD, where("ed/dw_ed_edu.csv")
assert _rc == 111

* DOC-18. dw_merge: m:1 brings the region onto each row
* dw_merge
clear
set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
gen region = cond(_n == 1, "North", "South")
save "`c(tmpdir)'/regions.dta", replace
replace REF_AREA = "AAA"
drop region
gen OBS_VALUE = _n
dw_merge m:1 REF_AREA using "`c(tmpdir)'/regions.dta"
assert _N == 2 & region[1] == "North" & region[2] == "North"

* DOC-19. dw_verify_z: the Z: copy matches by size and by sha256
* dw_verify_z: a Teams file and its Z: copy, made here
global teamsFolderCanonical "`d'/teams"
global dwZDrive "`d'/z"
global dw_z_available "1"
foreach side in teams z teams/ed z/ed {
    capture mkdir "`d'/`side'"
}
copy "$teamsWrkData/ws/dw_ws_water.csv" "`d'/teams/ed/dw_ed_edu.csv", replace
copy "$teamsWrkData/ws/dw_ws_water.csv" "`d'/z/ed/dw_ed_edu.csv", replace
dw_verify_z "$teamsFolderCanonical/ed/dw_ed_edu.csv"
assert "`r(status)'" == "match_size"
dw_verify_z "$teamsFolderCanonical/ed/dw_ed_edu.csv", compare(sha256)
if "`r(status)'" == "sha256_mismatch" display as error "the Z: copy differs"
assert "`r(status)'" == "match_sha256"
global teamsFolderCanonical ""
global dwZDrive ""
global dw_z_available ""

* DOC-20. dw_apply_time_window: the latest year in the window, with an exemption and an exclusion
* dw_apply_time_window
clear
set obs 4
gen str3 REF_AREA = word("AAA AAA BBB CCC", _n)
gen TIME_PERIOD = real(word("2015 2021 2012 2020", _n))
gen OBS_VALUE = _n
dw_apply_time_window, startyear(2018) endyear(2023) exemptions(BBB) exclusions(CCC)
list
assert _N == 2 & REF_AREA[1] == "AAA" & TIME_PERIOD[1] == 2021 & REF_AREA[2] == "BBB"

* DOC-21. dw_generate_agg_footnote: the two footnotes of the help file
* dw_generate_agg_footnote
dw_generate_agg_footnote, countrycoverage(42) totalcountries(54) popcoverage(0.87) startyear(2018) endyear(2023)
display r(footnote)
assert "`r(footnote)'" == "Based on latest estimates from 2018 to 2023. 42/54 countries (87 % population coverage)"
dw_generate_agg_footnote, countrycoverage(42) totalcountries(54) popcoverage(0.87) exemptions(AAA) exclusions(BBB CCC)
assert "`r(footnote)'" == "42/54 countries (87 % population coverage). Exemptions: AAA. Exclusions: BBB, CCC"

* DOC-22. dw_nestweight: the adjusted weights by stratum
* dw_nestweight
clear
set obs 5
gen str2 stratum = word("s1 s1 s1 s2 s2", _n)
gen stunting = real(word("1 . 0 1 0", _n))
gen w = real(word("2 1 1 1 3", _n))
dw_nestweight stunting, by(stratum) weight(w) newweight(w_adj)
list
assert abs(w_adj[1] - 8/3) < 1e-12 & w_adj[2] == 0 & abs(w_adj[3] - 4/3) < 1e-12 & w_adj[4] == 1 & w_adj[5] == 3

* DOC-23. dw_aggregate_data: the weighted means by region and the World row
* dw_aggregate_data
clear
set obs 4
gen str2 Region_Code = word("R1 R1 R2 R2", _n)
gen value = real(word("10 20 5 8", _n))
gen weight = real(word("1 3 2 4", _n))
dw_aggregate_data, value(value) weight(weight) by(Region_Code) method(weighted_mean) popcoverage countrycoverage
list
assert _N == 3 & Aggregate[1] == 17.5 & Aggregate[2] == 7 & Region_Code[3] == "World"

* DOC-24. dw_aggregate_data_v2: the aggregates, the coverage counts and the WORLD row
* dw_aggregate_data_v2
clear
set obs 5
gen str3 REF_AREA = word("AAA BBB CCC DDD EEE", _n)
gen str2 Region_Code = word("R1 R1 R1 R2 R2", _n)
gen value = real(word("10 20 . 5 8", _n))
gen weight = real(word("1 3 2 2 4", _n))
dw_aggregate_data_v2, value(value) weight(weight) by(Region_Code) coveragethreshold(0.5)
list
assert _N == 3 & Aggregate[1] == 17.5 & Country_Coverage[1] == 2 & Total_Countries[1] == 3 & Region_Code[3] == "WORLD"

* DOC-25. dw_groupings and dw_aggregate_groupings: the groups of a frozen release and the aggregates by group
* dw_groupings and dw_aggregate_groupings: a synthetic release, frozen
* where dw_groupings reads it, with its provenance record
local ref = 40 * "a"
local fz "`d'/_frozen/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/`ref'"
local acc ""
foreach part in _frozen raw.githubusercontent.com unicef-drp Country-and-Region-Metadata-API-DB `ref' {
    local acc "`acc'/`part'"
    capture mkdir "`d'`acc'"
}
tempname fh
file open `fh' using "`fz'/country_region.csv", write text replace
file write `fh' "is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name" _n
file write `fh' "True,WB_INCOME,WB_HI,AAA,High income,Alpha,Alpha" _n
file write `fh' "True,WB_INCOME,WB_HI,BBB,High income,Beta,Beta" _n
file write `fh' "True,WB_INCOME,WB_LI,CCC,Low income,Gamma,Gamma" _n
file close `fh'
_dw_sha256 using "`fz'/country_region.csv"
file open `fh' using "`fz'/country_region.csv.provenance.json", write text replace
file write `fh' `"{"sha256": "`r(sha256)'"}"' _n
file close `fh'
global dw_frozen_root "`d'/_frozen"
global dw_grouping_ref "`ref'"
dw_groupings
assert _N == 3 & GROUP[1] == "WB_HI" & REF_AREA_NAME[3] == "Gamma"
dw_groupings, groupings(WB_INCOME)
tabulate GROUP
assert r(r) == 2
clear
set obs 3
gen str3 REF_AREA = word("AAA BBB CCC", _n)
gen str1 INDICATOR = "X"
gen TIME_PERIOD = 2020
gen value = real(word("10 20 30", _n))
gen w = real(word("1 3 2", _n))
dw_aggregate_groupings, value(value) weight(w) groupings(WB_INCOME)
list
assert _N == 5 & REF_AREA[4] == "WB_HI" & value[4] == 17.5 & REF_AREA[5] == "WB_LI" & value[5] == 30
* DOC-25b. dw_groupings: ref() and the dw_grouping_ref global read the release pinned in the help file
* The help's pinned release: the synthetic file frozen again at that commit.
* Stata records the SHA-256 of its default release only, so a file of
* another commit is checked against its provenance record.
local nov "efc7276f0592ef857caa4b2abd4cea10ff0d8c7f"
local fznov "`d'/_frozen/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/`nov'"
capture mkdir "`fznov'"
copy "`fz'/country_region.csv" "`fznov'/country_region.csv"
copy "`fz'/country_region.csv.provenance.json" "`fznov'/country_region.csv.provenance.json"
dw_groupings, groupings(WB_INCOME) ref(efc7276f0592ef857caa4b2abd4cea10ff0d8c7f)
assert _N == 3 & "`r(ref)'" == "`nov'"
global dw_grouping_ref efc7276f0592ef857caa4b2abd4cea10ff0d8c7f
dw_groupings, groupings(WB_INCOME)
assert _N == 3 & "`r(ref)'" == "`nov'"
global dw_frozen_root ""
global dw_grouping_ref ""

* DOC-26. dw_provenance_read and dw_provenance_diff: the inputs are read back and a changed input is named
* dw_provenance_read and dw_provenance_diff: an output saved with its inputs
clear
quietly set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
gen str5 INDICATOR = "ED_01"
gen double OBS_VALUE = _n
dw_save, filename(dw_ed_edu.csv) path("$teamsWrkData/ed") idvars(REF_AREA INDICATOR) inputs(a.csv aaa) overwrite
dw_provenance_read "$teamsWrkData/ed/dw_ed_edu.csv"
display "`r(sha256)'  `r(n_inputs)' inputs: `r(inputs_files)'"
assert "`r(inputs_files)'" == "a.csv"
dw_provenance_read "$teamsWrkData/ed/dw_ed_edu.csv", saving("`c(tmpdir)'/previous") replace
local out "$teamsWrkData/ed/dw_ed_edu.csv"
dw_provenance_read "`out'", saving("`c(tmpdir)'/previous") replace
* ... the pipeline runs and saves `out' again with dw_save, inputs() ...
dw_save, filename(dw_ed_edu.csv) path("$teamsWrkData/ed") idvars(REF_AREA INDICATOR) inputs(a.csv aaa2) overwrite force
dw_provenance_diff, previous("`c(tmpdir)'/previous") current("`out'")
if "`r(status)'" == "inputs_changed" display "changed: `r(inputs_changed)'"
assert "`r(status)'" == "inputs_changed" & "`r(inputs_changed)'" == "a.csv"

* DOC-27. dw_profile_diff: the profile of two files names the column that differs
* dw_profile_diff: two files in the working folder
local here "`c(pwd)'"
quietly cd "`d'/tmp"
clear
quietly set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
gen TIME_PERIOD = 2020
gen double OBS_VALUE = _n
quietly save deposit.dta, replace
quietly replace OBS_VALUE = OBS_VALUE * 2
quietly save new.dta, replace
dw_profile_diff, current("new.dta") reference("deposit.dta") idvars(REF_AREA TIME_PERIOD) numericvars(OBS_VALUE)
matrix list r(diag_magnitude)
assert "`r(diag_columns)'" == "OBS_VALUE"
quietly cd "`here'"

* DOC-28. dw_check_deposit and dw_fetch_inputs: the local input matches the deposit; the inputs are fetched and recorded
* dw_check_deposit, dw_fetch_inputs: a deposit on Teams, made here
global repo "`d'/repo"
global teamsFolderCanonical "`d'/teams"
_dw_files mkdir "$teamsFolderCanonical/02_inputs/targets/2024"
_dw_files mkdir "$repo/inputs/2024"
clear
quietly set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
gen double target = _n
quietly export delimited using "$teamsFolderCanonical/02_inputs/targets/2024/targets.csv", replace
copy "$teamsFolderCanonical/02_inputs/targets/2024/targets.csv" "$repo/inputs/2024/targets.csv"
dw_check_deposit "$repo/inputs/2024/targets.csv", localroot("$repo/inputs") reldir("02_inputs/targets")
assert r(n_ok) == 1
capture frame drop inputs
dw_fetch_inputs, localroot("$repo/02_inputs/targets") reldir("02_inputs/targets") pattern("\.csv$") frame(inputs)
local in `"`r(inputs)'"'
* ... the pipeline ...
dw_save, filename(targets.csv) path("$teamsWrkData/ed") idvars(REF_AREA) inputs(`in')
confirm file "$repo/02_inputs/targets/2024/targets.csv"
frame drop inputs
global repo ""
global teamsFolderCanonical ""

* DOC-29. dw_stage: outside reviewer mode the path given is returned
* dw_stage: outside reviewer mode it returns the path it is given
_dw_files mkdir "$teamsRawDataCanonical/nt"
clear
quietly set obs 1
gen str3 id = "AAA"
gen value = 1
quietly export delimited using "$teamsRawDataCanonical/nt/regions.csv", replace
dw_stage "$teamsRawDataCanonical/nt/regions.csv"
import delimited using "`r(path)'", clear
assert _N == 1 & id == "AAA"

* DOC-30. dw_set_collaboration: the project file is written
* dw_set_collaboration: a project folder of its own
global rootFolder "`d'/proj"
_dw_files mkdir "$rootFolder"
dw_set_collaboration multi-producer, root("$rootFolder") members(ann bob)
display "`r(project_file)': `r(sidecars_updated)' of `r(sidecars_found)' sidecar(s) baselined"
assert r(project_file_changed) == 1
confirm file "$rootFolder/cso_project.yml"
global rootFolder ""
global dw_collaboration_model ""
global dw_project_file ""

* DOC-31. dw_api_fetch, dw_api_inventory and dw_pop: the frozen copy is read, listed and filtered
* dw_api_fetch, dw_api_inventory, dw_pop: a copy written here, as a
* producer's dw_api_fetch would
_dw_files mkdir "$teamsRawDataCanonical/_apis/wb"
_dw_files mkdir "$teamsRawDataCanonical/_apis/un"
clear
quietly set obs 8
gen str3 iso3c = cond(_n <= 4, "AFG", "BGD")
gen date = 2018 + mod(_n - 1, 4) + 1
gen double value = 1000 * _n
quietly export delimited using "$teamsRawDataCanonical/_apis/wb/wb_population_sp_pop_totl.csv", replace
clear
quietly set obs 1
gen str3 REF_AREA = "AFG"
gen double rate = 0.5
quietly export delimited using "$teamsRawDataCanonical/_apis/un/rates.tsv", delimiter(tab) replace
dw_api_fetch wb, fetchkey(wb_population_sp_pop_totl)
assert r(N) == 8
dw_api_fetch un, fetchkey(rates) ext(tsv)
assert r(N) == 1 & rate == 0.5
dw_api_inventory
* bootstrap/seed (dw_save, above), un/rates and the wb copy
assert r(N) == 3
dw_api_inventory wb
assert r(N) == 1 & fetch_key == "wb_population_sp_pop_totl"
dw_pop, source(wb)
assert _N == 2 & TIME_PERIOD == 2022
dw_pop, source(wb) year(2019 2022)
assert _N == 4
dw_pop, source(wb) countries(AFG BGD) year(2020)
assert _N == 2 & OBS_VALUE[2] == 6000

* DOC-32. dw_api_fetch, dw_publish and dw_default_unicef_allowlist: a copy read, a fetch, a dry run and an added pattern
* dw_api_fetch, dw_publish, dw_default_unicef_allowlist
dw_api_fetch wb, fetchkey(wb_population_sp_pop_totl)
assert "`r(status)'" == "cache" & r(N) == 8
clear
quietly set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
gen double target = _n
quietly export delimited using "$teamsWrkData/targets.csv", replace
local mode_was "$dw_mode"
global dw_mode "producer"
global dw_apis_allowed "true"
dw_api_fetch csv, fetchkey(targets) url("$teamsWrkData/targets.csv")
assert "`r(status)'" == "fetched" & r(N) == 2
global dw_mode "`mode_was'"
global dw_apis_allowed ""
_dw_files mkdir "$teamsWrkData/hva"
quietly export delimited using "$teamsWrkData/hva/dw_hva_u5mr.csv", replace
dw_publish "$teamsWrkData/hva/dw_hva_u5mr.csv", indicator(U5MR) vintage(2025) sector(hva)
display `"`r(response_body)'"'
assert "`r(status)'" == "dry_run"
dw_default_unicef_allowlist, set
global dw_url_allowlist `"$dw_url_allowlist "^https://raw\.githubusercontent\.com/my-org/""'
_dw_url_allowed "https://raw.githubusercontent.com/my-org/x/main/a.csv"
assert r(allowed) == 1
global dw_url_allowlist ""

* DOC-33. cso_toolkit_check, _diff, _pull, _sync and _update: each runs against a local clone
* cso_toolkit_check, _diff, _pull, _sync, _update: a synthetic clone of the
* toolkit at $tempdir/cso-toolkit (tags v0.1.0 and v0.2.0) and a consumer
* repository at $wrkdir with 00_functions/ at v0.1.0. No network: every call
* reads the clone, and check runs in reviewer mode (no upstream poll).
mata:
void _tex_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
void _tex_git(string scalar dir, string scalar args)
{
    string scalar st, q
    real scalar i
    q = char(34)
    st = st_tempfilename()
    for (i = 1; i <= 3; i++) {
        stata("quietly shell git -C " + q + dir + q + " -c user.name=examples -c user.email=examples@example.org" +
            " -c core.autocrlf=false -c commit.gpgsign=false -c tag.gpgsign=false " + args +
            " >nul 2>&1 && echo __OK__>" + q + st + q)
        if (fileexists(st)) return
    }
    errprintf("git %s failed in %s\n", args, dir)
    exit(459)
}
end
local nl = char(10)
local tk "$tempdir/cso-toolkit"
_dw_files mkdir "`tk'/r/R"
_dw_files mkdir "$wrkdir/00_functions"
mata: _tex_put("`tk'/r/DESCRIPTION", "Package: csotoolkit`nl'Version: 0.1.0`nl'")
mata: _tex_put("`tk'/r/R/a.R", "# a at v0.1.0`nl'"); _tex_put("`tk'/NEWS.md", "# NEWS`nl'`nl'## v0.1.0 (2026-01-01)`nl'`nl'- first release`nl'")
mata: _tex_git("`tk'", "init --quiet"); _tex_git("`tk'", "add -A"); _tex_git("`tk'", "commit --quiet -m v0.1.0"); _tex_git("`tk'", "tag v0.1.0")
mata: _tex_put("`tk'/r/R/a.R", "# a at v0.2.0`nl'"); _tex_put("`tk'/NEWS.md", "# NEWS`nl'`nl'## v0.2.0 (2026-02-01)`nl'`nl'- a.R learns a trick`nl'`nl'## v0.1.0 (2026-01-01)`nl'`nl'- first release`nl'")
mata: _tex_git("`tk'", "add -A"); _tex_git("`tk'", "commit --quiet -m v0.2.0"); _tex_git("`tk'", "tag v0.2.0")
mata: _tex_put("$wrkdir/00_functions/a.R", "# a at v0.1.0`nl'")
mata: _tex_put("$wrkdir/00_functions/.toolkit_manifest.yml", "source: " + char(34) + "unicef-drp/cso-toolkit" + char(34) + "`nl'pulled_version: " + char(34) + "v0.1.0" + char(34) + "`nl'vendored:`nl'  - a.R`nl'")
mata: _tex_git("$wrkdir", "init --quiet"); _tex_git("$wrkdir", "add 00_functions"); _tex_git("$wrkdir", "commit --quiet -m vendor"); _tex_git("$wrkdir", "branch -M main")
global dw_mode "reviewer"
global dwFunct "$wrkdir/00_functions"
cso_toolkit_check
cso_toolkit_check v0.2.0, noquiet
return list
assert r(behind_target) == 1
global dw_mode "producer"
cso_toolkit_diff v0.2.0, toolkitsource("$tempdir/cso-toolkit")
display "`r(file1)': `r(status1)'"
assert "`r(status1)'" == "changed"
cso_toolkit_pull v0.2.0, dryrun toolkitsource("$tempdir/cso-toolkit")
assert "`r(action1)'" == "would_update"
cso_toolkit_sync, dryrun toolkitsource("$tempdir/cso-toolkit")
assert "`r(target_version)'" == "v0.2.0"
cso_toolkit_update v0.2.0, dryrun toolkitsource("$tempdir/cso-toolkit")
display "`r(branch)' from `r(base)': `r(nproblems)' problem(s)"
assert "`r(branch)'" == "chore/vendor-cso-toolkit-v0.2.0" & "`r(base)'" == "main"
cso_toolkit_pull v0.2.0, noconfirm toolkitsource("$tempdir/cso-toolkit")
assert "`r(action1)'" == "updated"
global dwFunct ""

* DOC-34. dw_profile_create, dw_profile_review, the Markdown report and dw_test_scripts: each example runs
* dw_profile_create, dw_profile_review, dw_generate_markdown_report,
* dw_process_all_csv_files, dw_test_scripts
global dw_mode "producer"
_dw_files mkdir "$tempdir/review/data"
_dw_files mkdir "$tempdir/review/scripts"
dw_profile_create My-Sector-Project, title("My Sector Project") outputpath("$tempdir/review")
confirm file "$tempdir/review/profile_My-Sector-Project.do"
dw_profile_create DW-Production, title("UNICEF DW Production") zdrivecheck outputpath("$tempdir/review") overwrite
dw_profile_review "$tempdir/review/profile_My-Sector-Project.do"
assert r(nfail) == 0
dw_profile_review "$tempdir/review/profile_My-Sector-Project.do", norequiredwmode requirezdrive
assert r(nfail) == 1 & "`r(status8)'" == "fail"
clear
quietly set obs 4
gen str3 REF_AREA = cond(_n <= 2, "AAA", "BBB")
gen int TIME_PERIOD = 2019 + mod(_n, 2)
gen str4 INDICATOR = "ED_1"
gen double OBS_VALUE = 10 * _n
quietly export delimited using "$tempdir/review/data/ed_rates.csv", replace
dw_generate_markdown_report "$tempdir/review/data/ed_rates.csv", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE) outputpath("$tempdir/review/reports")
confirm file "$tempdir/review/reports/ed_rates.md"
dw_process_all_csv_files "$tempdir/review/data", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE) outputpath("$tempdir/review/reports")
assert r(n) == 1
mata: _tex_put(st_global("tempdir") + "/review/scripts/01_prep.do", "import delimited " + char(34) + "raw.csv" + char(34) + ", clear" + char(10) + "print(1)" + char(10) + "dw_save, filename(x) path(.) idvars(id)" + char(10))
dw_test_scripts "$tempdir/review/scripts"
assert r(N) == 1 & "`r(rule1)'" == "io-import-delimited"
dw_test_scripts "$tempdir/review/scripts/01_prep.do", customrules(("custom-print" "style" "\bprint\(" "print() in a pipeline script." "use display"))
assert r(N) == 2 & "`r(rule2)'" == "custom-print"
dw_test_scripts "$tempdir/review/scripts", clear
assert _N == 1 & line == 1
capture noisily dw_test_scripts "$tempdir/review/scripts", erroronviolation
assert _rc == 459

* DOC-35. create_research_project, create_official_stats_project and the sector scripts: the files are written
* create_research_project, create_official_stats_project,
* dw_create_sector_script, create_dw_sector_script: offline, in $tempdir. The
* templates come from this clone. Not run: the vendor ... git examples, which
* name a local cso-toolkit clone (R keeps them in \dontrun).
create_research_project "$tempdir/learning-mobility", collaboration(single-producer) title("A research project")
display r(nwritten) " files; " r(path1) ": " r(status1)
assert r(nwritten) == r(n) & r(n) > 0
confirm file "$tempdir/learning-mobility/cso_project.yml"
create_official_stats_project "$tempdir/dw-nutrition", collaboration(single-producer) title("Nutrition indicators pipeline")
display r(nwritten) " files; " r(path1) ": " r(status1)
assert r(nwritten) == r(n) & r(n) > 0
dw_collaboration, root("$tempdir/dw-nutrition")
assert "`r(model)'" == "single-producer"
dw_create_sector_script "WASH" ws, basedir("$tempdir/sectors")
display "`r(path)'"
assert "`r(path)'" == "$tempdir/sectors/ws/00_run_ws.do"
confirm file "`r(path)'"
dw_create_sector_script "Nutrition" nt, basedir("$tempdir/sectors") inputsubpath(in raw) outputsubpath(out)
confirm file "$tempdir/sectors/nt/00_run_nt.do"
create_dw_sector_script "WASH" ws, projectroot("$tempdir/dw")
display "`r(path)'"
assert "`r(path)'" == "$tempdir/dw/01_dw_prep/012_codes/ws/00_run_ws.do"

* DOC-36. dw_run, dw_run_indicators and dw_run_scope: the steps of a plan are listed, run, compared and read back
* A project of its own in $tempdir: a plan of one sector, gn, whose one step
* makes two codes and keeps to those dw_run_indicators asks for. The deposit
* is made first, by the step run by hand, as a producer's run would leave it.
local keep_mode "$dw_mode"
local keep_wrk "$teamsWrkData"
local pj "$tempdir/dwrun"
foreach f in "" /code /code/gn /wrk /wrk/gn /dep /dep/gn {
    capture mkdir "`pj'`f'"
}
tempname fh
file open `fh' using "`pj'/run_plan.yml", write text replace
file write `fh' "code_root: code" _n "sectors:" _n "  gn:" _n "    selects: indicators" _n "    steps: [gn/01_make.do]" _n
file write `fh' "    compare:" _n "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA]}" _n
file close `fh'
file open `fh' using "`pj'/code/gn/01_make.do", write text replace
file write `fh' "clear" _n "quietly set obs 4" _n
file write `fh' `"gen str5 INDICATOR = cond(_n <= 2, "GN_A", "GN_B")"' _n
file write `fh' `"gen str3 REF_AREA = cond(mod(_n, 2) == 1, "AAA", "BBB")"' _n
file write `fh' "gen double OBS_VALUE = _n" _n
file write `fh' "dw_run_indicators" _n
file write `fh' `"if r(n) > 0 keep if strpos(" " + r(indicators) + " ", " " + INDICATOR + " ")"' _n
file write `fh' `"save "\$teamsWrkData/gn/dw_gn.dta", replace"' _n
file close `fh'
global projectFolder "`pj'"
global teamsWrkData "`pj'/dep"
global teamsWrkDataCanonical "`pj'/dep"
quietly do "`pj'/code/gn/01_make.do"
global teamsWrkData "`pj'/wrk"
global dw_mode "reviewer"
global USERNAME "tester"

dw_run, action(plan)
assert r(n_steps) == 2 & "`r(step1)'" == "gn/01_make.do"
dw_run, sector(gn)
display "`r(verdict)': `r(n_ok)' of `r(n_steps)' steps, `r(n_differing)' comparisons differ"
assert "`r(verdict)'" == "clean" & r(n_ok) == 2 & r(n_differing) == 0
confirm file "`r(log_file)'"
dw_run, sector(gn) indicator(GN_A) on_error(continue)
assert "`r(verdict)'" == "clean" & "`r(step1_indicators)'" == "GN_A"
dw_run, sector(gn) action(load)
assert _N == 4 & r(n_files) == 1

* dw_run_indicators: outside a run, all codes (none named)
dw_run_indicators
display r(n) " code(s): `r(indicators)'"
if r(n) > 0 keep if strpos(" " + r(indicators) + " ", " " + INDICATOR + " ")
assert r(n) == 0 & "`r(indicators)'" == "" & _N == 4

* dw_run_scope: outside a run, from DW_SCOPE_DOMAINS
global DW_SCOPE_DOMAINS ""
dw_run_scope
display "sector: `r(sector)' | domains: `r(domain)' | codes: `r(indicator)'"
local domains `"`r(domain)'"'
if "`domains'" == "" | strpos(" `domains' ", " cm ") display "the cm part runs"
assert "`domains'" == "" & r(inside) == 0
global DW_SCOPE_DOMAINS "cm"
dw_run_scope
assert "`r(domain)'" == "cm"
global DW_SCOPE_DOMAINS ""
capture macro drop DW_SCOPE_SEEN_*
global projectFolder ""
global USERNAME ""
global dw_mode "`keep_mode'"
global teamsWrkData "`keep_wrk'"
global teamsWrkDataCanonical "`d'/wrk_canonical"

* DOC-37. dw_download_raw and dw_download_files: a published file is saved, found the same on a second call, and a list is downloaded
* A folder of this computer stands for the source's site ($site, a file://
* address), so nothing is fetched from the network. The commands need Stata
* 17 or later (Java): in Stata 16 the examples are not run.
if c(stata_version) >= 17 {
    local keep_allow `"$dw_url_allowlist"'
    global dw_url_allowlist `""^file://""'
    global repo "`d'/repo_download"
    capture mkdir "$repo"
    capture mkdir "`d'/site"
    copy "$cso_fixtures/download/population.csv.gz" "`d'/site/population.csv.gz"
    copy "$cso_fixtures/download/codes.zip" "`d'/site/codes.zip"
    global site = "file://" + cond(substr("`d'", 1, 1) == "/", "", "/") + "`d'/site"
    tempname fh
    file open `fh' using "$repo/census_files.csv", write text replace
    file write `fh' "key,url,rel_path" _n "population,$site/population.csv.gz,census/2024/population.csv.gz" _n
    file write `fh' "codes,$site/codes.zip,census/2024/codes.zip" _n
    file close `fh'
    dw_download_raw "$site/population.csv.gz", to("census/2024/population.csv.gz") vintage(2024)
    assert "`r(status)'" == "new"
    dw_download_raw "$site/population.csv.gz", to("census/2024/population.csv.gz") vintage(2024)
    display "`r(status)'"
    assert "`r(status)'" == "same"
    confirm file "$teamsRawData/census/2024/population.csv.gz.provenance.json"
    capture frame drop got
    dw_download_files using "$repo/census_files.csv", sector(census) vintage(2024) frame(got)
    assert r(n) == 2 & "`r(status)'" == "same new"
    frame got: list key status
    frame got: assert _N == 2 & key[2] == "codes" & status[2] == "new"
    frame drop got
    global repo ""
    global site ""
    global dw_url_allowlist `"`keep_allow'"'
}

display as result "PASS: the help-file examples run."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
