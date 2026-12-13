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

* 0. Every help file has an Examples section that shows at least one call.
local helps : dir "`repo'/stata/src" files "*.sthlp"
foreach h of local helps {
    local t = fileread("`repo'/stata/src/`h'")
    if strpos(`"`t'"', "{title:Examples}") == 0 | strpos(`"`t'"', "{cmd:. ") == 0 {
        display as error "`h' has no Examples section with a call"
        exit 9
    }
}

* dw_collaboration
dw_collaboration, root("`d'")
assert "`r(model)'" == "single-producer"

* dw_mkdir
dw_mkdir, parent("$teamsRawData") newfolders("ws/output/final")
return list
local created `"`r(folder)'"'
mata: st_local("ok", strofreal(direxists("`d'/raw/ws/output/final")))
assert `ok' == 1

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

* dw_load_config: the test-fixture form
tempname fh
file open `fh' using "`d'/tmp/dw_test_config.yml", write text replace
file write `fh' "dw_mode: producer" _n
file close `fh'
dw_load_config , filepath("`d'/tmp/dw_test_config.yml")
assert "$dw_mode" == "producer"

* dw_map_drive: a dryrun of the explicit form (the other calls map a drive)
if "`c(os)'" == "Windows" {
    * explicit letter and share, so no user config is read
    dw_map_drive , letter(Y:) unc(\\host\share) dryrun force
    assert "`r(status)'" == "dryrun"
}

* dw_require_no_api: passes in a producer session
global dw_mode "producer"
dw_require_no_api , context("ed/06_pull_uis")
local cache_path "`d'/raw/_apis/uis/missing.csv"
local sector "ed"
capture confirm file "`cache_path'"
if _rc != 0 {
    dw_require_no_api , context("`sector'/live_fetch")
    // ... live API call goes here ...
}

* ... and stops a reviewer session with r(459)
global dw_mode "reviewer"
capture dw_require_no_api , context("ed/06_pull_uis")
assert _rc == 459
global dw_mode "producer"

* dw_save: the same data as CSV, replacing an earlier run's file
use "$teamsWrkData/ws/dw_ws_water.dta", clear
dw_save, filename(dw_ws_water.csv) path("$teamsWrkData/ws") idvars(REF_AREA INDICATOR TIME_PERIOD) overwrite
dw_save, filename(dw_ws_water.csv) path("$teamsWrkData/ws") idvars(REF_AREA INDICATOR TIME_PERIOD) overwrite
assert "`r(format)'" == "csv"

* dw_verbosity
dw_verbosity, noverbose
assert r(verbose) == 0
dw_verbosity, debug
assert r(verbose) == 1 & r(debug) == 1
dw_verbosity, verbose nodebug
assert r(verbose) == 1 & r(debug) == 0

* dw_toolkit_version
dw_toolkit_version
display "made with cso-toolkit `r(version)'"
assert "`r(version)'" != ""

* dw_root
dw_root wrk
display "`r(root)'"
assert "`r(root)'" == "$teamsWrkData"
dw_root raw
assert "`r(root)'" == "$teamsRawData"

* dw_resolve_path
dw_resolve_path, name(dw_ed_edu.csv) sector(ed) kind(wrk)
assert "`r(path)'" == "$teamsWrkData/ed/dw_ed_edu.csv"
dw_resolve_path, name(uis.csv) sector(ed) vintage(2026-05) kind(raw)
assert "`r(path)'" == "$teamsRawData/ed/2026-05/uis.csv"
dw_resolve_path, path(ed/dw_ed_edu.csv)
display "`r(path)'"

* dw_is_canonical
dw_is_canonical "$teamsWrkDataCanonical/ed/dw_ed_edu.csv"
if r(canonical) == 1 display "in the deposit"
assert r(canonical) == 1
dw_is_canonical "`c(tmpdir)'/x.csv"
assert r(canonical) == 0

* dw_isid
clear
set obs 2
gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")
dw_isid REF_AREA
capture dw_isid REF_AREA TIME_PERIOD, where("ed/dw_ed_edu.csv")
assert _rc == 111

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

display as result "PASS: the help-file examples run."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
