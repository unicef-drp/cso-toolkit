*! test_dw_save_homes.do -- a producer's saves in a project that sets places.
*
* What the parity case places_save leaves out: a project without the block, a
* reviewer, a .dta saved with nosidecar, and an earlier copy on Teams that must
* outlive a failed one. Needs git.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_save_homes.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
foreach g in dw_mode dw_verbose dw_debug CSO_RUN_DIR dw_records_dir rootFolder teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available {
    global `g' ""
}
global dw_verbose "0"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso homes_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
foreach s in a/01/wrk b/01/wrk box teams/wrk teams/raw z {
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
* a sets places, b does not.
foreach k in a b {
    quietly _dw_shell, cmd(git -C "`d'/`k'" init -q)
    local block = cond("`k'" == "a", "places:|  default: repo|  repo_raw: 01/raw|  repo_wrk: 01/wrk|", "")
    mata: _t_put("`d'/`k'/cso_project.yml", subinstr("schema: cso_project/1|`block'", "|", char(10)))
    mata: _t_put("`d'/`k'/.gitignore", subinstr("01/**|!01/**/|!01/**/*.provenance.json|.dw_base/|", "|", char(10)))
}
capture program drop _row
program define _row
    args v
    clear
    quietly set obs 1
    generate id = 1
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

global teamsFolder "`d'/teams"
global teamsFolderCanonical "`d'/teams"
global teamsRawData "`d'/teams/raw"
global teamsRawDataCanonical "`d'/teams/raw"
global teamsWrkData "`d'/teams/wrk"
global teamsWrkDataCanonical "`d'/teams/wrk"
global dwZDrive "`d'/z"
global dw_z_available "1"
global dw_mode "producer"

*------------------------------------------------------------------
* REGR-01. a project without places saves as before
*------------------------------------------------------------------
global rootFolder "`d'/b"
_row 1
dw_save, filename(t.csv) path("`d'/teams/wrk") idvars(id)
_has "`d'/b/01/wrk/t.csv"
assert r(f) == 0 & r(rec) == 0
mata: st_local("in", strofreal(any(strpos(cat("`d'/teams/wrk/t.csv.provenance.json"), char(34) + "places" + char(34)))))
assert `in' == 0
mata: st_local("base", strofreal(direxists("`d'/b/.dw_base")))
assert `base' == 0
capture noisily dw_save, filename(u.csv) path("`d'/teams/wrk") idvars(id) original(teams)
assert _rc != 0
_has "`d'/teams/wrk/u.csv"
assert r(f) == 0
di as result "SHOME-01 PASS"

*------------------------------------------------------------------
* META-01. a .dta: nosidecar is ignored, and the three places have a record
*------------------------------------------------------------------
global rootFolder "`d'/a"
_row 1
dw_save, filename(m) path("`d'/teams/wrk") idvars(id) nosidecar
assert "`r(warning_codes)'" == "SAVE_ARGUMENT_IGNORED"
local sha ""
foreach s in a/01/wrk teams/wrk z/wrk {
    _has "`d'/`s'/m.dta"
    assert r(f) == 1 & r(rec) == 1
    _dw_sha256 using "`d'/`s'/m.dta"
    local sha "`sha' `r(sha256)'"
    _dw_json using "`d'/`s'/m.dta.provenance.json", keys(path places.repo places.teams places.z)
    assert "`r(v1)'|`r(v2)'|`r(v3)'|`r(v4)'" == "wrk/m.dta|original|copy|copy"
}
assert `: word count `: list uniq sha'' == 1
* The data in memory are still the caller's.
assert _N == 1 & v[1] == 1
di as result "SHOME-02 PASS"

*------------------------------------------------------------------
* ERR-01. a failed copy leaves the earlier file on Teams with its own record
*------------------------------------------------------------------
_row 1
dw_save, filename(k.csv) path("`d'/teams/wrk") idvars(id)
local f "`d'/teams/wrk/k.csv"
_dw_sha256 using "`f'"
local was "`r(sha256)'"
_dw_sha256 using "`f'.provenance.json"
local was "`was' `r(sha256)'"
_dw_files mkdir "`f'.tmp"
_row 2
capture noisily dw_save, filename(k.csv) path("`d'/teams/wrk") idvars(id) overwrite force
assert _rc != 0
_dw_sha256 using "`f'"
local now "`r(sha256)'"
_dw_sha256 using "`f'.provenance.json"
local now "`now' `r(sha256)'"
assert "`now'" == "`was'"
mata: st_local("l", cat("`d'/a/01/wrk/k.csv")[2])
assert "`l'" == "1,2"
rmdir "`f'.tmp"
* The local file is the newer one, so saving again needs no takeover.
_row 2
dw_save, filename(k.csv) path("`d'/teams/wrk") idvars(id) overwrite force
mata: st_local("l", cat("`f'")[2])
assert "`l'" == "1,2"
di as result "SHOME-03 PASS"

*------------------------------------------------------------------
* TRANS-01. a reviewer's save goes to the sandbox, as without places
*------------------------------------------------------------------
global dw_mode "reviewer"
global teamsWrkData "`d'/box"
_row 1
dw_save, filename(r.csv) path("`d'/box") idvars(id) noreview
_has "`d'/box/r.csv"
assert r(f) == 1
foreach s in a/01/wrk teams/wrk z/wrk {
    _has "`d'/`s'/r.csv"
    assert r(f) == 0 & r(rec) == 0
}
di as result "SHOME-04 PASS"

di as result "test_dw_save_homes.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
