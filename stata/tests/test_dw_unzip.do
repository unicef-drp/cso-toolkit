*! test_dw_unzip.do -- dw_unzip: the files of a zip, beside it, each with a record.
*
* The parity case unzip compares the three languages; here is the rest: the
* names that are refused, the zip formats, a file placed by hand, a zip whose
* record is of another content, a copy that fails, what stops the command, and
* what it leaves in reads.yml (parity case unzip_reads has the main path).
* Mirrors: r/tests/testthat/test-dw_unzip.R, python/tests/test_dw_unzip.py.
*
* The command needs Stata 17 or later (Java); in Stata 16 the suite checks the
* refusal and ends.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_unzip.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
local GL dw_mode dw_apis_allowed dw_verbose dw_debug CSO_RUN_DIR CSO_USER_ID dw_records_dir projectFolder ///
    teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical ///
    dwZDrive dw_z_available dw_record_reads dw_fill_z
foreach g of local GL {
    global `g' ""
}
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d "`d'/cso_unzip_`stamp'"
mkdir "`d'"
local lf "`d'/run.log"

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

* _session <n> <zip> ...: a producer's session in a folder of its own, with
* these zips in raw/src. $D the folder, $R the raw data folder.
capture program drop _session
program define _session
    gettoken n 0 : 0
    global D "$TOP/s`n'"
    global R "$D/teams/raw"
    _dw_files mkdir "$R/src"
    _dw_files mkdir "$D/z"
    global dw_mode "producer"
    global CSO_USER_ID "ana"
    global dw_verbose "0"
    global teamsFolder "$D/teams"
    global teamsFolderCanonical "$D/teams"
    global teamsRawData "$R"
    global teamsRawDataCanonical "$R"
    global dwZDrive "$D/z"
    global dw_z_available "1"
    global dw_records_dir ""
    global dw_record_reads ""
    global dw_fill_z ""
    foreach f of local 0 {
        _fixture "download/`f'"
        copy "`r(path)'" "$R/src/`f'"
    }
end
capture program drop _there
program define _there, rclass
    * _there <path>: 1 when a file or a folder is there.
    args f
    mata: st_local("there", strofreal(fileexists(st_local("f")) | direxists(st_local("f"))))
    return scalar there = `there'
end
global TOP "`d'"

if c(stata_version) < 17 {
    _session 0 zip64.zip
    capture noisily dw_unzip "src/zip64.zip"
    assert _rc == 693
    foreach g of local GL {
        global `g' ""
    }
    global cert_suite_done 1
    exit
}

* ERR-01. a name that would save a file elsewhere, twice, or as a record is refused, and nothing is saved
_session 1 names_outside.zip names_twice.zip names_kept.zip
foreach x in "names_outside|outside the zip's folder" "names_twice|two files have the same name" "names_kept|for its own files" {
    gettoken zip message : x, parse("|")
    local message = substr("`message'", 2, .)
    _run "`lf'" dw_unzip "src/`zip'.zip"
    assert r(rc) == 198
    _log_has "`lf'" "`message'"
    assert r(found) == "1"
    _there "$R/src/`zip'"
    assert r(there) == 0
}
* ... the other file can still be named
foreach zip in names_outside names_kept {
    dw_unzip "src/`zip'.zip", files("good.csv")
    assert r(n) == 1 & "`r(file1)'" == "src/`zip'/good.csv"
}
_there "$R/src/outside.csv"
assert r(there) == 0
_there "$R/outside.csv"
assert r(there) == 0

* ERR-02. a zip with a password stops with COPY_DAMAGED, and a zip64 file is extracted
_session 2 password.zip zip64.zip
_run "`lf'" dw_unzip "src/password.zip"
assert r(rc) == 459
_log_has "`lf'" "COPY_DAMAGED"
assert r(found) == "1"
_there "$R/src/password"
assert r(there) == 0
dw_unzip "src/zip64.zip"
assert "`r(status1)'" == "new" & "`r(bytes1)'" == "9" & "`r(same_as_deposit1)'" == "1"
mata: assert(_t_get(st_global("r(path1)")) == "id,v" + char(10) + "x,1")

* META-01. a file placed by hand with the same content is kept, and its record does not say who saved it
_session 3 zip64.zip
_dw_files mkdir "$R/src/zip64"
mata: _t_put("$R/src/zip64/good.csv", "id,v" + char(10) + "x,1" + char(10))
dw_unzip "src/zip64.zip"
assert "`r(status1)'" == "same"
quietly _dw_json using "$R/src/zip64/good.csv.provenance.json", keys(user written_at metadata.url metadata.zip)
assert "`r(t1)'" == "null" & "`r(t2)'" == "null" & "`r(t3)'" == "null"
assert "`r(v4)'" == "raw/src/zip64.zip"
_there "$D/z/raw/src/zip64/good.csv"
assert r(there) == 1

* META-02. a zip whose record is of another content: a warning, and nothing is taken from that record
_session 4 zip64.zip
mata: _t_put("$R/src/zip64.zip.provenance.json", `"{"sha256": "00", "vintage": "2024", "metadata": {"url": "https://example.org/a.zip", "fetched_at": "2026-01-01T00:00:00Z"}}"')
dw_unzip "src/zip64.zip"
assert "`r(warning_codes)'" == "USE_FILE_CHANGED"
quietly _dw_json using "$R/src/zip64/good.csv.provenance.json", keys(vintage metadata.url)
assert "`r(t1)'" == "null" & "`r(t2)'" == "null"

* ERR-03. a copy to Z: that fails is a warning, and the next call completes it
_session 5 zip64.zip
_dw_files mkdir "$D/z/raw/src"
mata: _t_put("$D/z/raw/src/zip64", "a file where the folder should be")
dw_unzip "src/zip64.zip"
assert "`r(status1)'" == "new" & "`r(warning_codes)'" == "DOWNLOAD_COPY_FAILED"
erase "$D/z/raw/src/zip64"
dw_unzip "src/zip64.zip"
assert "`r(status1)'" == "same" & "`r(warning_codes)'" == ""
foreach f in good.csv good.csv.provenance.json unzip_manifest.json {
    _there "$D/z/raw/src/zip64/`f'"
    assert r(there) == 1
}

* ERR-04. the zip may be given by a full path in the raw data folder, and nowhere else
_session 6 zip64.zip
dw_unzip "$R/src/zip64.zip"
assert "`r(file1)'" == "src/zip64/good.csv"
_fixture "download/zip64.zip"
copy "`r(path)'" "$D/a.zip"
foreach p in "$D/a.zip" "src/../../a.zip" {
    _run "`lf'" dw_unzip "`p'"
    assert r(rc) == 198
    _log_has "`lf'" "must be inside the raw data folder"
    assert r(found) == "1"
}

* ERR-05. a session with no profile stops the command
_session 7 zip64.zip
global teamsRawData ""
_run "`lf'" dw_unzip "src/zip64.zip"
assert r(rc) == 198
_log_has "`lf'" "profile is not loaded"
assert r(found) == "1"
_there "$R/src/zip64"
assert r(there) == 0

* META-03. a zip at the top of the raw data folder is listed, and a file of it is not
_session 8 zip64.zip
global dw_records_dir "$D/records"
copy "$R/src/zip64.zip" "$R/zip64.zip"
dw_unzip "zip64.zip"
local path `"`r(path1)'"'
dw_use, filename("`path'")
local listed : dir "$D/records" dirs "*", respectcase
local n : list sizeof listed
assert `n' == 1
gettoken folder : listed
mata: st_local("text", _t_get("$D/records/`folder'/reads.yml"))
assert strpos(`"`text'"', "raw/zip64.zip") > 0 & strpos(`"`text'"', "good.csv") == 0

* META-04. a file whose zip is listed with another content keeps its line, as nothing else names it
_session 9 zip64.zip
global dw_records_dir "$D/records"
dw_unzip "src/zip64.zip"
local path `"`r(path1)'"'
mata: _t_put("$D/records/src/reads.yml", ustrregexra(_t_get("$D/records/src/reads.yml"), "sha256: .[0-9a-f]{64}.", "sha256: " + char(34) + 64 * "0" + char(34)) + char(10))
dw_use, filename("`path'")
mata: st_local("text", _t_get("$D/records/src/reads.yml"))
assert strpos(`"`text'"', "raw/src/zip64.zip") > 0 & strpos(`"`text'"', "raw/src/zip64/good.csv") > 0

* ERR-06. a list that cannot be written is a warning, and the files are extracted
_session 10 zip64.zip
global dw_records_dir "$D/records"
mata: _t_put("$D/records", "a file where the folder should be")
dw_unzip "src/zip64.zip"
assert "`r(status1)'" == "new"
local codes `r(warning_codes)'
local codes : list uniq codes
assert "`codes'" == "USE_RECORD_NOT_WRITTEN"

* ERR-07. a setting that cannot be used stops the command before anything is saved
_session 11 zip64.zip
global dw_records_dir "$D/records"
global dw_record_reads "yes"
_run "`lf'" dw_unzip "src/zip64.zip"
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_unzip] the global dw_record_reads must be"
assert r(found) == "1"
global dw_record_reads ""
global dw_fill_z "some"
_run "`lf'" dw_unzip "src/zip64.zip"
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_unzip]"
assert r(found) == "1"
_there "$R/src/zip64"
assert r(there) == 0
_there "$D/records"
assert r(there) == 0

foreach g of local GL {
    global `g' ""
}
display as result "PASS: dw_unzip."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
