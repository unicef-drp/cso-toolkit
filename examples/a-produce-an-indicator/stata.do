* Use case A: produce an indicator file.
*
* A producer reads an API download and a country list, checks the keys,
* joins them, saves the result to the canonical working-data folder (which
* writes the provenance sidecar) and compares it with the previous vintage.
* In this twin the join is -merge-, Stata's own command; the keys are checked with -dw_isid-, as in
* R and Python (-isid- refuses a missing key, #512); it saves with -dw_save-
* and compares with -dw_compare-. It makes no Z: copy.
*
* Everything happens in a temporary folder that stands in for the Teams
* folders, so the do-file runs offline anywhere. Run it from the repository
* root:
*     do examples/a-produce-an-indicator/stata.do
* Twins: r.R and python.py in this folder.

version 16
clear all
adopath ++ "`c(pwd)'/stata/src"
local fixtures : env CSO_FIXTURES
if "`fixtures'" == "" local fixtures "conformance/fixtures"

* 1. The session: a producer, with every root in a temporary folder
local root = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local root = regexr("`root'", "/$", "") + "/use_case_a_`stamp'"
mkdir "`root'"
* The settings come from a user config, as on a laptop
* (~/.config/user_config.yml); this one is written for the example.
tempname fh
file open `fh' using "`root'/user_config.yml", write text replace
file write `fh' `"dw_mode: "producer""' _n
file write `fh' `"teamsFolderCanonical: "`root'/teams""' _n
file write `fh' `"teamsRawData: "`root'/teams/raw""' _n
file write `fh' `"teamsRawDataCanonical: "`root'/teams/raw""' _n
file write `fh' `"teamsWrkData: "`root'/teams/wrk""' _n
file write `fh' `"teamsWrkDataCanonical: "`root'/teams/wrk""' _n
file close `fh'
dw_load_config , filepath("`root'/user_config.yml")
assert "$dw_mode" == "producer"
global teamsFolder "$teamsFolderCanonical"

* On a Windows laptop the network share behind Z: is mapped once, from the
* letter and share in the config. Here only a dry run, with the letter and
* share given, so nothing is mapped and no config is read.
if "`c(os)'" == "Windows" {
    dw_map_drive , letter(Y:) unc(\\host\share) dryrun force
}
mkdir "$teamsFolder"
dw_mkdir, parent("$teamsFolder") newfolders("raw/_apis/wb")
dw_mkdir, parent("$teamsFolder") newfolders("wrk/xx")

* 2. The inputs: the country list, then the API download
import delimited using "`fixtures'/merge_right.csv", varnames(1) case(preserve) stringcols(_all) clear
tempfile names
save `names'
copy "`fixtures'/compare_current.csv" "$teamsRawData/_apis/wb/wb_example.csv"
dw_api_fetch wb, fetchkey(wb_example)
local coded_warnings "`r(warning_codes)'"    // copied by hand: it has no record
* A do-file that only uses the copy reads it with dw_use_fetch, which never
* calls the API, and stops with the name of the do-file that fetches when there is none
local rows = _N
dw_use_fetch wb, fetchkey(wb_example) script(01_fetch.do)
assert _N == `rows'

* 3. Check the keys, then join (one name per country)
dw_isid REF_AREA TIME_PERIOD, where("API download")
merge 1:1 REF_AREA using `names', keep(master match) nogenerate
local rows_saved = _N

* 4. Save: the sidecar is written beside the file
dw_save, filename(dw_xx_example) path("$teamsWrkData/xx") ///
    idvars(REF_AREA TIME_PERIOD) title("Example indicator") vintage("2026-12")
capture confirm file "$teamsWrkData/xx/dw_xx_example.dta.provenance.json"
local sidecar = cond(_rc == 0, "true", "false")

* 5. Compare with the previous vintage
import delimited using "`fixtures'/compare_reference.csv", varnames(1) case(preserve) clear
save "`root'/previous.dta"
dw_use, filename("dw_xx_example.dta") path("$teamsWrkData/xx")
save "`root'/current.dta"
dw_compare, current("`root'/current.dta") reference("`root'/previous.dta") ///
    idvars(REF_AREA TIME_PERIOD) valuevars(OBS_VALUE) tol(1e-5)
local added = r(n_added)
local removed = r(n_removed)
local changed = r(n_changed_rows)

* The result, as the R and Python twins write it (the steps Stata has)
* The test suite names the file in $cso_example_result (Stata cannot set
* an environment variable for itself); a shell can use CSO_EXAMPLE_RESULT.
local out "$cso_example_result"
if "`out'" == "" local out : env CSO_EXAMPLE_RESULT
display as result "rows_saved `rows_saved'; sidecar `sidecar'; added `added'; removed `removed'; changed `changed'"
if "`out'" != "" {
    tempname fh
    file open `fh' using "`out'", write text replace
    file write `fh' `""step","value""' _n
    foreach s in rows_saved sidecar added removed changed coded_warnings {
        file write `fh' `""`s'","``s''""' _n
    }
    file close `fh'
}
