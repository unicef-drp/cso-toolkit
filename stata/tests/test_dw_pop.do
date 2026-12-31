*! test_dw_pop.do -- dw_pop with the UN population (#589).
*
* The parity case pop_un checks the figures, the messages and the stops in the
* three languages. Here: what a producer's session fetches and freezes, and
* frozen copies that cannot be used. Mirrors: r/tests/testthat/test-dw_pop_un.R
* and python/tests/test_dw_pop_un.py.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_pop.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug dw_apis_allowed teamsRawDataCanonical teamsRawData DW_TEST_WPP {
    global `g' ""
}
global dw_verbose "0"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_pop_`stamp'"
local lf "`d'/run.log"
_dw_files mkdir "`d'/_apis/csv"
foreach f in total total_by_sex age_2023 age_2025 {
    _fixture un_population_`f'.csv
    copy "`r(path)'" "`d'/_apis/csv/un_population_`f'.csv"
}
global teamsRawData "`d'"
global teamsRawDataCanonical "`d'"
global dw_mode "producer"
global dw_apis_allowed "true"

* DET-01. dw_pop: the medium scenario, or estimates alone, do not need the UN file
global DW_TEST_WPP "`d'/there_is_no_such_file.csv.gz"
dw_pop, source(un) year(2025) type(projection) scenario(medium)
assert _N == 3 & SCENARIO == "medium"
dw_pop, source(un) year(2023) type(estimate projection) scenario(high)
assert _N == 3 & SCENARIO == "estimate"

* DATA-01. dw_pop: the UN file is unpacked, and frozen as the same text as in R and Python
_fixture un_population_wpp.csv.gz
global DW_TEST_WPP "`r(path)'"
_fixture un_population_scenarios.csv
_dw_sha256 using "`r(path)'"
local want "`r(sha256)'"
dw_pop, source(un) year(2025) type(projection) scenario(high)
assert _N == 3 & OBS_VALUE[1] == 145600
_dw_sha256 using "`d'/_apis/un_wpp/un_population_scenarios.csv"
assert "`r(sha256)'" == "`want'" & "`want'" != ""

* DET-02. dw_pop: the second call reads the frozen copy
global DW_TEST_WPP "`d'/there_is_no_such_file.csv.gz"
dw_pop, source(un) year(2025) type(projection) scenario(low)
assert _N == 3 & OBS_VALUE[1] == 133000

* DATA-02. dw_pop: the columns have no leftover labels, and the results say what was used
dw_pop, year(2025) type(projection) age(0-4) countries(AAA)
assert "`r(source)'" == "un" & "`r(type)'" == "projection" & "`r(scenario)'" == "medium"
assert "`r(defaults)'" == "source scenario sex" & "`r(age)'" == "0-4" & r(N) == 1
assert strpos("`r(note_codes)'", "POP_OPTIONS") & strpos("`r(warning_codes)'", "POP_SOURCE_DEFAULT")
assert !strpos("`r(warning_codes)'", "POP_AGES_DIFFER")
foreach v of varlist _all {
    assert `"`: variable label `v''"' == ""
}

* ERR-01. dw_pop: a missing single age stops the call
import delimited using "`d'/_apis/csv/un_population_age_2023.csv", clear varnames(1) case(preserve) stringcols(_all)
drop if REF_AREA == "AAA" & SEX == "_T" & AGE == "Y07"
export delimited using "`d'/_apis/csv/un_population_age_2023.csv", replace
_run "`lf'" dw_pop, source(un) year(2023) age(6-11)
assert r(rc) == 198
_log_has "`lf'" "Single ages are missing for AAA in 2023, so 6-11"
assert r(found) == "1"
dw_pop, source(un) year(2023) age(8-11)
assert _N == 3

* ERR-02. dw_pop: a copy without the columns stops with 459 and names them
clear
quietly set obs 1
gen a = 1
export delimited using "`d'/_apis/un_wpp/un_population_scenarios.csv", replace
* Without its record: with it, dw_api_fetch stops first, as the file changed.
erase "`d'/_apis/un_wpp/un_population_scenarios.csv.provenance.json"
_run "`lf'" dw_pop, source(un) year(2025) type(projection) scenario(low)
assert r(rc) == 459
_log_has "`lf'" "Unexpected answer from the UN Population Division"
assert r(found) == "1"
clear
quietly set obs 1
gen a = 1
export delimited using "`d'/_apis/csv/un_population_total.csv", replace
_run "`lf'" dw_pop, source(un)
assert r(rc) == 459
_log_has "`lf'" "Unexpected answer from the UNICEF Data Warehouse"
assert r(found) == "1"

foreach g in dw_mode dw_apis_allowed dw_verbose teamsRawDataCanonical teamsRawData DW_TEST_WPP {
    global `g' ""
}
display as result "PASS: dw_pop with the UN population."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
