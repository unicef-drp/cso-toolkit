* Use case C: review someone's run.
*
* A producer has deposited two input files and an output on Teams. A
* reviewer reruns the step from the deposited inputs into the sandbox and
* compares the rerun with the producer's output. Stata has no
* dw_fetch_inputs, dw_check_deposit, dw_stage or provenance commands yet: a
* Stata reviewer reads the canonical inputs in place, and the do-file
* checks that a live API call is refused in a reviewer session.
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

* 1. The folders: Teams (the deposit) and the reviewer's sandbox
local root = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local root = regexr("`root'", "/$", "") + "/use_case_c_`stamp'"
mkdir "`root'"
dw_mkdir, parent("`root'") newfolders("teams/out")
dw_mkdir, parent("`root'") newfolders("sandbox/out")
global teamsFolderCanonical "`root'/teams"
global teamsRawDataCanonical "`root'/teams"
global teamsWrkDataCanonical "`root'/teams"

* 2. What the producer did: ran the step and saved the output on Teams
global dw_mode "producer"
global teamsFolder "`root'/teams"
global teamsRawData "`root'/teams"
global teamsWrkData "`root'/teams"
the_step "`deposit'"
dw_save, filename(totals) path("`root'/teams/out") idvars(REF_AREA)

* 3. The reviewer's session: reads canonical folders, writes to the sandbox
global dw_mode "reviewer"
global teamsFolder "`root'/sandbox"
global teamsRawData "`root'/sandbox"
global teamsWrkData "`root'/sandbox"

* 4. A reviewer never calls a live API: the guard stops the session
capture dw_require_no_api , context("xx/live_fetch")
local live_api_refused = cond(_rc == 459, "true", "false")
assert "`live_api_refused'" == "true"

* 5. Rerun the step on the deposited inputs and save it in the sandbox
the_step "`deposit'"
dw_save, filename(totals_rerun) path("`root'/sandbox/out") idvars(REF_AREA)
local rows_in_rerun = _N

* 6. Same values?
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
    foreach s in live_api_refused rows_in_rerun added removed changed {
        file write `fh' `""`s'","``s''""' _n
    }
    file close `fh'
}
