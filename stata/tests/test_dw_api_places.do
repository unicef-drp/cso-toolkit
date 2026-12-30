*! test_dw_api_places.do -- a producer's fetch reaches the deposit and Z:, a reviewer's never does.
*
* The copies in the three places, what is kept in each, a copy on Z: alone, a
* store that cannot be written, one folder in two roles, and the session that
* writes nowhere else. The parity case fetch_places checks what the languages
* share. No test touches the network.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_api_places.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
foreach g in dw_mode dw_verbose dw_debug CSO_RUN_DIR teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_apis_allowed {
    global `g' ""
}
global dw_verbose "0"
global CSO_USER_ID "ana"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso places_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
foreach s in src sandbox teams/raw z/raw {
    _dw_files mkdir "`d'/`s'"
}
global T_SRC "`d'/src/a.csv"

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

* _fetch <key> <value> [options]: a fetch that brings one row.
capture program drop _fetch
program define _fetch, rclass
    gettoken key 0 : 0
    gettoken v 0 : 0
    mata: _t_put(st_global("T_SRC"), "id,v" + char(10) + "a," + st_local("v") + char(10))
    dw_api_fetch csv, fetchkey(`key') url("$T_SRC") `0'
    return add
end
* _value <file>: r(v), the value in the file, or . without one; r(rec), 1
* with a record.
capture program drop _value
program define _value, rclass
    args f
    return scalar v = .
    capture confirm file "`f'.provenance.json"
    return scalar rec = _rc == 0
    capture confirm file "`f'"
    if _rc exit
    preserve
    quietly import delimited using "`f'", clear varnames(1)
    return scalar v = v[1]
    restore
end
capture program drop _n_kept
program define _n_kept, rclass
    args dir key
    local files ""
    capture local files : dir "`dir'/_superseded" files "`key'__*.csv", respectcase
    return scalar n = `: word count `files''
end

global teamsRawData "`d'/sandbox"
global teamsRawDataCanonical "`d'/teams/raw"
global teamsFolderCanonical "`d'/teams"
global dwZDrive "`d'/z"
global dw_z_available "true"
global dw_mode "producer"
global dw_apis_allowed "true"

*------------------------------------------------------------------
* PLACE-01. a fetch writes the copy and its record in the three places
*------------------------------------------------------------------
_fetch k 1
assert "`r(note_codes)'" == "FETCH_NEW" & r(n_warnings) == 0
foreach s in sandbox teams/raw z/raw {
    _value "`d'/`s'/_apis/csv/k.csv"
    assert r(v) == 1 & r(rec) == 1
}
di as result "PLACE-01 PASS"

*------------------------------------------------------------------
* PLACE-02. an overwrite keeps the copy of each place where it is
*------------------------------------------------------------------
_fetch k 2 overwrite
assert "`r(note_codes)'" == "FETCH_REPLACED" & r(n_warnings) == 0
assert strpos(`"`r(note1_message)'"', "was another one") == 0
foreach s in sandbox teams/raw z/raw {
    _value "`d'/`s'/_apis/csv/k.csv"
    assert r(v) == 2 & r(rec) == 1
    _n_kept "`d'/`s'/_apis/csv" k
    assert r(n) == 1
}
* The same answer: a record in each place, and no second copy of the data.
sleep 1100
_fetch k 2 overwrite
assert strpos(`"`r(note1_message)'"', "the same, byte for byte") > 0 & strpos(`"`r(note1_fix)'"', "the record of the earlier fetch is kept") > 0
foreach s in sandbox teams/raw z/raw {
    _n_kept "`d'/`s'/_apis/csv" k
    assert r(n) == 1
    local recs : dir "`d'/`s'/_apis/csv/_superseded" files "k__*.json", respectcase
    assert `: word count `recs'' == 2
}
di as result "PLACE-02 PASS"

*------------------------------------------------------------------
* PLACE-03. a copy on Z: alone stops a fetch without overwrite, before the API
*------------------------------------------------------------------
mata: _t_put("`d'/z/raw/_apis/csv/only.csv", "id,v" + char(10) + "a,5" + char(10))
capture _fetch only 6
assert _rc == 602
_value "`d'/z/raw/_apis/csv/only.csv"
assert r(v) == 5
_value "`d'/sandbox/_apis/csv/only.csv"
assert r(v) == .
_fetch only 6 overwrite
_n_kept "`d'/z/raw/_apis/csv" only
assert r(n) == 1
di as result "PLACE-03 PASS"

*------------------------------------------------------------------
* PLACE-04. a store that cannot be written warns, and the others are written
*------------------------------------------------------------------
_dw_files mkdir "`d'/z2/raw"
mata: _t_put("`d'/z2/raw/_apis", "a file")
global dwZDrive "`d'/z2"
_fetch f 3
assert "`r(warning_codes)'" == "SAVE_MIRROR_FAILED" & strpos(`"`r(warning1_message)'"', "Z: mirror FAILED for: ") == 1
_value "`d'/teams/raw/_apis/csv/f.csv"
assert r(v) == 3 & r(rec) == 1
global dwZDrive "`d'/z"
_dw_files mkdir "`d'/teams2/raw"
mata: _t_put("`d'/teams2/raw/_apis", "a file")
global teamsRawDataCanonical "`d'/teams2/raw"
global teamsFolderCanonical "`d'/teams2"
_fetch g 4
assert "`r(warning_codes)'" == "SAVE_MIRROR_FAILED FETCH_NOT_DEPOSITED" & strpos(`"`r(warning1_message)'"', "Teams mirror FAILED for: ") == 1
_value "`d'/z/raw/_apis/csv/g.csv"
assert r(v) == 4 & r(rec) == 1
global teamsRawDataCanonical "`d'/teams/raw"
global teamsFolderCanonical "`d'/teams"
di as result "PLACE-04 PASS"

*------------------------------------------------------------------
* PLACE-05. raw data folder and deposit in one: only Z: gets a copy; no Z:, none
*------------------------------------------------------------------
global teamsRawData "`d'/teams/raw"
_fetch one 5
assert r(n_warnings) == 0
_value "`d'/z/raw/_apis/csv/one.csv"
assert r(v) == 5 & r(rec) == 1
global teamsRawData "`d'/sandbox"
global dw_z_available ""
_fetch noz 6
_value "`d'/teams/raw/_apis/csv/noz.csv"
assert r(v) == 6 & r(rec) == 1
_value "`d'/z/raw/_apis/csv/noz.csv"
assert r(v) == .
global dw_z_available "true"
di as result "PLACE-05 PASS"

*------------------------------------------------------------------
* PLACE-06. outside producer mode the helper copies nothing
*------------------------------------------------------------------
mata: _t_put("`d'/sandbox/_apis/csv/mine.csv", "id,v" + char(10) + "a,1" + char(10))
foreach mode in reviewer "" {
    global dw_mode "`mode'"
    _dw_mirror "`d'/sandbox/_apis/csv/mine.csv"
    assert `"`r(teams)'`r(z)'"' == ""
    capture _fetch new 1
    assert _rc == 459
    foreach s in teams/raw z/raw {
        foreach k in mine new {
            _value "`d'/`s'/_apis/csv/`k'.csv"
            assert r(v) == .
        }
    }
}
di as result "PLACE-06 PASS"

di as result "test_dw_api_places.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
