*! test_shared_places.do -- where a file's place is below another root, and when two records are the same record.
*
* _dw_swap_root, _dw_places and _dw_same_record, the internal commands that
* dw_use, dw_verify_z, dw_stage, dw_download_raw and dw_fetch_inputs share.
* The parity case shared_places checks the same rule across languages.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_shared_places.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
global dw_mode ""
global dw_verbose "0"
global dw_debug ""
foreach g in teamsFolderCanonical dwZDrive dw_z_available teamsRawData teamsWrkData ///
    teamsFolder teamsRawDataCanonical teamsWrkDataCanonical {
    global `g' ""
}
local win = c(os) == "Windows"
local C = cond(`win', "C:", "")

*------------------------------------------------------------------
* PATH-01. a path is inside a folder only when whole folder names match
*------------------------------------------------------------------
local root "`C'/none such/DW (1)+2"
_dw_swap_root "`root'/a/b c.csv" "`root'" "`C'/none such/z"
assert r(under) == 1 & r(same_root) == 0
assert "`r(rel)'" == "a/b c.csv" & "`r(path)'" == "`C'/none such/z/a/b c.csv"
_dw_swap_root "`root'" "`root'/" "`C'/none such/z/"
assert r(under) == 1 & "`r(rel)'" == "" & "`r(path)'" == "`C'/none such/z"
_dw_swap_root "`root'-old/a.csv" "`root'" "`C'/none such/z"
assert r(under) == 0 & "`r(rel)'" == "" & "`r(path)'" == ""
_dw_swap_root "`C'/none such" "`root'" "`C'/none such/z"
assert r(under) == 0
_dw_swap_root "`root'/a.csv" "`root'"
assert r(under) == 1 & "`r(rel)'" == "a.csv" & "`r(path)'" == ""
_dw_swap_root "`root'/a.csv" "" "`C'/none such/z"
assert r(under) == 0 & "`r(path)'" == ""
_dw_swap_root "`root'/a.csv" "`root'" "`root'/"
assert r(same_root) == 1 & "`r(path)'" == "`root'/a.csv"

*------------------------------------------------------------------
* PATH-02. the root of a drive, a network share, and letter case
*------------------------------------------------------------------
_dw_swap_root "Z:/a/b.csv" "Z:/" "//srv/share/"
assert "`r(rel)'" == "a/b.csv" & "`r(path)'" == "//srv/share/a/b.csv"
_dw_swap_root "Z:/a/b.csv" "Z:"
assert "`r(rel)'" == "a/b.csv"
_dw_swap_root "`root'/x/b.csv" "`root'" "Z:/"
assert "`r(path)'" == "Z:/x/b.csv"
_dw_swap_root "`C'/None SUCH/X/b.csv" "`C'/none such"
if `win' assert "`r(rel)'" == "X/b.csv"
else assert r(under) == 0

*------------------------------------------------------------------
* PATH-03. _dw_places: the deposit and Z:, from the sandbox and from the deposit
*------------------------------------------------------------------
global teamsWrkData "`C'/none such/box/wrk"
global teamsRawData "`C'/none such/box/raw"
global teamsFolderCanonical "`root'"
global teamsWrkDataCanonical "`root'/01 wrk"
global teamsRawDataCanonical "`root'/01 raw"
global dwZDrive "Z:/dw"
foreach on in 1 TRUE yes {
    global dw_z_available "`on'"
    _dw_places "$teamsRawData/a/x.csv"
    assert "`r(teams)'" == "`root'/01 raw/a/x.csv" & "`r(z)'" == "Z:/dw/01 raw/a/x.csv"
}
_dw_places "$teamsWrkDataCanonical/x.csv"
assert "`r(teams)'" == "" & "`r(z)'" == "Z:/dw/01 wrk/x.csv"
_dw_places "$teamsWrkData-old/x.csv"
assert "`r(teams)'" == "" & "`r(z)'" == ""
foreach off in "" 0 FALSE {
    global dw_z_available "`off'"
    _dw_places "$teamsWrkData/x.csv"
    assert "`r(teams)'" == "`root'/01 wrk/x.csv" & "`r(z)'" == ""
}
* A producer whose sandbox is the deposit: there is only the Z: copy.
global dw_z_available "1"
global teamsWrkData "$teamsWrkDataCanonical"
_dw_places "$teamsWrkData/x.csv"
assert "`r(teams)'" == "" & "`r(z)'" == "Z:/dw/01 wrk/x.csv"
foreach g in teamsFolderCanonical dwZDrive dw_z_available teamsRawData teamsWrkData ///
    teamsRawDataCanonical teamsWrkDataCanonical {
    global `g' ""
}

*------------------------------------------------------------------
* META-01. two records are the same but for the mark of a copy to Z:
*------------------------------------------------------------------
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso_places_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
mkdir "`d'"
capture program drop _rec
program define _rec
    * _rec <file> <text with ' for ">
    args f t
    mata: st_local("t", subinstr(st_local("t"), "'", char(34)))
    tempname fh
    file open `fh' using `"`f'"', write text replace
    file write `fh' `"`macval(t)'"' _n
    file close `fh'
end
local A "`d'/a.csv.provenance.json"
local B "`d'/b.csv.provenance.json"
_rec "`A'" "{'user': 'p', 'metadata': {'n': [1, 2], 'note': null}}"
_rec "`B'" "{'metadata': {'note': null, 'n': [1, 2]}, 'user': 'p', 'z_copy': {'by': 'r', 'n': [1]}}"
_dw_same_record "`A'" "`B'"
assert r(same) == 1
_dw_same_record "`B'" "`A'"
assert r(same) == 1
_rec "`d'/c.csv.provenance.json" "{'user': 'p', 'metadata': {'n': [1, 2], 'note': null}, 'z_copy': {'by': 's'}}"
_dw_same_record "`d'/c.csv.provenance.json" "`B'"
assert r(same) == 1
* Something else differs; no mark in either; not readable; not an object.
local n 0
foreach t in "{'user': 'q', 'metadata': {'n': [1, 2], 'note': null}, 'z_copy': {}}" ///
    "{'user': 'p', 'metadata': {'n': [2, 1], 'note': null}, 'z_copy': {}}" ///
    "{'user': 'p', 'metadata': {'n': [1, 2], 'note': null, 'z_copy': 1}, 'z_copy': {}}" ///
    "{'user': 'p', 'metadata': {'n': [1, 2]}, 'z_copy': {}}" ///
    "{'metadata': {'n': [1, 2], 'note': null}, 'user': 'p'}" "not json" "[1]" {
    local ++n
    _rec "`B'" "`t'"
    _dw_same_record "`A'" "`B'"
    assert r(same) == 0
}
assert `n' == 7
* Not records by their name, and a file that is not there.
_rec "`d'/x.json" "{'a': 1}"
_rec "`d'/y.json" "{'a': 1, 'z_copy': {}}"
_dw_same_record "`d'/x.json" "`d'/y.json"
assert r(same) == 0
_dw_same_record "`A'" "`d'/none.csv.provenance.json"
assert r(same) == 0

display as result "PASS: _dw_swap_root, _dw_places and _dw_same_record."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
