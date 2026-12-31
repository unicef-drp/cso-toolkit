* Use case C: review someone's run.
*
* A producer has deposited two input files and an output on Teams, with a
* copy on Z:. A reviewer replaces an old copy of the output on Z:, reruns the step from the deposited inputs into the sandbox and
* compares the rerun with the producer's output. In this twin the reviewer
* reads the canonical inputs in place, without dw_fetch_inputs,
* dw_check_deposit or dw_stage, and the do-file checks that a live API call
* is refused in a reviewer session. dw_replace_z keeps the old copy, which
* needs Stata 17 or later; Stata 16 leaves that step out.
*
* The deposit is the made-up one in conformance/fixtures/deposit/, and every
* folder is temporary, so the do-file runs offline anywhere. Run it from the
* repository root:
*     do examples/c-review-a-run/stata.do
* Twins: r.R and python.py in this folder.

version 16
clear all
adopath ++ "`c(pwd)'/stata/src"
local fixtures : env CSO_FIXTURES
if "`fixtures'" == "" local fixtures "conformance/fixtures"
local deposit "`fixtures'/deposit/teams/inputs"

* The step under review: one row per country, the sum of its input values
capture program drop the_step
program define the_step
    args deposit
    import delimited using "`deposit'/2024/NUTRITION_2024.csv", varnames(1) case(preserve) clear
    tempfile first
    save `first'
    import delimited using "`deposit'/2025/WASH_2025.csv", varnames(1) case(preserve) clear
    append using `first'
    collapse (sum) OBS_VALUE = Value, by(Country)
    rename Country REF_AREA
end

* 1. The folders: Teams (the deposit), its Z: copy and the reviewer's sandbox
local root = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local root = regexr("`root'", "/$", "") + "/use_case_c_`stamp'"
mkdir "`root'"
dw_mkdir, parent("`root'") newfolders("teams/out")
dw_mkdir, parent("`root'") newfolders("sandbox/out")
dw_mkdir, parent("`root'") newfolders("z")
global dwZDrive "`root'/z"
global dw_z_available "1"
global teamsFolderCanonical "`root'/teams"
global teamsRawDataCanonical "`root'/teams"
global teamsWrkDataCanonical "`root'/teams"

* 2. What the producer did: ran the step and saved the output on Teams. The
*    second time Z: was not connected, which dw_save warns about, so Z:
*    still has the first output, where one value was wrong.
global dw_mode "producer"
global teamsFolder "`root'/teams"
global teamsRawData "`root'/teams"
global teamsWrkData "`root'/teams"
the_step "`deposit'"
quietly replace OBS_VALUE = 0 in 1
dw_save, filename(totals) path("`root'/teams/out") idvars(REF_AREA)
sleep 1100  // the records have the time to the second
global dw_z_available "0"
the_step "`deposit'"
dw_save, filename(totals) path("`root'/teams/out") idvars(REF_AREA) overwrite force
global dw_z_available "1"

* 3. The reviewer's session: reads canonical folders, writes to the sandbox
global dw_mode "reviewer"
global teamsFolder "`root'/sandbox"
global teamsRawData "`root'/sandbox"
global teamsWrkData "`root'/sandbox"

* 4. A reviewer never calls a live API: the guard stops the session
capture dw_require_no_api , context("xx/live_fetch")
local live_api_refused = cond(_rc == 459, "true", "false")
assert "`live_api_refused'" == "true"

* 5. Z: has the producer's first output: replace it with the deposit's file
local steps "live_api_refused"
if c(stata_version) >= 17 {
    dw_replace_z "`root'/teams/out/totals.dta"
    local old_copy_on_z "`r(status)'"
    local steps "`steps' old_copy_on_z"
}

* 6. Rerun the step on the deposited inputs and save it in the sandbox
the_step "`deposit'"
dw_save, filename(totals_rerun) path("`root'/sandbox/out") idvars(REF_AREA)
local rows_in_rerun = _N

* 7. Same values?
dw_compare, current("`root'/sandbox/out/totals_rerun.dta") ///
    reference("`root'/teams/out/totals.dta") idvars(REF_AREA) valuevars(OBS_VALUE)
local added = r(n_added)
local removed = r(n_removed)
local changed = r(n_changed_rows)

* The result, as the R and Python twins write it (the steps Stata has)
* The test suite names the file in $cso_example_result (Stata cannot set
* an environment variable for itself); a shell can use CSO_EXAMPLE_RESULT.
local out "$cso_example_result"
if "`out'" == "" local out : env CSO_EXAMPLE_RESULT
display as result "rows_in_rerun `rows_in_rerun'; added `added'; removed `removed'; changed `changed'"
if "`out'" != "" {
    tempname fh
    file open `fh' using "`out'", write text replace
    file write `fh' `""step","value""' _n
    foreach s in `steps' rows_in_rerun added removed changed {
        file write `fh' `""`s'","``s''""' _n
    }
    file close `fh'
}
