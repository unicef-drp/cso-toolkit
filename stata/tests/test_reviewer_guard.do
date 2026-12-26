*! test_reviewer_guard.do -- dw_save refuses reviewer writes to the deposit.
*
* Mirrors r/tests/testthat/test-dw_io-mode-contract.R and
* test-dw-is-canonical.R: in reviewer mode dw_save refuses (r(459), no file
* written) a path under any canonical root -- $teamsWrkDataCanonical,
* $teamsRawDataCanonical, $teamsFolderCanonical, the Z: copy ($dwZDrive) --
* or in the OneDrive-synced Teams library (.../UNICEF/<team> - Documents/
* 060.DW-MASTER/...). Backslashes and a trailing slash do not matter, nor
* (on Windows) letter case. A sibling folder whose name only starts with a
* root's name is not under it, and -allow_canonical_write- lets a write
* through.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_reviewer_guard.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
global dw_mode ""

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_reviewer_guard_`stamp'"
capture mkdir "`d'"
local od "`d'/UNICEF/Some Team - Documents/060.DW-MASTER"
foreach f in can_wrk can_wrk/sub can_wrk-canary can_raw teams teams/x z z/y sandbox ///
        UNICEF "UNICEF/Some Team - Documents" "`od'" "`od'/wrk" {
    if substr(`"`f'"', 1, 1) == "/" | substr(`"`f'"', 2, 1) == ":" capture mkdir `"`f'"'
    else capture mkdir `"`d'/`f'"'
}

global teamsWrkDataCanonical "`d'/can_wrk"
global teamsRawDataCanonical "`d'/can_raw/"
global teamsFolderCanonical  "`d'/teams"
global dwZDrive              "`d'/z"

program define _data
    clear
    set obs 2
    gen id = _n
end

* _expect <0|459> <folder> [extra options]: dw_save into <folder> gives that rc,
* and writes the file only when it succeeds.
program define _expect
    gettoken want 0 : 0
    gettoken folder opts : 0
    _data
    capture erase "`folder'/g.dta"
    capture noisily dw_save, filename(g) path("`folder'") idvars(id) nosidecar `opts'
    local rc = _rc
    capture confirm file "`folder'/g.dta"
    local wrote = _rc == 0
    di as txt "  rc=`rc' wrote=`wrote'  `folder' `opts'"
    assert `rc' == `want'
    assert `wrote' == (`want' == 0)
    capture erase "`folder'/g.dta"
end

global dw_mode "reviewer"

* ERR-01. every canonical root, and a folder below it
_expect 459 "`d'/can_wrk"
_expect 459 "`d'/can_wrk/sub"
_expect 459 "`d'/can_raw"
_expect 459 "`d'/teams/x"
_expect 459 "`d'/z/y"

* ERR-02. backslashes in the path, or a trailing slash, change nothing
_expect 459 `"`=subinstr("`d'/can_wrk/sub", "/", "\", .)'"'
_expect 459 "`d'/can_wrk/sub/"

* ERR-03. letter case does not matter on Windows, where paths ignore it
if "`c(os)'" == "Windows" _expect 459 `"`=upper("`d'/can_wrk/sub")'"'

* ERR-04. the OneDrive-synced Teams library
_expect 459 "`od'/wrk"

* ERR-04b. "." and ".." are resolved before comparing (Copilot, #287)
_expect 459 "`d'/sandbox/../can_wrk/sub"
_expect 459 "`d'/can_wrk/./sub"
_expect 0 "`d'/can_wrk/../sandbox"

* ERR-04c. a relative root and a relative path are both read from the working
*     folder (Copilot, #287)
local here = c(pwd)
quietly cd "`d'"
global teamsWrkDataCanonical "can_wrk"
_expect 459 "can_wrk/sub"
_expect 459 "`d'/can_wrk/sub"
_expect 0 "sandbox"
global teamsWrkDataCanonical "`d'/can_wrk"
quietly cd "`here'"

* EDGE-01. a sibling whose name starts with a root's name is not under it
_expect 0 "`d'/can_wrk-canary"

* DET-01. the sandbox is writable, and allow_canonical_write lets a write through
_expect 0 "`d'/sandbox"
_expect 0 "`d'/can_wrk/sub" allow_canonical_write

* DET-02. outside reviewer mode the guard does not apply
global dw_mode ""
_expect 0 "`d'/can_wrk/sub"

global teamsWrkDataCanonical ""
global teamsRawDataCanonical ""
global teamsFolderCanonical  ""
global dwZDrive              ""
display as result "PASS: dw_save reviewer guard covers every canonical root, OneDrive, backslashes and siblings."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
