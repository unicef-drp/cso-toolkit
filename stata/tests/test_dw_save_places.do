*! test_dw_save_places.do -- a producer's save reaches the deposit and Z:, nobody else's does.
*
* What the parity case save_places leaves out: .dta and gzipped files, a save
* without a record, folders with a space, a path with backslashes, the raw
* data root, each store alone, the store that already is the folder, a stop
* that writes nothing, a store that cannot be written, and
* allow_canonical_write in a reviewer session.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_save_places.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
foreach g in dw_mode dw_verbose dw_debug CSO_RUN_DIR dw_records_dir teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available {
    global `g' ""
}
global dw_verbose "0"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso save_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
foreach s in box/ed rawbox teams/wrk teams/raw z elsewhere {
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
capture program drop _row
program define _row
    args v
    clear
    quietly set obs 1
    generate str1 id = "a"
    generate v = `v'
end
* _has <file>: r(f) and r(rec), whether the file and its record are there.
capture program drop _has
program define _has, rclass
    args f
    capture confirm file "`f'"
    return scalar f = _rc == 0
    capture confirm file "`f'.provenance.json"
    return scalar rec = _rc == 0
end

global teamsWrkData "`d'/box"
global teamsWrkDataCanonical "`d'/teams/wrk"
global teamsRawData "`d'/rawbox"
global teamsRawDataCanonical "`d'/teams/raw"
global teamsFolderCanonical "`d'/teams"
global dwZDrive "`d'/z"
global dw_z_available "true"
global dw_mode "producer"

*------------------------------------------------------------------
* SPLACE-01. the folders are made, for each format, from either root
*------------------------------------------------------------------
_row 1
foreach f in a.dta b.csv c.csv.gz {
    if "`f'" == "c.csv.gz" & c(stata_version) < 17 continue
    dw_save, filename(`f') path("`d'/box/ed") idvars(id)
    assert r(n_warnings) == 0
    local sha ""
    foreach s in box teams/wrk z/wrk {
        _has "`d'/`s'/ed/`f'"
        assert r(f) == 1 & r(rec) == 1
        _dw_sha256 using "`d'/`s'/ed/`f'"
        local sha "`sha' `r(sha256)'"
    }
    assert `: word count `: list uniq sha'' == 1
}
_row 1
local back = subinstr("`d'/rawbox", "/", "\", .)
dw_save, filename(r) path("`back'") idvars(id)
foreach s in teams/raw z/raw {
    _has "`d'/`s'/r.dta"
    assert r(f) == 1 & r(rec) == 1
}
* The data in memory are still the caller's.
assert _N == 1 & v[1] == 1
di as result "SPLACE-01 PASS"

*------------------------------------------------------------------
* SPLACE-02. without a record, only the file is copied
*------------------------------------------------------------------
dw_save, filename(n) path("`d'/box/ed") idvars(id) nosidecar
foreach s in teams/wrk z/wrk {
    _has "`d'/`s'/ed/n.dta"
    assert r(f) == 1 & r(rec) == 0
}
di as result "SPLACE-02 PASS"

*------------------------------------------------------------------
* SPLACE-03. a copy in one store alone asks for overwrite and force
*------------------------------------------------------------------
foreach s in teams/wrk z/wrk {
    local k = cond("`s'" == "z/wrk", "z1", "t1")
    mata: _t_put("`d'/`s'/ed/`k'.csv", "id,v" + char(10) + "a,9" + char(10))
    _row 2
    capture dw_save, filename(`k'.csv) path("`d'/box/ed") idvars(id)
    assert _rc == 602
    quietly dw_warnings
    assert strpos(`"`r(stop`r(n_stops)'_message)'"', "`s'/ed/`k'.csv") > 0
    capture dw_save, filename(`k'.csv) path("`d'/box/ed") idvars(id) overwrite
    assert _rc == 602
    _has "`d'/box/ed/`k'.csv"
    assert r(f) == 0
    dw_save, filename(`k'.csv) path("`d'/box/ed") idvars(id) overwrite force
    quietly import delimited using "`d'/`s'/ed/`k'.csv", clear varnames(1)
    assert v[1] == 2
}
di as result "SPLACE-03 PASS"

*------------------------------------------------------------------
* SPLACE-04. a producer's file with no place in a store stops, and writes nothing
*------------------------------------------------------------------
_row 1
capture dw_save, filename(x) path("`d'/elsewhere") idvars(id)
assert _rc == 459
_has "`d'/elsewhere/x.dta"
assert r(f) == 0 & r(rec) == 0
* One store is enough.
global dw_z_available ""
dw_save, filename(only_t) path("`d'/box/ed") idvars(id)
_has "`d'/teams/wrk/ed/only_t.dta"
assert r(f) == 1
_has "`d'/z/wrk/ed/only_t.dta"
assert r(f) == 0
* No store at all.
global teamsWrkDataCanonical ""
global teamsRawDataCanonical ""
global teamsFolderCanonical ""
capture dw_save, filename(none) path("`d'/box/ed") idvars(id)
assert _rc == 459
_has "`d'/box/ed/none.dta"
assert r(f) == 0
global teamsWrkDataCanonical "`d'/teams/wrk"
global teamsRawDataCanonical "`d'/teams/raw"
global teamsFolderCanonical "`d'/teams"
global dw_z_available "true"
di as result "SPLACE-04 PASS"

*------------------------------------------------------------------
* SPLACE-05. a save into the deposit goes to Z: too, a save on Z: nowhere else
*------------------------------------------------------------------
_row 3
_dw_files mkdir "`d'/teams/wrk/ws"
dw_save, filename(dep) path("`d'/teams/wrk/ws") idvars(id)
_has "`d'/z/wrk/ws/dep.dta"
assert r(f) == 1 & r(rec) == 1
_dw_files mkdir "`d'/z/wrk/zz"
dw_save, filename(onz) path("`d'/z/wrk/zz") idvars(id)
_has "`d'/teams/wrk/zz/onz.dta"
assert r(f) == 0
di as result "SPLACE-05 PASS"

*------------------------------------------------------------------
* SPLACE-06. a store that cannot be written warns, and the save stands
*------------------------------------------------------------------
mata: _t_put("`d'/teams/wrk/shut", "a file")
_dw_files mkdir "`d'/box/shut"
dw_save, filename(s) path("`d'/box/shut") idvars(id)
assert "`r(warning_codes)'" == "SAVE_MIRROR_FAILED"
assert strpos(`"`r(warning1_message)'"', "Teams mirror FAILED for: ") == 1
_has "`d'/box/shut/s.dta"
assert r(f) == 1 & r(rec) == 1
_has "`d'/z/wrk/shut/s.dta"
assert r(f) == 1 & r(rec) == 1
di as result "SPLACE-06 PASS"

*------------------------------------------------------------------
* SPLACE-07. outside producer mode nothing is copied
*------------------------------------------------------------------
foreach mode in reviewer "" {
    global dw_mode "`mode'"
    local n "m`mode'"
    _row 4
    dw_save, filename(`n') path("`d'/box/ed") idvars(id)
    _has "`d'/box/ed/`n'.dta"
    assert r(f) == 1
    foreach s in teams/wrk z/wrk {
        _has "`d'/`s'/ed/`n'.dta"
        assert r(f) == 0 & r(rec) == 0
    }
}
* The bootstrap writes the file it names, and no other.
global dw_mode "reviewer"
dw_save, filename(boot) path("`d'/teams/wrk/ws") idvars(id) allow_canonical_write
_has "`d'/z/wrk/ws/boot.dta"
assert r(f) == 0
di as result "SPLACE-07 PASS"

di as result "test_dw_save_places.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
