*! test_dw_warnings.do -- warnings with a code (#602): what is shown, returned and kept.
*
* The parity case warning_codes checks the fields and the levels across
* languages, and conformance/tests/test_warning_codes.py the tables;
* test_dw_run.do checks a run's file and summary.
* Mirror: r/tests/testthat/test-dw_warnings.R.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_warnings.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug CSO_USER_ID CSO_RUN_DIR teamsRawData teamsRawDataCanonical dw_apis_allowed {
    global `g' ""
}
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso_warn_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
foreach f in "" /_apis /_apis/csv {
    mkdir "`d'`f'"
}
tempname fh
file open `fh' using "`d'/_apis/csv/bare.csv", write text
file write `fh' "a" _n "1" _n
file close `fh'
global teamsRawData "`d'"
global teamsRawDataCanonical "`d'"
quietly dw_warnings, clear

*------------------------------------------------------------------
* DET-01. a copy with no record is read; the command returns the warning, and dw_warnings returns it again
*------------------------------------------------------------------
global dw_mode "reviewer"
dw_api_fetch csv, fetchkey(bare)
assert _N == 1 & "`r(status)'" == "cache"
assert r(n_warnings) == 1 & r(n_notes) == 0 & "`r(warning_codes)'" == "FETCH_NO_RECORD"
assert "`r(warning1_function)'" == "dw_api_fetch" & "`r(warning1_mode)'" == "reviewer" & "`r(warning1_fetched_by)'" == ""
assert ustrregexm("`r(warning1_at)'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")
dw_api_fetch csv, fetchkey(bare)
assert r(n_warnings) == 1
dw_warnings
assert r(n_warnings) == 2 & "`r(warning2_code)'" == "FETCH_NO_RECORD"

*------------------------------------------------------------------
* DET-02. a note is counted apart; from() leaves out the first; clear forgets all
*------------------------------------------------------------------
global dw_mode "producer"
_dw_warn FETCH_NEW, fn(f) message("New.") why("w") fix("x")
dw_warnings, from(2)
assert r(n_warnings) == 0 & r(n_notes) == 1 & "`r(note1_message)'" == "New." & "`r(note1_path)'" == ""
dw_warnings, clear
assert r(n_warnings) == 2 & r(n_notes) == 1
dw_warnings
assert r(n_warnings) == 0 & r(n_notes) == 0 & "`r(warning_codes)'" == ""

*------------------------------------------------------------------
* DET-03. shown whatever $dw_verbose is
*------------------------------------------------------------------
global dw_verbose 0
capture log close _w
quietly log using "`d'/w.log", text name(_w)
dw_api_fetch csv, fetchkey(bare)
quietly log close _w
mata: st_local("n", strofreal(strpos(invtokens(cat("`d'/w.log")'), "] FETCH_NO_RECORD: ") > 0))
assert `n'
global dw_verbose ""

*------------------------------------------------------------------
* DET-04. a command returns what it raised itself, beside its own results
*------------------------------------------------------------------
quietly dw_warnings, clear
_dw_warn FETCH_NEW, fn(f) message("Before.") why("w") fix("x")
clear
input str1 k byte v
"x" 1
"x" 2
end
quietly dw_save, filename(left.csv) path("`d'") idvars(k v)
assert r(n_warnings) == 0 & r(n_notes) == 0 & r(n_rows) == 2
quietly keep in 1
quietly dw_save, filename(right.csv) path("`d'") idvars(k)
quietly dw_use, filename("`d'/left.csv")
assert "`r(warning_codes)'" == "" & r(n_rows) == 2
rename v w
quietly dw_merge 1:1 k using "`d'/right.csv"
assert "`r(warning_codes)'" == "MERGE_HOW_DIFFERS" & "`r(warnings)'" == "left" & r(N) == 2
assert "`r(warning1_function)'" == "dw_merge" & r(n_notes) == 0

*------------------------------------------------------------------
* ERR-01. a code that is not in the list stops (198)
*------------------------------------------------------------------
capture noisily _dw_warn NOT_A_CODE, fn(f) message("m") why("w") fix("x")
assert _rc == 198

*------------------------------------------------------------------
* EDGE-01. quotes and a backslash in the text reach the run's file as JSON
*------------------------------------------------------------------
mkdir "`d'/run"
global CSO_RUN_DIR "`d'/run"
_dw_warn FETCH_NEW, fn(f) message(`"A "quoted" word."') why("w") fix("x\y")
global CSO_RUN_DIR ""
mata: st_local("line", cat("`d'/run/warnings.jsonl")[1])
assert strpos(`"`macval(line)'"', `""message":"A \"quoted\" word.""') > 0
assert strpos(`"`macval(line)'"', `""fix":"x\\y""') > 0 & strpos(`"`macval(line)'"', `""path":null"') > 0

*------------------------------------------------------------------
* ERR-02. a stop ends with the number it had, is kept, and is not kept
* when a command deals with it itself ($DW_WARN_OFF)
*------------------------------------------------------------------
quietly dw_warnings, clear
capture noisily dw_use, filename("`d'/none.csv")
assert _rc == 601
dw_warnings
assert r(n_stops) == 1 & "`r(stop_codes)'" == "FILE_NOT_FOUND" & "`r(stop1_function)'" == "dw_use"
quietly dw_warnings, clear
global DW_WARN_OFF 1
capture noisily dw_use, filename("`d'/none.csv")
assert _rc == 601
global DW_WARN_OFF ""
dw_warnings
assert r(n_stops) == 0

*------------------------------------------------------------------
* EDGE-02. no credential of an address is kept
*------------------------------------------------------------------
local item = "?a=1&to" + "ken=zz&design=2#x"
_dw_warn FETCH_NEW, fn(f) message("From https://h.org/x`item' now.") why("w") fix("x")
assert `"$DW_WARN1_message"' == "From https://h.org/x?a=1&to" + "ken=<redacted>&design=2#x now."

quietly dw_warnings, clear
display as result "PASS: warnings with a code."
global cert_suite_done 1
