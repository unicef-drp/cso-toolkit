*! test_dw_use_homes.do -- a producer's reads in a project that sets places.
*
* What the parity case places_use leaves out: a project without the block, a
* reviewer, the toolkit's own reads, a workbook packed again with other bytes, a
* .dta that was changed, and a copy that fails. Needs git.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_use_homes.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
foreach g in dw_mode dw_verbose dw_debug CSO_RUN_DIR dw_records_dir rootFolder teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available {
    global `g' ""
}
global dw_verbose "0"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso reads_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
foreach s in a/01/wrk b/01/wrk box teams/wrk teams/raw z/wrk {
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
// Empty a folder of this test and remove it.
void _dw_t_away(string scalar d)
{
    string colvector f
    real scalar i
    if (!direxists(d)) return
    f = dir(d, "files", "*")
    for (i = 1; i <= rows(f); i++) unlink(d + "/" + f[i])
    rmdir(d)
}
end
* a sets places, b does not.
foreach k in a b {
    quietly _dw_shell, cmd(git -C "`d'/`k'" init -q)
    local block = cond("`k'" == "a", "places:|  default: repo|  repo_raw: 01/raw|  repo_wrk: 01/wrk|", "")
    mata: _t_put("`d'/`k'/cso_project.yml", subinstr("schema: cso_project/1|`block'", "|", char(10)))
    mata: _t_put("`d'/`k'/.gitignore", subinstr("01/**|!01/**/|!01/**/*.provenance.json|.dw_base/|", "|", char(10)))
}
* _csv <file> <value>: a file with one row.
capture program drop _csv
program define _csv
    args f v
    mata: _t_put("`f'", "id,v" + char(10) + "1,`v'" + char(10))
end
* _n <folder>: r(n), how many files are in it and below.
capture program drop _n
program define _n, rclass
    args d
    quietly _dw_files list "`d'"
    local all `"`r(files)'"'
    return scalar n = `: word count `all''
end

global teamsFolder "`d'/teams"
global teamsFolderCanonical "`d'/teams"
global teamsRawData "`d'/teams/raw"
global teamsRawDataCanonical "`d'/teams/raw"
global teamsWrkData "`d'/teams/wrk"
global teamsWrkDataCanonical "`d'/teams/wrk"
global dwZDrive "`d'/z"
global dw_z_available "0"
global dw_mode "producer"

*------------------------------------------------------------------
* REGR-01. without places, and for a reviewer, a read brings nothing here
*------------------------------------------------------------------
_csv "`d'/teams/wrk/t.csv" 1
global rootFolder "`d'/b"
dw_use, filename(t.csv) path("`d'/teams/wrk")
assert v[1] == 1
global rootFolder "`d'/a"
global dw_mode "reviewer"
dw_use, filename(t.csv) path("`d'/teams/wrk")
assert v[1] == 1 & "`r(resolution)'" == "teams_canonical"
global dw_mode "producer"
foreach k in a b {
    _n "`d'/`k'/01"
    assert r(n) == 0
    mata: st_local("base", strofreal(direxists("`d'/`k'/.dw_base")))
    assert `base' == 0
}
di as result "UHOME-01 PASS"

*------------------------------------------------------------------
* REGR-02. the toolkit's own read takes the path as given
*------------------------------------------------------------------
global CSO_UNLISTED 1
dw_use, filename(t.csv) path("`d'/teams/wrk")
assert v[1] == 1 & "`r(resolution)'" == "literal"
_n "`d'/a/01"
assert r(n) == 0
di as result "UHOME-02 PASS"

*------------------------------------------------------------------
* DATA-01. a workbook that SharePoint packed again is the same file
*------------------------------------------------------------------
local books "`repo'/conformance/fixtures/workbook"
local here "`d'/a/01/wrk/t.xlsx"
quietly copy "`books'/as_saved.xlsx" "`here'"
_dw_base key using "`here'"
_dw_base set, root("`d'/a") name("wrk/t.xlsx") key(`r(key)')
quietly _dw_sha256 using "`here'"
local was "`r(sha256)'"
quietly copy "`books'/repackaged.xlsx" "`d'/teams/wrk/t.xlsx"
dw_use, filename(t.xlsx) path("`d'/teams/wrk")
assert strpos("`r(note_codes)'", "USE_COPY_UPDATED") == 0
quietly _dw_sha256 using "`here'"
assert "`r(sha256)'" == "`was'"
quietly copy "`books'/one_cell.xlsx" "`d'/teams/wrk/t.xlsx", replace
dw_use, filename(t.xlsx) path("`d'/teams/wrk")
assert strpos("`r(note_codes)'", "USE_COPY_UPDATED") > 0
quietly _dw_sha256 using "`here'"
local now "`r(sha256)'"
quietly _dw_sha256 using "`books'/one_cell.xlsx"
assert "`now'" == "`r(sha256)'"
local kept : dir "`d'/a/01/wrk/_superseded" files "t__*.xlsx"
assert `: word count `kept'' == 1
di as result "UHOME-03 PASS"

*------------------------------------------------------------------
* DATA-02. a .dta changed here: one warning, not two
*------------------------------------------------------------------
clear
quietly set obs 1
generate id = 1
generate v = 1
dw_save, filename(m) path("`d'/teams/wrk") idvars(id)
replace v = 5
quietly save "`d'/a/01/wrk/m.dta", replace
dw_use, filename(m) path("`d'/teams/wrk")
assert v[1] == 5 & "`r(prov_status)'" == "mismatch"
assert "`r(warning_codes)'" == "USE_LOCAL_CHANGED"
di as result "UHOME-04 PASS"

*------------------------------------------------------------------
* ERR-01. a copy that fails, or a file that cannot be kept, leaves the local
* file and its record
*------------------------------------------------------------------
local n 5
foreach block in k.csv.tmp _superseded {
    local here "`d'/a/01/wrk/k`n'.csv"
    local there "`d'/teams/wrk/k`n'.csv"
    local block = subinstr("`block'", "k.csv", "k`n'.csv", 1)
    _csv "`there'" 1
    dw_use, filename(k`n'.csv) path("`d'/teams/wrk")
    local was ""
    foreach x in "" ".provenance.json" {
        quietly _dw_sha256 using "`here'`x'"
        local was "`was' `r(sha256)'"
    }
    _csv "`there'" 2
    * A folder with the temporary name; a file where the folder should be.
    local at "`d'/a/01/wrk/`block'"
    if "`block'" == "_superseded" {
        mata: _dw_t_away("`at'")
        _csv "`at'" 0
    }
    else _dw_files mkdir "`at'"
    capture noisily dw_use, filename(k`n'.csv) path("`d'/teams/wrk")
    assert _rc != 0
    local now ""
    foreach x in "" ".provenance.json" {
        quietly _dw_sha256 using "`here'`x'"
        local now "`now' `r(sha256)'"
    }
    assert "`now'" == "`was'"
    if "`block'" == "_superseded" erase "`at'"
    else rmdir "`at'"
    dw_use, filename(k`n'.csv) path("`d'/teams/wrk")
    assert v[1] == 2
    di as result "UHOME-0`n' PASS"
    local ++n
}

di as result "test_dw_use_homes.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
