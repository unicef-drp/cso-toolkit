*! test_dw_places.do -- dw_sync_places and dw_commit_manifests, and what dw_use, dw_publish and dw_run make of the manifests.
*
* The parity cases places_sync, places_commit and places_publish have the
* common ground; this suite has what is Stata's own: the results in r(), the
* options, the data in memory, and the names a macro cannot hold.
* Mirrors: r/tests/testthat/test-dw_places.R, python/tests/test_dw_places.py.
* Needs git, and Stata 17 or later where a file is replaced (Java).
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_places.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_apis_allowed dw_verbose dw_debug CSO_RUN_DIR CSO_USER_ID dw_records_dir rootFolder teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available {
    global `g' ""
}
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
global TOP "`d'/cso_places_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"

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
    local block = cond("`noplaces'" == "", "places:|  default: repo|  repo_raw: 01/raw|  repo_wrk: 01/wrk|", "")
    mata: _t_put("$D/a/cso_project.yml", subinstr("schema: cso_project/1|`block'", "|", char(10)))
    mata: _t_put("$D/a/.gitignore", subinstr("01/**|!01/**/|!01/**/*.provenance.json|.dw_base/|", "|", char(10)))
    quietly _dw_shell, cmd(cd "$D/a" && git init -q && git symbolic-ref HEAD refs/heads/work && git config user.name test && git config user.email test@example.org && git config commit.gpgsign false && git add -A && git commit -q -m start)
    assert r(ok) == 1
    global rootFolder "$D/a"
    global dw_mode "producer"
    global dw_verbose "0"
    global teamsFolder "$D/teams"
    global teamsFolderCanonical "$D/teams"
    global teamsRawData "$D/teams/raw"
    global teamsRawDataCanonical "$D/teams/raw"
    global teamsWrkData "$D/teams/wrk"
    global teamsWrkDataCanonical "$D/teams/wrk"
    global dwZDrive "$D/z"
    global dw_z_available "1"
    quietly dw_warnings, clear
end

capture program drop _file
program define _file
    args f v
    local folder = substr("`f'", 1, strrpos("`f'", "/") - 1)
    _dw_files mkdir "`folder'"
    mata: _t_put("`f'", "id,v" + char(10) + "1,`v'" + char(10))
end

* _save <v> <name>: a producer's save in wrk/ed; the data in memory are kept.
capture program drop _save
program define _save
    args v name
    preserve
    clear
    quietly set obs 1
    generate id = 1
    generate v = `v'
    quietly dw_save, filename("`name'") path("$D/teams/wrk/ed") idvars(id) overwrite force
    restore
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

*------------------------------------------------------------------
* ENV-01. What is returned, the plan first; the data in memory stay
*------------------------------------------------------------------
_session results
sysuse auto, clear
quietly datasignature
local sig "`r(datasignature)'"
_file "$D/teams/raw/src/b.csv" 1
_file "$D/teams/raw/src/sub/a b.csv" 22
dw_sync_places "$D/teams/raw/src", dryrun byhand(teams)
assert r(n) == 2 & r(n_copied) == 2 & r(n_same) == 0 & r(n_failed) == 0
capture confirm file "$D/z/raw/src/b.csv"
assert _rc == 601
dw_sync_places "$D/teams/raw/src", byhand(teams)
assert r(n) == 2 & r(n_copied) == 2
assert "`r(file1)'" == "raw/src/b.csv" & "`r(file2)'" == "raw/src/sub/a b.csv"
assert "`r(status2)'" == "copied" & "`r(record2)'" == "by hand" & "`r(made2)'" == "repo z"
assert r(bytes1) == 9 & r(bytes2) == 10
confirm file "$D/a/01/raw/src/sub/a b.csv.provenance.json"
_codes
assert "`r(codes)'" == ""
dw_sync_places "$D/a/01/raw/src"
assert r(n_same) == 2 & "`r(record1)'" == "same" & "`r(made1)'" == ""
quietly datasignature
assert "`r(datasignature)'" == "`sig'"
di as result "ENV-01 PASS"

*------------------------------------------------------------------
* EDGE-01. Names a macro cannot hold, and files that are nobody's data
*------------------------------------------------------------------
_session names
_dw_files mkdir "$D/teams/raw/n/_superseded"
mata: _t_put("$D/teams/raw/n/~" + char(36) + "open.xlsx", "x")
mata: _t_put("$D/teams/raw/n/Thumbs.db", "x")
mata: _t_put("$D/teams/raw/n/desktop.ini", "x")
_file "$D/teams/raw/n/_superseded/old.csv" 1
_file "$D/teams/raw/n/.git_x/c.csv" 1
_file "$D/teams/raw/n/half.csv.part" 1
_file "$D/teams/raw/n/Zeta.csv" 1
_file "$D/teams/raw/n/alfa's file.csv" 1
dw_sync_places "$D/teams/raw/n", byhand(teams)
assert r(n) == 2
assert "`r(file1)'" == "raw/n/Zeta.csv"
assert `"`r(file2)'"' == `"raw/n/alfa's file.csv"'
confirm file "$D/z/raw/n/alfa's file.csv"
di as result "EDGE-01 PASS"

*------------------------------------------------------------------
* EDGE-02. A replaced file is kept, and one a colleague saved needs takeover
*------------------------------------------------------------------
if c(stata_version) >= 17 {
    _session replace
    _file "$D/teams/raw/s/t.csv" 1
    _file "$D/a/01/raw/s/t.csv" 2
    _run "$D/run.log" dw_sync_places "$D/a/01/raw/s/t.csv", byhand(repo)
    assert r(rc) == 459
    _log_has "$D/run.log" "takeover"
    assert "`r(found)'" == "1"
    _codes
    assert "`r(codes)'" == "FILE_DIFFERS"
    dw_sync_places "$D/a/01/raw/s/t.csv", byhand(repo) takeover
    assert "`r(status1)'" == "replaced" & "`r(made1)'" == "teams z"
    mata: st_local("now", strofreal(_t_get("$D/teams/raw/s/t.csv") == _t_get("$D/a/01/raw/s/t.csv")))
    assert `now' == 1
    local kept : dir "$D/teams/raw/s/_superseded" files "t__*.csv"
    assert `: word count `kept'' == 1
    mata: st_local("over", strofreal(strpos(_t_get("$D/teams/raw/s/t.csv.provenance.json"), "never_read") > 0))
    quietly _dw_json using "$D/teams/raw/s/t.csv.provenance.json", keys(takeover.user record_origin)
    assert `over' & "`r(v1)'" != "" & "`r(v2)'" == "by hand"
    di as result "EDGE-02 PASS"
}
else di as txt "EDGE-02 SKIP: replacing a file needs Stata 17"

*------------------------------------------------------------------
* ERR-01. Who may run them, where, and with what
*------------------------------------------------------------------
_session stops
_file "$D/teams/raw/s/t.csv" 1
_run "$D/run.log" dw_sync_places "$D/teams/raw/s", byhand(home)
assert r(rc) == 198
_run "$D/run.log" dw_commit_manifests, message(" ")
assert r(rc) == 198
_run "$D/run.log" dw_sync_places "$D/teams"
assert r(rc) == 459
_run "$D/run.log" dw_sync_places "$D/teams/raw/nowhere"
assert r(rc) == 601
foreach mode in reviewer publisher none {
    global dw_mode = cond("`mode'" == "none", "", "`mode'")
    quietly dw_warnings, clear
    foreach c in `"dw_sync_places "$D/teams/raw/s""' "dw_commit_manifests" {
        _run "$D/run.log" `c'
        assert r(rc) == 459
    }
    _codes
    assert "`r(codes)'" == "WRITE_NOT_ALLOWED"
}
_session stops_plain noplaces
_run "$D/run.log" dw_commit_manifests
assert r(rc) == 459
_log_has "$D/run.log" "does not set"
assert "`r(found)'" == "1"
di as result "ERR-01 PASS"

*------------------------------------------------------------------
* META-01. A commit has the manifests only; its message; and a run says how
* many wait
*------------------------------------------------------------------
_session commit
_save 1 t.csv
_dw_manifest waiting
assert strpos("`r(text)'", "1 manifest(s)") == 1
mata: _t_put("$D/a/notes.txt", "x")
quietly _dw_shell, cmd(git -C "$D/a" add notes.txt)
dw_commit_manifests, dryrun
assert r(n) == 1 & r(n_left) == 0 & "`r(commit)'" == "" & "`r(branch)'" == "work"
dw_commit_manifests, message(It's the "second" round, 100% done)
assert r(n) == 1 & strlen("`r(commit)'") == 40
assert "`r(file1)'" == "01/wrk/ed/t.csv.provenance.json"
quietly _dw_shell, cmd(git -C "$D/a" log -1 --format=%s --name-only)
assert `"`r(out1)'"' == `"It's the "second" round, 100% done"'
assert "`r(out3)'" == "01/wrk/ed/t.csv.provenance.json" & r(n) == 3
quietly _dw_shell, cmd(git -C "$D/a" diff --cached --name-only)
assert "`r(out1)'" == "notes.txt" & r(n) == 1
_dw_manifest waiting
assert "`r(text)'" == ""
di as result "META-01 PASS"

*------------------------------------------------------------------
* META-02. What a publisher and a reviewer need to know of the manifest
*------------------------------------------------------------------
_session state
_save 1 t.csv
local f "$D/teams/wrk/ed/t.csv"
local mine "$D/a/01/wrk/ed/t.csv.provenance.json"
_dw_manifest state "`f'"
assert "`r(status)'" == "not committed" & "`r(name)'" == "wrk/ed/t.csv"
dw_commit_manifests
_dw_manifest state "`f'"
assert "`r(status)'" == "same" & strlen("`r(commit)'") == 40
mata: _t_put("`mine'", ustrregexra(_t_get("`mine'"), char(34) + "sha256" + char(34) + ": " + char(34) + "[0-9a-f]{8}", char(34) + "sha256" + char(34) + ": " + char(34) + "00000000"))
_dw_manifest state "`f'"
assert "`r(status)'" == "differs"
foreach mode in reviewer producer {
    global dw_mode "`mode'"
    quietly dw_warnings, clear
    quietly dw_use, filename(t.csv) path("$D/teams/wrk/ed")
    _codes
    assert ("`r(codes)'" == "REVIEW_MANIFEST_DIFFERS") == ("`mode'" == "reviewer")
}
erase "`mine'"
_dw_manifest state "`f'"
assert "`r(status)'" == "missing"
_session state_plain noplaces
_file "$D/teams/wrk/ed/t.csv" 1
_dw_manifest state "$D/teams/wrk/ed/t.csv"
assert "`r(status)'" == ""
di as result "META-02 PASS"

*------------------------------------------------------------------
* TRANS-01. Without Z: a file waits; when Z: is back it gets its copy
*------------------------------------------------------------------
_session z
global dw_z_available "0"
global dwZDrive "$D/gone"
_save 1 t.csv
quietly dw_warnings, clear
dw_sync_places "$D/teams/wrk/ed"
assert "`r(status1)'" == "same"
_codes
assert "`r(codes)'" == "SAVE_NO_Z_COPY"
_run "$D/run.log" dw_sync_places "$D/teams/wrk/ed/none.csv"
assert r(rc) == 601
_codes
assert "`r(codes)'" == "FILE_NOT_FOUND SAVE_NO_Z_COPY" | "`r(codes)'" == "FILE_NOT_FOUND"
global dw_z_available "1"
global dwZDrive "$D/z"
dw_sync_places "$D/teams/wrk/ed"
assert "`r(made1)'" == "z" & "`r(record1)'" == "updated"
quietly _dw_json using "$D/a/01/wrk/ed/t.csv.provenance.json", keys(places.repo places.teams places.z)
assert "`r(v1)' `r(v2)' `r(v3)'" == "original copy copy"
di as result "TRANS-01 PASS"

*------------------------------------------------------------------
* EDGE-03. A name with a dollar sign or a backquote is said and left out, and
* the letter case of a path changes no record
*------------------------------------------------------------------
_session odd
_file "$D/teams/raw/n/a.csv" 1
mata: _t_put("$D/teams/raw/n/a" + char(36) + "b.csv", "id,v" + char(10))
mata: _t_put("$D/teams/raw/n/a" + char(96) + "b.csv", "id,v" + char(10))
_run "$D/run.log" dw_sync_places "$D/teams/raw/n", byhand(teams)
assert r(rc) == 459
_log_has "$D/run.log" "raw/n/a?b.csv"
assert "`r(found)'" == "1"
confirm file "$D/z/raw/n/a.csv"
mata: _t_put("$D/a/01/raw/n/a" + char(36) + "b.csv.provenance.json", "{}")
quietly dw_warnings, clear
dw_commit_manifests
assert r(n) == 1 & "`r(file1)'" == "01/raw/n/a.csv.provenance.json"
_codes
assert "`r(codes)'" == "MANIFEST_NOT_FINISHED"
if c(os) == "Windows" {
    _save 1 t.csv
    dw_commit_manifests
    dw_sync_places "$D/teams/wrk/ED"
    assert "`r(file1)'" == "wrk/ed/t.csv" & "`r(record1)'" == "same"
}
di as result "EDGE-03 PASS"

*------------------------------------------------------------------
* EDGE-04. What a file placed by hand settles, and what it does not
*------------------------------------------------------------------
_session settles
_file "$D/teams/raw/s/t.csv" 1
mata: _t_put("$D/teams/raw/s/t.csv.provenance.json", "{" + char(34) + "user" + char(34) + ": " + char(34) + "somebody" + char(34) + "}")
dw_sync_places "$D/teams/raw/s"
assert "`r(record1)'" == "updated"
dw_sync_places "$D/teams/raw/s/t.csv", byhand(teams)
assert "`r(record1)'" == "by hand"
erase "$D/teams/raw/s/t.csv"
erase "$D/teams/raw/s/t.csv.provenance.json"
dw_sync_places "$D/teams/raw/s", byhand(repo)
assert "`r(status1)'" == "deleted" & r(n_deleted) == 1
di as result "EDGE-04 PASS"

*------------------------------------------------------------------
* ENV-02. Git that does not answer is no finding of a run, and the records of
* another repository are not committed
*------------------------------------------------------------------
_session nogit
_save 1 t.csv
quietly _dw_shell, cmd(git -C "$D/a" checkout -q --orphan new)
_run "$D/run.log" dw_commit_manifests
assert r(rc) == 459
_log_has "$D/run.log" "no commit yet"
assert "`r(found)'" == "1"
_dw_files mkdir "$D/a/inner"
quietly _dw_shell, cmd(git -C "$D/a/inner" init -q)
global rootFolder "$D/a/inner"
_run "$D/run.log" dw_commit_manifests
assert r(rc) == 459
_log_has "$D/run.log" "does not set"
assert "`r(found)'" == "1"
_session nogit2
_save 1 t.csv
local mv = cond(c(os) == "Windows", "attrib -h .git && ren .git .git_away", "mv .git .git_away")
quietly _dw_shell, cmd(cd "$D/a" && `mv')
mata: _t_put("$D/a/.git", "gitdir: nowhere" + char(10))
quietly dw_warnings, clear
_dw_manifest waiting
assert "`r(text)'" == ""
_codes
assert "`r(codes)'" == ""
_dw_manifest state "$D/teams/wrk/ed/t.csv"
assert "`r(status)'" == "not known"
di as result "ENV-02 PASS"

foreach g in dw_mode dw_verbose rootFolder teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available TOP D {
    global `g' ""
}
di as result "test_dw_places.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
