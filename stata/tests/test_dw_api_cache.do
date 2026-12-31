*! test_dw_api_cache.do -- dw_api_fetch's reads, dw_api_inventory, dw_pop.
*
* The parity cases api_cached_read, api_inventory and pop_from_cache check
* the rows, the refusals and the filters across languages; this suite checks
* the rest: the stored results, a .dta cache read with ext(dta), a missing
* key, dw_api_cached's stop, the inventory's variable types and mtime format, a
* sidecar that does not parse, dw_pop's other column names (iso2c,
* TIME_PERIOD, OBS_VALUE, the indicator code), its own cache key, numeric
* columns, and a cache it cannot read.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_api_cache.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug dw_apis_allowed teamsRawDataCanonical teamsRawData {
    global `g' ""
}
global dw_verbose "0"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_apicache_`stamp'"
local lf "`d'/run.log"
foreach s in _apis/wb _apis/sdmx _apis/odd {
    _dw_files mkdir "`d'/`s'"
}

mata:
void _t_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
end

local nl = char(10)
global teamsRawDataCanonical "`d'"
global teamsRawData "`d'/sandbox"

*------------------------------------------------------------------
* DET-01. dw_api_fetch reads a cache: stored results, a .dta cache
*------------------------------------------------------------------
mata: _t_put("`d'/_apis/wb/pop.csv", "REF_AREA,value`nl'AAA,1`nl'BBB,2`nl'CCC,3`nl'")
dw_api_fetch wb, fetchkey(pop)
assert r(N) == 3 & _N == 3
assert "`r(api)'" == "wb" & "`r(fetch_key)'" == "pop"
assert `"`r(path)'"' == "`d'/_apis/wb/pop.csv"
clear
set obs 2
gen str3 REF_AREA = cond(_n == 1, "XXX", "YYY")
gen double v = _n / 4
save "`d'/_apis/wb/frac.dta"
clear
dw_api_fetch wb, fetchkey(frac) ext(dta)
assert r(N) == 2 & v[2] == 0.5 & REF_AREA[1] == "XXX"
* ERR-01. dw_api_fetch without a key stops with 198; dw_api_cached stops with 199 and names dw_api_fetch
_run "`lf'" dw_api_fetch wb
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_api_fetch] Pass the key of the frozen fetch"
assert r(found) == "1"
foreach call in "wb pop" "wb pop, ext(dta)" "" {
    _run "`lf'" dw_api_cached `call'
    assert r(rc) == 199
    _log_has "`lf'" "dw_api_cached was removed in v0.21.0; use dw_api_fetch."
    assert r(found) == "1"
}

*------------------------------------------------------------------
* DISC-01. dw_api_inventory: types, mtime, a sidecar that does not parse
*------------------------------------------------------------------
mata: _t_put("`d'/_apis/odd/bad.csv", "a`nl'1`nl'")
mata: _t_put("`d'/_apis/odd/bad.csv.provenance.json", "{not json`nl'")
mata: _t_put("`d'/_apis/odd/noext", "a`nl'")
dw_api_inventory odd
assert r(N) == _N
confirm string variable api fetch_key ext mtime fetched_at
confirm numeric variable size_bytes
quietly count if fetch_key == "bad"
assert r(N) == 1
quietly levelsof fetched_at if fetch_key == "bad", clean missing
assert `"`r(levels)'"' == ""
* A file with no extension: the whole name is the key, ext is empty.
quietly count if fetch_key == "noext" & ext == ""
assert r(N) == 1
assert regexm(mtime[1], "^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]$")
dw_api_inventory
quietly count if api == "wb"
assert r(N) == 2
quietly count if api == "wb" & fetch_key == "frac" & ext == "dta"
assert r(N) == 1

*------------------------------------------------------------------
* DATA-01. dw_pop: other column names, its own cache key, numeric columns
*------------------------------------------------------------------
* SDMX-like names and iso2c: TIME_PERIOD and OBS_VALUE are found.
mata: _t_put("`d'/_apis/wb/sdmx_pop.csv", "iso2c,TIME_PERIOD,OBS_VALUE`nl'AA,2019,5`nl'AA,2021,7`nl'BB,2020,9`nl'")
dw_pop, source(wb) fetchkey(sdmx_pop)
assert r(N) == 2 & _N == 2
assert REF_AREA[1] == "AA" & TIME_PERIOD[1] == 2021 & OBS_VALUE[1] == 7
* The indicator code as the value column (SP.POP.0014.TO -> SP_POP_0014_TO).
mata: _t_put("`d'/_apis/wb/kids.csv", "iso3c,date,SP_POP_0014_TO`nl'AAA,2020,11`nl'AAA,2021,12`nl'")
dw_pop, source(wb) fetchkey(kids) indicator(SP.POP.0014.TO) year(2020)
assert _N == 1 & OBS_VALUE[1] == 11
quietly ds
assert "`r(varlist)'" == "REF_AREA TIME_PERIOD OBS_VALUE"
* ERR-02. dw_pop: a cache without a value column stops with 459, and so does no cache
* A cache it cannot read: no value column; no cache at all.
mata: _t_put("`d'/_apis/wb/shape.csv", "iso3c,date,other`nl'AAA,2020,1`nl'")
_run "`lf'" dw_pop, source(wb) fetchkey(shape)
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_pop] Unexpected wbstats response shape"
assert r(found) == "1"
_run "`lf'" dw_pop, source(wb) fetchkey(absent)
assert r(rc) == 459
_log_has "`lf'" "Why: no frozen copy at"
assert r(found) == "1"
* ERR-03. dw_pop: cachekey() stops with 198 and names fetchkey()
_run "`lf'" dw_pop, cachekey(kids)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_pop] ARGUMENT_RENAMED: The option cachekey() was renamed fetchkey() in v0.21.0."
assert r(found) == "1"

foreach g in dw_mode dw_verbose teamsRawDataCanonical teamsRawData {
    global `g' ""
}
display as result "PASS: dw_api_fetch's reads, dw_api_inventory, dw_pop."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
