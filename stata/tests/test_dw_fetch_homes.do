*! test_dw_fetch_homes.do -- fetches, downloads and dw_unzip in a project that sets places, and dw_use_fetch.
*
* What the parity case places_fetch leaves out: dw_use_fetch in a project
* without places and in each mode, an old format, who saved a downloaded file, a
* copy on Teams that fails, a web address frozen inside the raw data, and what
* each stop leaves.
* Mirrors: r/tests/testthat/test-dw_api-places.R and test-dw_download-places.R,
* python/tests/test_dw_api_places.py and test_dw_download_places.py.
* Needs git, and Stata 17 or later for the downloads (Java).
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_fetch_homes.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_apis_allowed dw_verbose dw_debug CSO_RUN_DIR CSO_USER_ID CSO_SAVED_FETCH dw_records_dir rootFolder teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_url_allowlist dw_frozen_root {
    global `g' ""
}
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
global TOP "`d'/cso_fetch_homes_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"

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
    string matrix b
    if (!fileexists(f)) return("")
    fh = fopen(f, "r")
    s = ""
    while ((b = fread(fh, 65536)) != J(0, 0, "")) s = s + b
    fclose(fh)
    return(s)
}
end

* _session <name> [noplaces]: a producer's session in clone a of a new project.
capture program drop _session
program define _session
    args name noplaces
    global D "$TOP/`name'"
    foreach s in a/01/raw a/01/wrk teams/raw teams/wrk z/raw z/wrk {
        _dw_files mkdir "$D/`s'"
    }
    quietly _dw_shell, cmd(git -C "$D/a" init -q)
    local block = cond("`noplaces'" == "", "places:|  default: repo|  repo_raw: 01/raw|  repo_wrk: 01/wrk|", "")
    mata: _t_put("$D/a/cso_project.yml", subinstr("schema: cso_project/1|`block'", "|", char(10)))
    mata: _t_put("$D/a/.gitignore", subinstr("01/**|!01/**/|!01/**/*.provenance.json|.dw_base/|", "|", char(10)))
    global rootFolder "$D/a"
    global dw_mode "producer"
    global dw_apis_allowed "true"
    global dw_verbose "0"
    global teamsFolder "$D/teams"
    global teamsFolderCanonical "$D/teams"
    global teamsRawData "$D/teams/raw"
    global teamsRawDataCanonical "$D/teams/raw"
    global teamsWrkData "$D/teams/wrk"
    global teamsWrkDataCanonical "$D/teams/wrk"
    global dwZDrive "$D/z"
    global dw_z_available "1"
    global dw_url_allowlist `""^file://""'
    global LIVE 0
    quietly dw_warnings, clear
end

* The caller's own source: each call is counted.
capture program drop _own
program define _own
    global LIVE = $LIVE + 1
    clear
    quietly set obs 1
    generate id = 1
    generate v = $V
end

* _codes: r(codes), sorted, and none are left.
capture program drop _codes
program define _codes, rclass
    quietly dw_warnings, clear
    local c "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local c : list uniq c
    local c : list sort c
    return local codes "`c'"
end

* _places <file>: r(places), and r(where), which of the three have the file.
capture program drop _places
program define _places, rclass
    args f
    local where ""
    foreach k in a/01 teams z {
        capture confirm file "$D/`k'/raw/`f'"
        if !_rc local where "`where' `=substr("`k'", 1, 1)'"
    }
    quietly _dw_json using "$D/a/01/raw/`f'.provenance.json", keys(places.repo places.teams places.z)
    return local places "`r(v1)', `r(v2)', `r(v3)'"
    return local where = strtrim("`where'")
end
local mine "fetch(_own) request(y=1)"

*------------------------------------------------------------------
* ERR-01. dw_use_fetch reads what dw_api_fetch saved, and stops when there is
* nothing, in each mode
*------------------------------------------------------------------
foreach mode in producer reviewer publisher {
    _session use_`mode' noplaces
    global dw_mode "`mode'"
    _run "$D/run.log" dw_use_fetch mine, fetchkey(a) request(y=1) script(01_fetch.do)
    assert r(rc) == 601
    _log_has "$D/run.log" "run 01_fetch.do first"
    assert "`r(found)'" == "1"
    _codes
    assert "`r(codes)'" == "FILE_NOT_FOUND"
    mata: st_local("made", strofreal(direxists("$D/teams/raw/_apis")))
    assert `made' == 0
    assert "$CSO_SAVED_FETCH" == ""
    global dw_mode "producer"
    global V 1
    dw_api_fetch mine, fetchkey(a) `mine'
    global dw_mode "`mode'"
    clear
    dw_use_fetch mine, fetchkey(a) request(y=1)
    assert v[1] == 1 & "`r(status)'" == "cache" & $LIVE == 1
    _run "$D/run.log" dw_use_fetch mine, fetchkey(a) request(y=2)
    assert r(rc) != 0
    _log_has "$D/run.log" "y: frozen 1, asked 2"
    assert "`r(found)'" == "1"
    dw_use_fetch mine, fetchkey(a)
    assert v[1] == 1 & $LIVE == 1
}
di as result "FHOME-01 PASS"

*------------------------------------------------------------------
* ERR-02. dw_use_fetch refuses what belongs to a live call
*------------------------------------------------------------------
foreach o in overwrite refresh fetch(_own) metadata(a=1) takeover {
    _run "$D/run.log" dw_use_fetch mine, fetchkey(a) `o'
    assert r(rc) == 198
    _log_has "$D/run.log" "is not an option of dw_use_fetch"
    assert "`r(found)'" == "1"
}
_run "$D/run.log" dw_use_fetch mine
assert r(rc) == 198
_run "$D/run.log" dw_use_fetch mine, fetchkey(a) fetchedat()
assert r(rc) == 198
* The next fetch is an ordinary one again.
global dw_mode "producer"
global V 3
dw_api_fetch mine, fetchkey(b) `mine'
assert v[1] == 3
di as result "FHOME-02 PASS"

*------------------------------------------------------------------
* DATA-01. an earlier copy by its time, and dw_use on the path of the inventory
*------------------------------------------------------------------
_session earlier noplaces
global V 1
dw_api_fetch mine, fetchkey(a) `mine'
global V 2
dw_api_fetch mine, fetchkey(a) `mine' overwrite
clear
dw_api_inventory mine, history
assert _N == 2
quietly ds
local vars "`r(varlist)'"
assert `: list posof "path" in vars' == `: list posof "age_days" in vars' + 1
local i = cond(current[1] == 1, 2, 1)
local when = fetched_at[`i'] + "__" + substr(sha256[`i'], 1, 8)
local path = path[`i']
assert strpos("`path'", "\") == 0
clear
dw_use_fetch mine, fetchkey(a) request(y=1) fetchedat(`when')
assert v[1] == 1
dw_use, filename("`=substr("`path'", strrpos("`path'", "/") + 1, .)'") path("`=substr("`path'", 1, strrpos("`path'", "/") - 1)'")
assert v[1] == 1
di as result "FHOME-03 PASS"

*------------------------------------------------------------------
* DATA-02. a fetch is kept in the repository, on Teams and on Z:, and so is
* the copy it replaces; one that Teams lacks is read here
*------------------------------------------------------------------
_session three
global V 1
dw_api_fetch mine, fetchkey(a) `mine'
_places _apis/mine/a.csv
assert "`r(where)'" == "a t z" & "`r(places)'" == "original, copy, copy"
global V 2
dw_api_fetch mine, fetchkey(a) `mine' overwrite
assert strpos("`r(path)'", "/a/01/raw/_apis/mine/a.csv") > 0
foreach k in a/01 teams z {
    local kept : dir "$D/`k'/raw/_apis/mine/_superseded" files "a__*.csv"
    assert `: word count `kept'' == 1
}
foreach x in "" ".provenance.json" {
    erase "$D/teams/raw/_apis/mine/a.csv`x'"
}
_codes
dw_api_fetch mine, fetchkey(a) `mine'
assert v[1] == 2 & $LIVE == 2
dw_use_fetch mine, fetchkey(a) request(y=1)
assert v[1] == 2
_codes
assert "`r(codes)'" == "USE_LOCAL_COPY"
di as result "FHOME-04 PASS"

*------------------------------------------------------------------
* ERR-03. no fetch replaces a colleague's copy unread, and it stops before the
* API is called
*------------------------------------------------------------------
_session unread
global V 1
dw_api_fetch mine, fetchkey(a) `mine'
local there "$D/teams/raw/_apis/mine/a.csv"
quietly _dw_sha256 using "`there'"
local old "`r(sha256)'"
mata: _t_put("`there'", "id,v" + char(10) + "1,9" + char(10))
quietly _dw_sha256 using "`there'"
mata: _t_put("`there'.provenance.json", subinstr(_t_get("`there'.provenance.json"), "`old'", "`r(sha256)'"))
global V 3
_codes
capture noisily dw_api_fetch mine, fetchkey(a) `mine' overwrite
assert _rc != 0 & $LIVE == 1
_codes
assert "`r(codes)'" == "FILE_DIFFERS"
mata: st_local("made", strofreal(direxists("$D/teams/raw/_apis/mine/_superseded")))
assert `made' == 0
dw_use_fetch mine, fetchkey(a) request(y=1)
assert v[1] == 9
dw_api_fetch mine, fetchkey(a) `mine' overwrite
assert v[1] == 3 & $LIVE == 2
di as result "FHOME-05 PASS"

*------------------------------------------------------------------
* DATA-03. a copy that only R reads: dw_use_fetch says so, and writes nothing
*------------------------------------------------------------------
_session old_format
_dw_files mkdir "$D/teams/raw/_apis/mine"
mata: _t_put("$D/teams/raw/_apis/mine/old.rds", "x")
_run "$D/run.log" dw_use_fetch mine, fetchkey(old)
assert r(rc) == 198
_log_has "$D/run.log" "[cso_toolkit.dw_use_fetch] FORMAT_NOT_SUPPORTED"
assert "`r(found)'" == "1"
_dw_files list "$D/teams/raw/_apis"
assert `"`r(files)'"' == `""mine/old.rds""' | `"`r(files)'"' == "mine/old.rds"
di as result "FHOME-06 PASS"

if c(stata_version) < 17 {
    di as result "test_dw_fetch_homes.do: all checks passed (downloads need Stata 17)"
    global cert_suite_done 1
    exit
}
local fix = cond(substr("$cso_fixtures", 1, 1) == "/", "", "/") + "$cso_fixtures"
local url "file://`fix'/workbook/as_saved.xlsx"

*------------------------------------------------------------------
* META-01. another clone's download of the same file is not new, and keeps who
* saved it
*------------------------------------------------------------------
_session who
global CSO_USER_ID "ana"
dw_download_raw "`url'", to(src/b.xlsx)
assert "`r(status)'" == "new"
foreach x in src/b.xlsx src/b.xlsx.provenance.json {
    erase "$D/a/01/raw/`x'"
}
erase "$D/a/.dw_base/raw/src/b.xlsx.sha256"
global CSO_USER_ID "ben"
dw_download_raw "`url'", to(src/b.xlsx)
assert "`r(status)'" == "same"
global CSO_USER_ID ""
quietly _dw_json using "$D/a/01/raw/src/b.xlsx.provenance.json", keys(user metadata.downloads[1].user metadata.downloads[2].user path)
assert "`r(v1)'" == "ana" & "`r(v2)'" == "ana" & "`r(v3)'" == "ben" & "`r(v4)'" == "raw/src/b.xlsx"
_codes
dw_use, filename(b.xlsx) path("$D/teams/raw/src")
_codes
assert "`r(codes)'" == ""
di as result "FHOME-07 PASS"

*------------------------------------------------------------------
* ERR-04. a download whose copy on Teams fails stops, and keeps the original
* and a record that says so
*------------------------------------------------------------------
_session teams_fails
_dw_files mkdir "$D/teams/raw/src/b.xlsx.part/x"
_run "$D/run.log" dw_download_raw "`url'", to(src/b.xlsx)
assert r(rc) != 0
_log_has "$D/run.log" "stopped with an error that was not expected"
assert "`r(found)'" == "0"
_codes
assert strpos("`r(codes)'", "SAVE_COPY_FAILED") > 0
_places src/b.xlsx
assert "`r(where)'" == "a z" & "`r(places)'" == "original, failed, copy"
di as result "FHOME-08 PASS"

*------------------------------------------------------------------
* DATA-04. with the home on Teams the repository has the record only, of a
* download and of the files of a zip
*------------------------------------------------------------------
_session teams_home
mata: _t_put("$D/a/cso_project.yml", _t_get("$D/a/cso_project.yml") + "  raw/src: teams" + char(10))
dw_download_raw "`url'", to(src/b.xlsx)
_places src/b.xlsx
assert "`r(where)'" == "t z" & "`r(places)'" == "manifest only, original, copy"
quietly copy "$cso_fixtures/download/tables.zip" "$D/teams/raw/src/t.zip"
dw_unzip "src/t.zip"
assert "`r(status1)'" == "new" & "`r(folder)'" == "$D/teams/raw/src/t"
_places src/t/notes.txt
assert "`r(where)'" == "t z" & "`r(places)'" == "manifest only, original, copy"
di as result "FHOME-09 PASS"

*------------------------------------------------------------------
* DATA-05. the files of a zip are kept in the three places, the zip is brought
* here first, and a second call changes nothing
*------------------------------------------------------------------
_session zip
_dw_files mkdir "$D/teams/raw/src"
quietly copy "$cso_fixtures/download/tables.zip" "$D/teams/raw/src/t.zip"
dw_unzip "src/t.zip"
assert "`r(folder)'" == "$D/a/01/raw/src/t"
confirm file "$D/a/01/raw/src/t.zip"
confirm file "$D/z/raw/src/t/unzip_manifest.json"
local side "$D/a/01/raw/src/t/notes.txt.provenance.json"
mata: st_local("cr", strofreal(strpos(_t_get("`side'"), char(13))))
assert `cr' == 0
quietly _dw_sha256 using "`side'"
local was "`r(sha256)'"
foreach k in teams z {
    quietly _dw_sha256 using "$D/`k'/raw/src/t/notes.txt.provenance.json"
    assert "`r(sha256)'" == "`was'"
}
_codes
dw_unzip "src/t.zip"
assert "`r(status1)'`r(status2)'" == "samesame"
quietly _dw_sha256 using "`side'"
assert "`r(sha256)'" == "`was'"
dw_use, filename(population.csv) path("$D/teams/raw/src/t/data")
_codes
assert "`r(codes)'" == ""
di as result "FHOME-10 PASS"

*------------------------------------------------------------------
* TRANS-01. a web address frozen inside the raw data follows places; one frozen
* elsewhere does not. A small server on this computer answers, on port 80: the
* address is part of the file's path, and a colon cannot be.
*------------------------------------------------------------------
_session web
local up 0
capture java: com.sun.net.httpserver.HttpServer _ths = com.sun.net.httpserver.HttpServer.create(new java.net.InetSocketAddress("127.0.0.1", 80), 0); _ths.createContext("/x.csv", x -> { byte[] b = "id,v\n1,4\n".getBytes(); x.sendResponseHeaders(200, b.length); x.getResponseBody().write(b); x.close(); }); _ths.start(); com.stata.sfi.Macro.setLocal("up", "1");
if !`up' di as result "FHOME-11 SKIPPED: port 80 of this computer is in use or not allowed"
else {
    global dw_url_allowlist `""^http://127[.]0[.]0[.]1/""'
    global dw_frozen_root "$D/teams/raw/web"
    local web "http://127.0.0.1/x.csv"
    capture noisily {
        dw_use, filename("`web'")
        assert v[1] == 4
        _places web/127.0.0.1/x.csv
        assert "`r(where)'" == "a t z" & "`r(places)'" == "original, copy, copy"
        global dw_frozen_root "$D/a/_frozen"
        dw_use, filename("`web'")
        quietly _dw_json using "$D/a/_frozen/127.0.0.1/x.csv.provenance.json", keys(places.repo url)
        assert "`r(t1)'" != "string" & "`r(v2)'" == "`web'"
    }
    local rc = _rc
    java: _ths.stop(0);
    if `rc' exit `rc'
    * Read again without the server: the copy in the repository, brought there
    * from Teams or not.
    global dw_frozen_root "$D/teams/raw/web"
    erase "$D/teams/raw/web/127.0.0.1/x.csv"
    dw_use, filename("`web'")
    assert v[1] == 4
    * The copy that Teams never got is made at the next read.
    erase "$D/a/.dw_base/raw/web/127.0.0.1/x.csv.sha256"
    dw_use, filename("`web'")
    assert v[1] == 4
    confirm file "$D/teams/raw/web/127.0.0.1/x.csv"
    * A reviewer has the record only: the deposit's copy is read.
    erase "$D/a/01/raw/web/127.0.0.1/x.csv"
    _dw_files mkdir "$D/box"
    global dw_mode "reviewer"
    global dw_apis_allowed "false"
    global teamsRawData "$D/box"
    foreach x in a/01/raw/web box/web {
        global dw_frozen_root "$D/`x'"
        clear
        dw_use, filename("`web'")
        assert v[1] == 4
    }
    di as result "FHOME-11 PASS"
}

foreach g in dw_mode dw_apis_allowed dw_verbose rootFolder teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_url_allowlist dw_frozen_root TOP D LIVE V {
    global `g' ""
}
di as result "test_dw_fetch_homes.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
