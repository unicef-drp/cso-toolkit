*! test_use_cases.do -- the Stata use cases in examples/ give the agreed results.
*
* Each folder examples/<letter>-<name>/ holds one task done end to end with
* the toolkit, in R, Python and, where the functions exist, Stata
* (stata.do), with the result every version must give (expected.csv: two
* columns, step and value). Stata has use cases A, C, E, H and I; it reports the
* steps its commands cover, and each must match expected.csv. H needs Stata
* 17 or later (the download commands use Java): Stata 16 does not run it.
* QA plan,
* section 7. Mirrors: python/tests/test_use_cases.py,
* r/tests/testthat/test-use_cases.R.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_use_cases.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_use_cases_`stamp'"
mkdir "`d'"

* DOC-01. each use case in examples/ that has a stata.do runs, and every step it reports has the value of expected.csv
local cases : dir "`repo'/examples" dirs "*"
local ran 0
foreach case of local cases {
    capture confirm file "`repo'/examples/`case'/stata.do"
    if _rc continue

    * The script ends with -clear all-; the names it needs come back each time.
    global cso_example_result "`d'/`case'.csv"
    do "`repo'/examples/`case'/stata.do"
    global cso_example_result ""
    * A use case that needs Stata 17 leaves no result in Stata 16.
    capture confirm file "`d'/`case'.csv"
    if _rc & c(stata_version) < 17 & "`case'" == "h-download-source-files" continue

    import delimited using "`d'/`case'.csv", varnames(1) case(preserve) stringcols(_all) clear
    assert _N > 0
    rename value got
    save "`d'/`case'_got.dta", replace
    import delimited using "`repo'/examples/`case'/expected.csv", varnames(1) case(preserve) ///
        stringcols(_all) bindquote(strict) clear
    merge 1:1 step using "`d'/`case'_got.dta", keep(match using)
    * every step the script reports is one of the expected steps ...
    assert _merge == 3
    * ... with the same value
    list step value got if value != got
    assert value == got
    display as result "PASS: use case `case' (" _N " steps)"
    local ++ran
}
assert `ran' == cond(c(stata_version) < 17, 4, 5)

display as result "PASS: the Stata use cases give the expected results."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
