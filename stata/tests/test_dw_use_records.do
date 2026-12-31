*! test_dw_use_records.do -- what dw_use leaves behind.
*
* A record of a file that has none, a line in reads.yml and the section "Files
* read" of the report. The parity case read_records compares the three
* languages; here is the rest: which changes of a file are not told, records
* that cannot be read or written, the folder of the records, and the setting
* that turns it off. Mirrors: r/tests/testthat/test-dw_use-records.R,
* python/tests/test_dw_use_records.py.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_use_records.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
local GL dw_mode dw_apis_allowed dw_verbose dw_debug CSO_RUN_DIR CSO_USER_ID dw_records_dir projectFolder ///
    teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical ///
    dwZDrive dw_z_available dw_record_reads
foreach g of local GL {
    global `g' ""
}
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
global TOP "`d'/cso_records_`stamp'"
mkdir "$TOP"

mata:
void _t_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
string scalar _t_get(string scalar f) return(fileexists(f) ? invtokens(cat(f)', char(10)) : "")
end

* _session <n> <mode>: a session in a folder of its own. $D the folder, $F the
* file a.csv in the deposit, with its data.
capture program drop _session
program define _session
    args n mode
    global D "$TOP/s`n'"
    foreach f in teams/raw/ed teams/wrk z project {
        _dw_files mkdir "$D/`f'"
    }
    global F "$D/teams/raw/ed/a.csv"
    mata: _t_put(st_global("F"), "id,v" + char(10) + "x,1" + char(10))
    global dw_mode "`mode'"
    global CSO_USER_ID "ana"
    global dw_verbose "0"
    global teamsFolder "$D/teams"
    global teamsFolderCanonical "$D/teams"
    global teamsRawData "$D/teams/raw"
    global teamsRawDataCanonical "$D/teams/raw"
    global teamsWrkData "$D/teams/wrk"
    global teamsWrkDataCanonical "$D/teams/wrk"
    global dwZDrive "$D/z"
    global dw_z_available "0"
    global dw_records_dir "$D/records"
    global projectFolder ""
    global dw_record_reads ""
end
* _there <path> ...: the number of these files and folders that are there.
capture program drop _there
program define _there, rclass
    local n 0
    foreach f of local 0 {
        mata: st_local("n", strofreal(`n' + (fileexists(st_local("f")) | direxists(st_local("f")))))
    }
    return scalar n = `n'
end

* EDGE-01. a file with the other line endings is the same file
_session 1 producer
mata: _t_put("$D/other.csv", "id,v" + char(13) + char(10) + "x,1" + char(13) + char(10))
quietly _dw_sha256 using "$D/other.csv"
mata: _t_put("$F.provenance.json", `"{"sha256": ""' + st_global("r(sha256)") + `""}"')
dw_use, filename("$F")
assert "`r(warning_codes)'" == ""
* ... and an Office file that changed is not told
clear
quietly set obs 2
generate str1 id = cond(_n == 1, "x", "y")
generate v = _n
quietly export excel using "$D/teams/raw/ed/a.xlsx", firstrow(variables)
mata: _t_put("$D/teams/raw/ed/a.xlsx.provenance.json", `"{"sha256": "00"}"')
dw_use, filename("$D/teams/raw/ed/a.xlsx")
assert "`r(warning_codes)'" == ""
mata: assert(strpos(_t_get("$D/records/ed/reads.yml"), `""raw/ed/a.xlsx": {z: null, filled_by: null, record: "found""'))

* META-01. a workbook's record gives the rows and columns of its first sheet, and says so
erase "$D/teams/raw/ed/a.xlsx.provenance.json"
dw_use, filename("$D/teams/raw/ed/a.xlsx")
quietly _dw_json using "$D/teams/raw/ed/a.xlsx.provenance.json", keys(schema.rows schema.cols schema.sheet) any
assert "`r(v1)'" == "2" & "`r(v2)'" == "2" & "`r(v3)'" == "1"

* EDGE-02. a record that cannot be read is left as it is
_session 2 producer
mata: _t_put("$F.provenance.json", "not a record")
dw_use, filename("$F")
assert "`r(warning_codes)'" == ""
mata: assert(_t_get("$F.provenance.json") == "not a record")

* ERR-01. a record or a list that cannot be written is a warning, and the data are returned
_session 3 reviewer
mata: _t_put("$D/records", "a file where the folder should be")
dw_use, filename("$F")
local codes "`r(warning_codes)'"
local codes : list uniq codes
assert "`codes'" == "USE_RECORD_NOT_WRITTEN"
assert _N == 1 & id[1] == "x"
_there "$F.provenance.json"
assert r(n) == 0

* DET-01. a records folder given by a relative path is below the project's folder
_session 4 reviewer
global dw_records_dir "records"
global projectFolder "$D/project"
dw_use, filename("$F")
_there "$D/project/records/ed/read/a.csv.json" "$D/project/records/ed/reads.yml" "$D/project/records/ed/report_reviewer.md"
assert r(n) == 3
_there "$F.provenance.json"
assert r(n) == 0

* DET-02. dw_record_reads and the option turn it off, and another value stops
_session 5 producer
global dw_record_reads "0"
dw_use, filename("$F")
global dw_record_reads ""
dw_use, filename("$F") norecord
_there "$F.provenance.json" "$D/records"
assert r(n) == 0
global dw_record_reads "yes"
capture noisily dw_use, filename("$F")
assert _rc == 198
global dw_record_reads "1"
dw_use, filename("$F")
_there "$F.provenance.json" "$D/records/ed/reads.yml"
assert r(n) == 2

* DET-03. a session with no mode, and a file outside the deposit, leave nothing
_session 6 producer
mata: _t_put("$D/project/a.csv", "id,v" + char(10) + "x,1" + char(10))
dw_use, filename("$D/project/a.csv")
global dw_mode ""
dw_use, filename("$F")
_there "$F.provenance.json" "$D/project/a.csv.provenance.json" "$D/records"
assert r(n) == 0

* DET-04. the SHA-256 of a file is calculated once in a session, and again when the file changes
_session 7 producer
quietly _dw_files mtime "$F"
if "`r(mtime)'" != "" {
    sleep 4000                  // a file changed in the last two seconds is read again; times are whole seconds
    _dw_read_keep sha "$F"
    local one "`r(sha256)'"
    * What is kept is what the next call gives: a mark put there comes back.
    mata: st_local("e", asarray(*findexternal("_dwrk_shas"), st_global("F"))[1])
    mata: asarray(*findexternal("_dwrk_shas"), st_global("F"), (st_local("e"), "kept"))
    _dw_read_keep sha "$F"
    assert "`r(sha256)'" == "kept" & "`one'" != ""
    mata: _t_put(st_global("F"), "id,v" + char(10) + "x,22" + char(10))
    _dw_read_keep sha "$F"
    assert !inlist("`r(sha256)'", "kept", "`one'", "")
}

foreach g of local GL {
    global `g' ""
}
display as result "PASS: what dw_use leaves behind."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
