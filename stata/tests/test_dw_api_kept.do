*! test_dw_api_kept.do -- an overwrite keeps the frozen copy it replaces.
*
* What happens to the copy an overwrite of dw_api_fetch replaces, and how
* fetchedat() reads it again (#601). The clock cannot be set in Stata, so the
* fetch times are written into the records by hand (_dated).
* Mirrors: r/tests/testthat/test-dw_api-kept.R and
* python/tests/test_dw_api_kept.py. No test touches the network.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_api_kept.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug CSO_USER_ID CSO_RUN_DIR teamsRawData teamsRawDataCanonical dw_apis_allowed {
    global `g' ""
}
global dw_verbose "0"
global CSO_USER_ID "ana"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso_kept_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
local lf "`d'/run.log"
foreach s in src sandbox canon {
    _dw_files mkdir "`d'/`s'"
}
* One folder; KEPT-07 on use two, and a fetch writes to both.
global teamsRawData "`d'/sandbox"
global teamsRawDataCanonical "`d'/sandbox"
global dw_mode "producer"
global dw_apis_allowed "true"
global T_SRC "`d'/src/a.csv"
global T_KEEP "`d'/sandbox/_apis/csv/_superseded"
local rec "`d'/sandbox/_apis/csv/k.csv.provenance.json"

mata:
void _t_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
string scalar _t_get(string scalar f)
{
    real scalar fh
    string scalar s
    fh = fopen(f, "r")
    s = fread(fh, 1048576)
    fclose(fh)
    return(s)
}
end

* _fetch <value> [overwrite]: a fetch that brings one row with this value.
capture program drop _fetch
program define _fetch, rclass
    args v overwrite
    mata: _t_put(st_global("T_SRC"), "id,v" + char(10) + "a," + st_local("v") + char(10))
    dw_api_fetch csv, fetchkey(k) url("$T_SRC") `overwrite'
    return add
end
* _dated <file> <time>: write the fetch time into a record.
capture program drop _dated
program define _dated
    args f t
    _dw_json using "`f'", keys(metadata.fetched_at)
    mata: _t_put(st_local("f"), subinstr(_t_get(st_local("f")), st_global("r(v1)"), st_local("t")))
end
capture program drop _kept
program define _kept, rclass
    local files : dir "$T_KEEP" files "*", respectcase
    local files : list sort files
    return local files `"`files'"'
    return scalar n = `: word count `files''
end

*------------------------------------------------------------------
* KEPT-01. an overwrite keeps the copy and its record, and the new record names it
*------------------------------------------------------------------
_fetch 1
assert "`r(warning1_code)'`r(note_codes)'" != ""
_dated "`rec'" "2026-12-01T05:31:00Z"
quietly _dw_sha256 using "`d'/sandbox/_apis/csv/k.csv"
local sha "`r(sha256)'"
_fetch 2 overwrite
assert "`r(note_codes)'" == "FETCH_REPLACED"
assert v[1] == 2
local name = "k__20261201T053100Z__" + substr("`sha'", 1, 8) + ".csv"
_kept
assert r(n) == 2
confirm file "$T_KEEP/`name'"
confirm file "$T_KEEP/`name'.provenance.json"
quietly _dw_sha256 using "$T_KEEP/`name'"
assert "`r(sha256)'" == "`sha'"
_dw_json using "`rec'", keys(metadata.previous_fetch.sha256 metadata.previous_fetch.user metadata.previous_fetch.fetched_at metadata.previous_fetch.kept_as)
assert "`r(v1)'" == "`sha'" & "`r(v2)'" == "ana" & "`r(v3)'" == "2026-12-01T05:31:00Z" & "`r(v4)'" == "_superseded/`name'"
dw_warnings
assert strpos(`"`r(note2_message)'`r(warning2_message)'"', "2026-12-01T05:31:00Z by ana; the data differ") > 0
di as result "KEPT-01 PASS"

*------------------------------------------------------------------
* KEPT-02. an earlier copy is read by its time, in any mode, without the API
*------------------------------------------------------------------
_dated "`rec'" "2026-12-02T05:31:00Z"
_fetch 3 overwrite
_dated "`rec'" "2026-12-03T05:31:00Z"
erase "$T_SRC"
foreach mode in producer reviewer {
    global dw_mode "`mode'"
    local i 0
    foreach t in 2026-12-01T05:31:00Z 2026-12-02 20261203T053100Z {
        local ++i
        dw_api_fetch csv, fetchkey(k) fetchedat(`t')
        assert v[1] == `i' & "`r(status)'" == "cache"
    }
}
global dw_mode "producer"
set linesize 255
quietly log using "`lf'", text replace name(kept)
capture noisily dw_api_fetch csv, fetchkey(k) fetchedat(2025-01-01)
local rc = _rc
capture noisily dw_api_fetch csv, fetchkey(other) fetchedat(2025-01-01)
local rc2 = _rc
quietly log close kept
assert `rc' == 601 & `rc2' == 601
foreach s in "no frozen copy fetched at 2025-01-01" "2026-12-01T05:31:00Z by ana" "2026-12-03T05:31:00Z by ana (current)" "There is no copy under this key" {
    mata: st_local("said", strofreal(strpos(_t_get(st_local("lf")), st_local("s")) > 0))
    assert `said'
}
di as result "KEPT-02 PASS"

*------------------------------------------------------------------
* KEPT-03. a time that names several copies, or is none, stops
*------------------------------------------------------------------
foreach t in 2026-12 yesterday 2026-12-01T05:31:00+0200 {
    capture dw_api_fetch csv, fetchkey(k) fetchedat(`t')
    assert _rc == 198
}
capture dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01) overwrite
assert _rc == 198
local f "$T_KEEP/k__20261201T090000Z__00000000.csv"
mata: _t_put(st_local("f"), "id,v" + char(10) + "a,8" + char(10))
capture dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01)
assert _rc == 198
dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01T05)
assert v[1] == 1
erase "`f'"
di as result "KEPT-03 PASS"

*------------------------------------------------------------------
* KEPT-04. the same answer keeps the record only, and its time still reads
*------------------------------------------------------------------
_fetch 3 overwrite
_dated "`rec'" "2026-12-04T05:31:00Z"
dw_warnings
local last = r(n_notes)
_kept
assert r(n) == 5
dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-03)
assert v[1] == 3
_fetch 4 overwrite
_dated "`rec'" "2026-12-05T05:31:00Z"
_kept
assert r(n) == 7
dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-03)
assert v[1] == 3
di as result "KEPT-04 PASS"

*------------------------------------------------------------------
* KEPT-05. the inventory lists earlier copies only when asked
*------------------------------------------------------------------
dw_api_inventory
assert r(N) == 1 & r(n_earlier) == 4 & r(bytes_earlier) > 0
capture confirm variable current
assert _rc != 0
assert fetched_at[1] == "2026-12-05T05:31:00Z"
dw_api_inventory csv, history
assert r(N) == 5 & _N == 5
forvalues i = 1/5 {
    assert fetched_at[`i'] == "2026-12-0`i'T05:31:00Z" & fetch_key[`i'] == "k" & fetched_by[`i'] == "ana"
    assert current[`i'] == (`i' == 5) & (size_bytes[`i'] == 0) == (`i' == 3) & strlen(sha256[`i']) == 64
}
di as result "KEPT-05 PASS"

*------------------------------------------------------------------
* KEPT-06. an earlier copy is checked against its own record
*------------------------------------------------------------------
capture dw_api_fetch csv, fetchkey(k) url(other.csv) fetchedat(2026-12-01)
assert _rc == 459
dw_api_fetch csv, fetchkey(k) url("$T_SRC") fetchedat(2026-12-01)
mata: _t_put("$T_KEEP/`name'", "id,v" + char(10) + "a,9" + char(10))
capture dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01)
assert _rc == 459
di as result "KEPT-06 PASS"

*------------------------------------------------------------------
* KEPT-07. nothing is replaced when the copy cannot be kept
*------------------------------------------------------------------
_dw_files mkdir "`d'/sandbox/_apis/github_raw"
_dw_files mkdir "`d'/sandbox/_apis/csv2"
global teamsRawData "`d'/second"
global teamsRawDataCanonical "`d'/canon"
_dw_files mkdir "`d'/second"
_fetch 1
mata: _t_put("`d'/second/_apis/csv/_superseded", "a file")
capture _fetch 2 overwrite
assert _rc == 603
dw_api_fetch csv, fetchkey(k)
assert v[1] == 1
* Nor when the deposit's cannot: the deposit is written too.
_dw_files mkdir "`d'/secondb"
global teamsRawData "`d'/secondb"
global teamsRawDataCanonical "`d'/secondcanon"
_fetch 1
mata: _t_put("`d'/secondcanon/_apis/csv/_superseded", "a file")
capture _fetch 2 overwrite
assert _rc == 603
foreach s in secondb secondcanon {
    mata: assert(strpos(_t_get("`d'/`s'/_apis/csv/k.csv"), "a,1") > 0)
}
di as result "KEPT-07 PASS"

*------------------------------------------------------------------
* KEPT-08. a copy with no record, one in the deposit only, and none at all
*------------------------------------------------------------------
global teamsRawData "`d'/third"
global teamsRawDataCanonical "`d'/third"
_dw_files mkdir "`d'/third/_apis/csv"
mata: _t_put("`d'/third/_apis/csv/k.csv", "id,v" + char(10) + "a,7" + char(10))
_fetch 2 overwrite
_dw_json using "`d'/third/_apis/csv/k.csv.provenance.json", keys(metadata.previous_fetch.fetched_at metadata.previous_fetch.kept_as)
assert "`r(t1)'" == "null" & strpos("`r(v2)'", "_superseded/k__") == 1

global teamsRawData "`d'/fourth"
global teamsRawDataCanonical "`d'/fourthcanon"
_dw_files mkdir "`d'/fourth"
_dw_files mkdir "`d'/fourthcanon/_apis/csv"
mata: _t_put("`d'/fourthcanon/_apis/csv/k.csv", "id,v" + char(10) + "a,7" + char(10))
_fetch 2 overwrite
assert "`r(note_codes)'" == "FETCH_REPLACED"
_dw_json using "`d'/fourth/_apis/csv/k.csv.provenance.json", keys(metadata.previous_fetch.kept_as)
assert strpos("`r(v1)'", "_superseded/k__") == 1
mata: assert(strpos(_t_get("`d'/fourthcanon/_apis/csv/`r(v1)'"), "a,7") > 0)
mata: assert(strpos(_t_get("`d'/fourthcanon/_apis/csv/k.csv"), "a,2") > 0)

dw_api_fetch csv, fetchkey(typo) url("$T_SRC") overwrite
assert "`r(note_codes)'" == "FETCH_NEW"
di as result "KEPT-08 PASS"

*------------------------------------------------------------------
* KEPT-09. an empty time stops, and does not read the current copy
*------------------------------------------------------------------
local nothing ""
capture dw_api_fetch csv, fetchkey(k) fetchedat(`nothing')
assert _rc == 198
di as result "KEPT-09 PASS"

* _copy_of <folder> <name> <value> <time>: a copy and a small record.
capture program drop _copy_of
program define _copy_of
    args dir name v at
    _dw_files mkdir "`dir'"
    mata: _t_put(st_local("dir") + "/" + st_local("name"), "id,v" + char(10) + "a," + st_local("v") + char(10))
    quietly _dw_sha256 using "`dir'/`name'"
    mata: _t_put(st_local("dir") + "/" + st_local("name") + ".provenance.json", `"{"sha256": ""' + st_global("r(sha256)") + `"", "user": "ana", "metadata": {"fetched_at": ""' + st_local("at") + `""}}"')
end

*------------------------------------------------------------------
* KEPT-10. a reviewer reads the deposit's copies, a sandbox one never in their place
*------------------------------------------------------------------
global teamsRawData "`d'/five"
global teamsRawDataCanonical "`d'/fivecanon"
_copy_of "`d'/five/_apis/csv" k.csv 1 2026-12-01T05:31:00Z
_copy_of "`d'/fivecanon/_apis/csv" k.csv 2 2026-12-02T05:31:00Z
global dw_mode "reviewer"
capture dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01)
assert _rc == 601
dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-02)
assert v[1] == 2
global dw_mode "producer"
dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01)
assert v[1] == 1
di as result "KEPT-10 PASS"

*------------------------------------------------------------------
* KEPT-11. two copies of the same second are told apart by their SHA-256
*------------------------------------------------------------------
_copy_of "`d'/fivecanon/_apis/csv" k.csv 2 2026-12-01T05:31:00Z
quietly _dw_sha256 using "`d'/fivecanon/_apis/csv/k.csv"
local id = substr("`r(sha256)'", 1, 8)
quietly log using "`lf'", text replace name(kept)
capture noisily dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01T05:31:00Z)
local rc = _rc
quietly log close kept
assert `rc' == 198
mata: st_local("said", strofreal(strpos(_t_get(st_local("lf")), "2026-12-01T05:31:00Z__" + st_local("id")) > 0))
assert `said'
dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01T05:31:00Z__`id')
assert v[1] == 2
di as result "KEPT-11 PASS"

*------------------------------------------------------------------
* KEPT-12. a damaged copy does not hide a good one of the same fetch
*------------------------------------------------------------------
_copy_of "`d'/fivecanon/_apis/csv" k.csv 1 2026-12-01T05:31:00Z
mata: _t_put("`d'/five/_apis/csv/k.csv", "id,v" + char(10) + "a,9" + char(10))
dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01)
assert v[1] == 1
mata: _t_put("`d'/fivecanon/_apis/csv/k.csv", "id,v" + char(10) + "a,9" + char(10))
capture dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-01)
assert _rc == 459
di as result "KEPT-12 PASS"

*------------------------------------------------------------------
* KEPT-13. the sandbox's and the deposit's copies are each kept where they are
*------------------------------------------------------------------
global teamsRawData "`d'/six"
global teamsRawDataCanonical "`d'/sixcanon"
global T_KEEP "`d'/six/_apis/csv/_superseded"
_copy_of "`d'/six/_apis/csv" k.csv 1 2026-12-01T05:31:00Z
_copy_of "`d'/sixcanon/_apis/csv" k.csv 2 2026-12-02T05:31:00Z
_fetch 3 overwrite
dw_warnings
assert strpos(`"`r(note`r(n_notes)'_message)'"', "was another one; it is kept there too") > 0
_kept
assert r(n) == 2
_dw_json using "`d'/six/_apis/csv/k.csv.provenance.json", keys(metadata.previous_fetch.fetched_at metadata.previous_fetch.kept_as)
assert "`r(v1)'" == "2026-12-02T05:31:00Z" & strpos("`r(v2)'", "_superseded/k__20261202T053100Z__") == 1
forvalues i = 1/2 {
    dw_api_fetch csv, fetchkey(k) fetchedat(2026-12-0`i')
    assert v[1] == `i'
}
global T_KEEP "`d'/sixcanon/_apis/csv/_superseded"
_kept
assert r(n) == 2 & strpos(`"`r(files)'"', "k__20261202T053100Z__") > 0
di as result "KEPT-13 PASS"

*------------------------------------------------------------------
* KEPT-14. a kept file with another extension reads; the letter case is Windows'
*------------------------------------------------------------------
_dw_files mkdir "`d'/six/_apis/wb"
clear
quietly set obs 1
generate v = 5
quietly save "`d'/six/_apis/wb/t.dta"
_dw_api_versions "`d'/six/_apis/wb", key(t)
local at "`r(stamp_1)'"
dw_api_fetch wb, fetchkey(t) fetchedat(`at')
assert v[1] == 5
if c(os) == "Windows" {
    dw_api_fetch csv, fetchkey(K) fetchedat(2026-12-01)
    assert v[1] == 1
}
di as result "KEPT-14 PASS"

*------------------------------------------------------------------
* KEPT-15. the earlier copies are never inputs of dw_fetch_inputs
*------------------------------------------------------------------
_dw_files mkdir "`d'/inlocal"
dw_fetch_inputs, localroot("`d'/inlocal") reldir("_apis") teamsroot("`d'/six")
assert strpos(`"`r(files)'"', "csv/k.csv") > 0 & strpos(`"`r(files)'"', "_superseded") == 0
mata: st_local("has", strofreal(direxists("`d'/inlocal/csv/_superseded")))
assert !`has'
di as result "KEPT-15 PASS"

di as result "test_dw_api_kept.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
