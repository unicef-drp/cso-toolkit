*! test_dw_use_guards.do -- dw_use's read order, options and Z: check.
*
* Mirrors r/tests/testthat/test-dw_io-mode-contract.R and
* python/tests/test_dw_io_mode_contract.py: in reviewer mode dw_use reads
* the Teams canonical copy before a stale local one, then the Z: copy, then
* the local copy with a note, and stops (r(601)) when the file is nowhere.
* In producer mode it reads the local copy, then the canonical one.
* -nofallback_canonical- turns the fallback off in both modes. Also checked:
* an invalid verify_z() (r(198)), cols(), and the non-blocking Z: check
* (match, size mismatch, missing, off, and the datasignature compare).
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_use_guards.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"

program define _mk
    * _mk <value> <obs> <file>: a dataset of <obs> rows, v = <value>.
    args value obs file
    clear
    quietly set obs `obs'
    gen id = _n
    gen v = `value'
    quietly save "`file'", replace
end

capture program drop _run
program define _run, rclass
    * _run <logfile> <command>: run <command> under a text log; r(rc), and
    * dw_use's r(resolution) and r(z_status) when it succeeds.
    gettoken lf 0 : 0
    quietly log using "`lf'", text replace name(_ug)
    capture noisily `0'
    local rc = _rc
    local res "`r(resolution)'"
    local zs "`r(z_status)'"
    quietly log close _ug
    return scalar rc = `rc'
    return local resolution "`res'"
    return local z_status "`zs'"
end

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_use_guards_`stamp'"
foreach f in "" /wrk /can /can/wrk /z /z/wrk {
    capture mkdir "`d'`f'"
}
local lf "`d'/run.log"

global teamsWrkData          "`d'/wrk"
global teamsWrkDataCanonical "`d'/can/wrk"
global teamsFolderCanonical  "`d'/can"
global teamsRawData          ""
global teamsRawDataCanonical ""
global dwZDrive              "`d'/z"
global dw_z_available        "1"

* local copy v = 99, Teams canonical v = 42, Z: copy v = 7 (same size)
_mk 99 2 "`d'/wrk/f.dta"
_mk 42 2 "`d'/can/wrk/f.dta"
_mk 7  2 "`d'/z/wrk/f.dta"

* ERR-01. an invalid verify_z() stops with the envelope
global dw_mode "producer"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(bogus)
assert r(rc) == 198
_log_has "`lf'" `"[cso_toolkit.dw_use] verify_z() must be one of"'
assert "`r(found)'" == "1"
_log_has "`lf'" "Fix:"
assert "`r(found)'" == "1"

* DET-01. producer: the local copy first, then the canonical one
global dw_mode "producer"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off)
assert r(rc) == 0 & "`r(resolution)'" == "literal"
assert v[1] == 99

erase "`d'/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off)
assert r(rc) == 0 & "`r(resolution)'" == "teams_canonical"
assert v[1] == 42

* DET-01b. -fallback_canonical- is the default, and can be given
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off) fallback_canonical
assert r(rc) == 0 & "`r(resolution)'" == "teams_canonical"

* ERR-02. -nofallback_canonical- turns the fallback off
clear
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off) nofallback_canonical
assert r(rc) == 601
assert _N == 0
_log_has "`lf'" "[cso_toolkit.dw_use] FILE_NOT_FOUND: File not found at literal path"
assert "`r(found)'" == "1"

* ERR-03. missing everywhere stops with the envelope
_run "`lf'" dw_use, filename(none.dta) path("`d'/wrk") verify_z(off)
assert r(rc) == 601
_log_has "`lf'" "Fix:"
assert "`r(found)'" == "1"

* DET-02. reviewer: Teams canonical before a stale local copy
global dw_mode "reviewer"
_mk 99 2 "`d'/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off)
assert r(rc) == 0 & "`r(resolution)'" == "teams_canonical"
assert v[1] == 42

* DET-02b. a path already under the canonical root is read as it is
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk") verify_z(off)
assert r(rc) == 0 & "`r(resolution)'" == "teams_canonical"
assert v[1] == 42

* DET-02c. no Teams copy: the Z: copy
erase "`d'/can/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off)
assert r(rc) == 0 & "`r(resolution)'" == "z_mirror"
assert v[1] == 7

* DET-02d. neither: the local copy, with a note that provenance is broken
erase "`d'/z/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off)
assert r(rc) == 0 & "`r(resolution)'" == "local_fallback"
assert v[1] == 99
_log_has "`lf'" "falling back to repo-local copy"
assert "`r(found)'" == "1"

* ERR-04. -nofallback_canonical- refuses the local copy too
clear
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off) nofallback_canonical
assert r(rc) == 601
assert _N == 0
_log_has "`lf'" "falling back to repo-local copy"
assert "`r(found)'" == "0"

* ERR-05. missing everywhere stops with the envelope
erase "`d'/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off)
assert r(rc) == 601
_log_has "`lf'" "[cso_toolkit.dw_use] FILE_NOT_FOUND: Reviewer-mode read: file f.dta not found on Teams, Z:, or in the repo."
assert "`r(found)'" == "1"
_log_has "`lf'" "Fix:"
assert "`r(found)'" == "1"

* ERR-05b. a publisher's read is not called a reviewer's
global dw_mode "publisher"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk") verify_z(off)
assert r(rc) == 601
_log_has "`lf'" "FILE_NOT_FOUND: Publisher-mode read: file f.dta not found"
assert "`r(found)'" == "1"
global dw_mode "reviewer"

* DET-03. cols() reads only the variables named
_mk 42 2 "`d'/can/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk") verify_z(off) cols(id)
assert r(rc) == 0
confirm variable id
capture confirm variable v
assert _rc != 0

* DET-04. the Z: check on a canonical read: never blocks, reports in r(z_status)
copy "`d'/can/wrk/f.dta" "`d'/z/wrk/f.dta", replace
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk")
assert r(rc) == 0 & "`r(z_status)'" == "match_size"

_mk 42 3 "`d'/z/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk")
assert r(rc) == 0 & "`r(z_status)'" == "size_mismatch"
assert v[1] == 42 & _N == 2
_log_has "`lf'" "Z: mirror size mismatch"
assert "`r(found)'" == "1"

_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk") verify_z(off)
assert r(rc) == 0 & "`r(z_status)'" == "skipped"

* DET-04b. verify_z(sha256) compares the data, not the size
_mk 7 2 "`d'/z/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk")
assert r(rc) == 0 & "`r(z_status)'" == "match_size"
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk") verify_z(sha256)
assert r(rc) == 0 & "`r(z_status)'" == "sha256_mismatch"
assert v[1] == 42
copy "`d'/can/wrk/f.dta" "`d'/z/wrk/f.dta", replace
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk") verify_z(sha256)
assert r(rc) == 0 & "`r(z_status)'" == "match_sha256"

* DET-04c. no Z: copy: reported, and the read completes
erase "`d'/z/wrk/f.dta"
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk")
assert r(rc) == 0 & "`r(z_status)'" == "z_missing"
assert v[1] == 42

* DET-05. a session without Z: reads the deposit with no word on Z:, and takes
* nothing from the Z: folder. The parity case is use_places.
global dw_z_available "0"
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk")
assert r(rc) == 0 & "`r(z_status)'" == "skipped"
_log_has "`lf'" "USE_COPIES_DIFFER"
assert "`r(found)'" == "0"
erase "`d'/can/wrk/f.dta"
_mk 7 2 "`d'/z/wrk/f.dta"
global dw_mode "reviewer"
_run "`lf'" dw_use, filename(f.dta) path("`d'/wrk")
assert r(rc) == 601

* DET-05b. with Z:, a reviewer who gives the path in the deposit gets the Z: copy
global dw_z_available "TRUE"
_run "`lf'" dw_use, filename(f.dta) path("`d'/can/wrk")
assert r(rc) == 0 & "`r(resolution)'" == "z_mirror"
assert v[1] == 7

* DET-05c. a producer's file outside the raw and the working data
capture mkdir "`d'/own"
capture mkdir "`d'/own/other"
capture mkdir "`d'/can/other"
global teamsFolder "`d'/own"
global dw_mode "producer"
_mk 5 2 "`d'/can/other/g.dta"
_run "`lf'" dw_use, filename(g.dta) path("`d'/own/other") verify_z(off)
assert r(rc) == 0 & "`r(resolution)'" == "teams_canonical"
assert v[1] == 5
_run "`lf'" dw_use, filename(g.dta) path("`d'/own/other") verify_z(off) nofallback_canonical
assert r(rc) == 601

global dw_mode ""
global teamsFolder           ""
global dw_z_available        ""
global teamsWrkData          ""
global teamsWrkDataCanonical ""
global teamsFolderCanonical  ""
global dwZDrive              ""

* DATA-01. a spelling of no number is missing in a number column, with a warning;
* in a text column it is text. The parity case is use_number_spellings.
tempname fh
file open `fh' using "`d'/n.csv", write text replace
foreach line in "id,n,s,near" "1,1.5,a,1" "2,NaN,NaN,nAn" "3, #N/A ,b,3" "4,  ,c,4" {
    file write `fh' "`line'" _n
}
file close `fh'
_run "`lf'" dw_use, filename(n.csv) path("`d'")
assert r(rc) == 0
_log_has "`lf'" "USE_CELLS_AS_MISSING: 2 cell(s) read as missing"
assert r(found) == "1"
confirm numeric variable n
assert n[1] == 1.5 & missing(n[2]) & missing(n[3]) & missing(n[4])
assert s[2] == "NaN" & near[2] == "nAn"

* DATA-02. an Excel column with a text cell is text, and its other cells are
* written as in R and Python. The parity case is use_excel_codes.
dw_use, filename(excel_codes.xlsx) path("`repo'/conformance/fixtures")
assert code[1] == "01" & code[3] == "010"
assert mixed[1] == "1" & mixed[3] == "0.5" & mixed[4] == "100000"
assert with_date[1] == "43832" & with_date[2] == "n/a" & with_date[4] == "1.5"
assert with_flag[1] == "TRUE" & with_flag[2] == "yes" & with_flag[3] == "FALSE"
confirm numeric variable number number_blank error

* DATA-03. how a number of a text column is written
local nums ".5 -.25 0 100000 1e20 1e-7 .0001 .000015 1234567.891"
local want "0.5 -0.25 0 100000 1e+20 1e-07 0.0001 1.5e-05 1234567.891"
quietly putexcel set "`d'/nums.xlsx", replace
quietly putexcel A1 = "v" A2 = "text"
forvalues i = 1/9 {
    quietly putexcel A`=`i' + 2' = `: word `i' of `nums''
}
dw_use, filename(nums.xlsx) path("`d'")
forvalues i = 1/9 {
    assert v[`i' + 1] == "`: word `i' of `want''"
}
display as result "PASS: dw_use reads in the documented order, honours nofallback_canonical, and reports the Z: check."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
