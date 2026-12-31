*! test_dw_api_own.do -- a source of the caller's own: fetch() and request() (#608).
*
* The parity case fetch_own_source checks what the languages share; here are
* the messages, the errors of the caller's command and what the record keeps.
* Mirrors: r/tests/testthat/test-dw_api-own.R and
* python/tests/test_dw_api_own.py. No test touches the network.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_api_own.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_debug CSO_RUN_DIR teamsFolderCanonical dw_fetch_max_age dw_fetch_max_spread {
    global `g' ""
}
global dw_verbose "0"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso_own_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
local lf "`d'/run.log"
_dw_files mkdir "`d'/raw"
global teamsRawData "`d'/raw"
global teamsRawDataCanonical "`d'/raw"
global dw_mode "producer"
global dw_apis_allowed "true"
local k "`d'/raw/_apis/mine/k.csv"

program define t_table
    args v
    global T_CALLS = 0$T_CALLS + 1
    clear
    quietly set obs 1
    gen iso = "AAA"
    gen double v = 0`v' + 1.5
end
program define t_broken
    display as error "the source said 503"
    exit 677
end

* ERR-01. Is an error of the caller's command shown as it is, with its return code, and nothing frozen?
_run "`lf'" dw_api_fetch mine, fetchkey(k) fetch(t_broken)
assert r(rc) == 677
_log_has "`lf'" "the source said 503"
assert r(found) == "1"
capture confirm file "`k'"
assert _rc == 601

* ERR-02. Is a command that leaves no data refused, and nothing frozen?
_run "`lf'" dw_api_fetch mine, fetchkey(k) fetch(clear)
assert r(rc) != 0
_log_has "`lf'" "so nothing was frozen"
assert r(found) == "1"
capture confirm file "`k'"
assert _rc == 601

* ERR-03. Do wrong calls say what to give, before the command runs?
global T_CALLS 0
_run "`lf'" dw_api_fetch mine, fetchkey(k) fetch(t_table) url(x)
assert r(rc) == 198
_log_has "`lf'" "Not an argument of a source of your own: url"
assert r(found) == "1"
_run "`lf'" dw_api_fetch uis, fetchkey(k) fetch(t_table)
assert r(rc) == 198
_log_has "`lf'" "uis is a source the toolkit fetches itself"
assert r(found) == "1"
_run "`lf'" dw_api_fetch mine, fetchkey(k) fetch(t_table) request(2025)
assert r(rc) == 198
assert $T_CALLS == 0
_run "`lf'" dw_api_fetch mine, fetchkey(k)
assert r(rc) != 0
_log_has "`lf'" "fetch("
assert r(found) == "1"

* META-01. Does the record keep the request and the caller's metadata, without credentials?
quietly dw_api_fetch mine, fetchkey(k) fetch(t_table) request(year=2025 api_key=s3cret) metadata("note byhand")
assert _N == 1 & v[1] == 1.5
mata: st_local("leak", strofreal(anyof(strpos(cat("`k'.provenance.json"), "s3cret") :> 0, 1)))
assert !`leak'
_dw_json using "`k'.provenance.json", keys(metadata.request.year metadata.note metadata.api) under(metadata.request)
assert "`r(v1)' `r(v2)' `r(v3)'" == "2025 byhand mine"
assert `"`r(under)'"' == `""year""' | `"`r(under)'"' == "year"

* DET-01. Do the checks of any frozen copy hold: another request, the copy an overwrite replaces, an edited copy?
quietly dw_warnings, clear
_run "`lf'" dw_api_fetch mine, fetchkey(k) fetch(t_table) request(year=2024)
assert r(rc) != 0
assert "${DW_WARN${DW_WARN_N}_code}" == "FETCH_REQUEST_DIFFERS"
quietly dw_api_fetch mine, fetchkey(k) fetch(t_table 1) request(year=2025) overwrite
local kept : dir "`d'/raw/_apis/mine/_superseded" files "*.csv"
assert `: word count `kept'' == 1
quietly dw_api_fetch mine, fetchkey(k)
assert v[1] == 2.5
quietly export delimited using "`k'", replace
quietly replace v = 9
quietly export delimited using "`k'", replace
_run "`lf'" dw_api_fetch mine, fetchkey(k) fetch(t_table)
assert r(rc) != 0
assert "${DW_WARN${DW_WARN_N}_code}" == "FETCH_COPY_CHANGED"

* DET-02. Are the caller's own data put back when the call stops?
clear
quietly set obs 3
gen mine = _n
_run "`lf'" dw_api_fetch mine, fetchkey(other) fetch(t_broken)
assert r(rc) == 677
assert _N == 3 & c(k) == 1 & mine[3] == 3
_run "`lf'" dw_api_fetch mine, fetchkey(other) fetch(clear)
assert r(rc) == 198
assert _N == 3 & c(k) == 1 & mine[3] == 3

* DET-03. Is every name of the request compared?
local i 0
foreach name in year k k.year k_x-y {
    local ++i
    quietly dw_api_fetch mine, fetchkey(n`i') fetch(t_table) request("`name'=2025")
    quietly dw_api_fetch mine, fetchkey(n`i') fetch(t_table) request("`name'=2025")
    assert _N == 1
    quietly dw_warnings, clear
    _run "`lf'" dw_api_fetch mine, fetchkey(n`i') fetch(t_table) request("`name'=2024")
    assert r(rc) != 0
    assert "${DW_WARN${DW_WARN_N}_code}" == "FETCH_REQUEST_DIFFERS"
}
* a request that is a credential only has nothing to compare
quietly dw_warnings, clear
quietly dw_api_fetch mine, fetchkey(only) fetch(t_table) request(api_key=s3cret)
quietly dw_api_fetch mine, fetchkey(only) fetch(t_table) request(api_key=other)
assert _N == 1
_dw_json using "`d'/raw/_apis/mine/only.csv.provenance.json", keys(metadata.request.api_key metadata.api)
assert "`r(v1)'`r(v2)'" == "mine"

* META-02. Does no credential inside a text reach the record, and are the quotes around a value not part of it?
quietly dw_api_fetch mine, fetchkey(q) fetch(t_table) request("query=year=2025&api_key=s3cret" "filter=v=1" area="BFA" area="Burkina Faso" "place=Cabo Verde")
mata: st_local("leak", strofreal(anyof(strpos(cat("`d'/raw/_apis/mine/q.csv.provenance.json"), "s3cret") :> 0, 1)))
assert !`leak'
_dw_json using "`d'/raw/_apis/mine/q.csv.provenance.json", keys(metadata.request.query metadata.request.filter metadata.request.area[1] metadata.request.area[2] metadata.request.place)
assert "`r(v1)'|`r(v2)'|`r(v3)'|`r(v4)'|`r(v5)'" == "year=2025&api_key=<redacted>|v=1|BFA|Burkina Faso|Cabo Verde"

* ERR-04. Is a name of the toolkit's own sources refused in any letter case, and a table without rows kept?
global T_CALLS 0
_run "`lf'" dw_api_fetch UIS, fetchkey(k) fetch(t_table)
assert r(rc) == 198 & $T_CALLS == 0
_log_has "`lf'" "uis is a source the toolkit fetches itself"
assert r(found) == "1"
program define t_empty
    t_table
    quietly drop in 1
end
quietly dw_api_fetch mine, fetchkey(empty) fetch(t_empty)
assert _N == 0 & c(k) == 2

quietly dw_warnings, clear
display as result "PASS: a source of the caller's own."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
