*! test_dw_api_frozen.do -- a frozen fetch is checked against its record and the request.
*
* What a copy must be before dw_api_fetch reads it (#307, #607): the file its
* record describes, and the answer to this call. Also the records of before
* v0.21.0, the copies Stata cannot read, the record's request without
* credentials, and dw_save's order: the record, then the file's final name.
* The parity cases check what the languages share.
* Mirrors: r/tests/testthat/test-dw_api-frozen.R and
* python/tests/test_dw_api_frozen.py. No test touches the network.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_api_frozen.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug CSO_USER_ID CSO_RUN_DIR teamsRawData teamsRawDataCanonical dw_apis_allowed {
    global `g' ""
}
global dw_verbose "0"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso_frozen_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
local lf "`d'/run.log"
foreach s in src sandbox/_apis/csv sandbox/_apis/github_raw sandbox/_apis/http sandbox/_apis/wb canon/_apis/csv {
    _dw_files mkdir "`d'/`s'"
}
* One folder, so that no copy lacks its twin in the deposit; DET-07 and DET-08
* use two.
global teamsRawData "`d'/sandbox"
global teamsRawDataCanonical "`d'/sandbox"
global dw_mode "producer"
global dw_apis_allowed "true"
local nl = char(10)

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
    string scalar t
    fh = fopen(f, "r")
    t = fread(fh, 65536)
    fclose(fh)
    return(t)
}
end

* _copy <file> <metadata>: a copy of two rows with a record that holds
* <metadata> (JSON; ' is written for a double quote).
capture program drop _copy
program define _copy
    args f meta
    mata: _t_put(st_local("f"), "id,v" + char(10) + "004,1" + char(10) + "005,2.5" + char(10))
    _dw_sha256 using "`f'"
    local sha "`r(sha256)'"
    mata: _t_put(st_local("f") + ".provenance.json", subinstr("{'sha256': '`sha'', 'written_with': {'language': 'R'}, 'metadata': {" + st_local("meta") + "}}", "'", char(34)))
end

*------------------------------------------------------------------
* DET-01. the first call returns the copy read back, the same as every later call
*------------------------------------------------------------------
mata: _t_put("`d'/src/a.csv", "id,v`nl'004,1.0`nl'NA,2.5`nl'")
dw_api_fetch csv, fetchkey(c) url("`d'/src/a.csv")
assert "`r(status)'" == "fetched" & _N == 2 & v[2] == 2.5
tempfile first
quietly save "`first'"
dw_api_fetch csv, fetchkey(c) url("`d'/src/a.csv")
assert "`r(status)'" == "cache" & r(n_warnings) == 0
cf _all using "`first'"

*------------------------------------------------------------------
* ERR-01. a call that asks for something else stops and names the argument, in any mode
*------------------------------------------------------------------
_run "`lf'" dw_api_fetch csv, fetchkey(c) url("`d'/src/b.csv")
assert r(rc) == 459
_log_has "`lf'" "FETCH_REQUEST_DIFFERS"
assert r(found) == "1"
dw_warnings
assert r(n_stops) == 1 & "`r(stop_codes)'" == "FETCH_REQUEST_DIFFERS" & "`r(stop1_level)'" == "stop" & r(n_warnings) == 0
dw_api_fetch csv, fetchkey(c) url("`d'/src/b.csv") ignoreargs(url)
assert _N == 2 & r(n_warnings) == 0
_run "`lf'" dw_api_fetch csv, fetchkey(c) url("`d'/src/b.csv") ignoreargs(urll)
assert r(rc) == 198
_log_has "`lf'" "ignoreargs() names urll, which is not an argument of csv."
assert r(found) == "1"
* Nothing asked, nothing compared.
dw_api_fetch csv, fetchkey(c)
assert _N == 2
* A default that was not written out is part of the request.
_copy "`d'/sandbox/_apis/github_raw/g.csv" "'request': {'owner_repo': 'o/r', 'path': 'a.csv', 'ref': 'v1'}"
foreach m in producer reviewer {
    global dw_mode "`m'"
    _run "`lf'" dw_api_fetch github_raw, fetchkey(g) ownerrepo(o/r) path(a.csv)
    assert r(rc) == 459
    _log_has "`lf'" "ref: frozen v1, asked main"
    assert r(found) == "1"
    dw_api_fetch github_raw, fetchkey(g) ownerrepo(o/r) path(a.csv) ref(v1)
    assert _N == 2 & r(n_warnings) == 0
    * No path(): the file that is there is found.
    dw_api_fetch github_raw, fetchkey(g)
    assert _N == 2
}
global dw_mode "producer"

*------------------------------------------------------------------
* DET-02. no credential reaches the record, and a new one is not a new request
*------------------------------------------------------------------
_copy "`d'/sandbox/_apis/csv/s.csv" "'request': {'url': 'https://x.org/a.csv?api_key=<redacted>&y=1'}"
foreach k in one two {
    dw_api_fetch csv, fetchkey(s) url("https://x.org/a.csv?api_key=`k'&y=1")
    assert _N == 2 & r(n_warnings) == 0
}
_run "`lf'" dw_api_fetch csv, fetchkey(s) url("https://x.org/a.csv?api_key=three&y=2")
assert r(rc) == 459
_log_has "`lf'" "api_key=three"
assert r(found) == "0"

* Which names are credentials: the same lists in the tests of R and Python.
foreach n in token accessKey subscription-key providerKey X-Amz-Signature X-Amz-Credential api_key key sig access%5Fkey {
    _copy "`d'/sandbox/_apis/csv/n.csv" "'request': {'url': 'https://x.org/a?q=1&`n'=<redacted>#f'}"
    dw_api_fetch csv, fetchkey(n) url("https://x.org/a?q=1&`n'=ABC#f")
    assert _N == 2
}
foreach n in indicator author keyword design {
    _copy "`d'/sandbox/_apis/csv/n.csv" "'request': {'url': 'https://x.org/a?`n'=ABC'}"
    dw_api_fetch csv, fetchkey(n) url("https://x.org/a?`n'=ABC")
    _run "`lf'" dw_api_fetch csv, fetchkey(n) url("https://x.org/a?`n'=DEF")
    assert r(rc) == 459
}
local who = "user" + ":" + "p@ss"
_copy "`d'/sandbox/_apis/csv/n.csv" "'request': {'url': 'https://<redacted>@x.org/a@b'}"
dw_api_fetch csv, fetchkey(n) url("https://`who'@x.org/a@b")
assert _N == 2

*------------------------------------------------------------------
* DET-03. a dollar sign in a URL is kept: fetched, recorded, compared and shown as it is
*------------------------------------------------------------------
* What a second expansion would ask for is there too, with other data.
mata: _t_put("`d'/src/q" + char(36) + "zz.csv", "id,v`nl'1,1`nl'2,2`nl'3,3`nl'")
mata: _t_put("`d'/src/q.csv", "id,v`nl'1,1`nl'")
dw_api_fetch csv, fetchkey(dollar) url("`d'/src/q\$zz.csv")
assert "`r(status)'" == "fetched" & _N == 3
dw_api_fetch csv, fetchkey(dollar) url("`d'/src/q\$zz.csv")
assert "`r(status)'" == "cache" & _N == 3 & r(n_warnings) == 0
quietly _dw_json using "`d'/sandbox/_apis/csv/dollar.csv.provenance.json", keys(metadata.request.url)
mata: assert(strpos(st_global("r(v1)"), "q" + char(36) + "zz.csv") > 0)
quietly dw_warnings, clear
capture noisily dw_api_fetch csv, fetchkey(dollar) url("`d'/src/q.csv")
assert _rc == 459
capture noisily dw_api_fetch csv, fetchkey(dollar) url("u\$yy")
assert _rc == 459
quietly dw_warnings
mata: assert(strpos(st_global("r(stop2_message)"), "asked u" + char(36) + "yy.") > 0)
quietly dw_warnings, clear

*------------------------------------------------------------------
* ERR-02. a github_raw key is taken, whatever the type of the file
*------------------------------------------------------------------
_copy "`d'/sandbox/_apis/github_raw/typ.csv" "'request': {'owner_repo': 'o/r', 'path': 'a.csv', 'ref': 'main'}"
_run "`lf'" dw_api_fetch github_raw, fetchkey(typ) ownerrepo(o/r) path(b.json)
assert r(rc) == 459
_log_has "`lf'" "path: frozen a.csv, asked b.json"
assert r(found) == "1"
_run "`lf'" dw_api_fetch github_raw, fetchkey(typ) ownerrepo(o/r) path(b.tsv) overwrite
assert r(rc) == 198
_log_has "`lf'" "is frozen as .csv, and this call asks for a .tsv."
assert r(found) == "1"

*------------------------------------------------------------------
* DET-04. overwrite replaces a copy that is in the deposit only
*------------------------------------------------------------------
global teamsRawDataCanonical "`d'/canon"
quietly dw_api_fetch csv, fetchkey(dep) url("`d'/src/a.csv")
foreach x in "" ".provenance.json" {
    confirm file "`d'/canon/_apis/csv/dep.csv`x'"
    erase "`d'/sandbox/_apis/csv/dep.csv`x'"
}
dw_api_fetch csv, fetchkey(dep) url("`d'/src/a.csv") overwrite
assert "`r(status)'" == "fetched" & _N == 2
confirm file "`d'/sandbox/_apis/csv/dep.csv"

*------------------------------------------------------------------
* DET-05. a copy the deposit does not have, or has in another version, is read with a warning
*------------------------------------------------------------------
local mine "`d'/sandbox/_apis/csv/nd.csv"
local theirs "`d'/canon/_apis/csv/nd.csv"
dw_api_fetch csv, fetchkey(nd) url("`d'/src/a.csv")
assert "`r(status)'" == "fetched" & r(n_warnings) == 0
* As before v0.22.0, when a fetch in Stata wrote to the sandbox only.
erase "`theirs'"
erase "`theirs'.provenance.json"
dw_api_fetch csv, fetchkey(nd)
assert "`r(status)'" == "cache" & "`r(warning_codes)'" == "FETCH_NOT_DEPOSITED"
assert strpos("`r(warning1_message)'", "the deposit does not have it") > 0
foreach x in "" ".provenance.json" {
    copy "`mine'`x'" "`theirs'`x'"
}
dw_api_fetch csv, fetchkey(nd)
assert r(n_warnings) == 0
* Other line endings are not other data.
mata: _t_put(st_local("theirs"), subinstr(subinstr(_t_get(st_local("mine")), char(13), ""), char(10), char(13) + char(10)))
dw_api_fetch csv, fetchkey(nd)
assert r(n_warnings) == 0
mata: _t_put(st_local("theirs"), "id,v`nl'004,9`nl'")
dw_api_fetch csv, fetchkey(nd)
assert "`r(warning_codes)'" == "FETCH_NOT_DEPOSITED"
assert strpos("`r(warning1_message)'", "the deposit's is another one, fetched at ") > 0
assert strpos("`r(warning1_fix)'", "with the folder _superseded; or, if the deposit's copy is the right one") > 0
* A reviewer reads the deposit's copy; with none there, the local one, and is told.
erase "`theirs'"
erase "`theirs'.provenance.json"
global dw_mode "reviewer"
dw_api_fetch csv, fetchkey(nd)
assert "`r(warning_codes)'" == "USE_LOCAL_COPY FETCH_NOT_DEPOSITED"
global dw_mode "producer"
global teamsRawDataCanonical "`d'/sandbox"
dw_api_fetch csv, fetchkey(nd)
assert r(n_warnings) == 0

*------------------------------------------------------------------
* ERR-03. a copy that is not the file of its record stops; other line endings, and no record, do not
*------------------------------------------------------------------
local f "`d'/sandbox/_apis/csv/e.csv"
_copy "`f'" "'request': {}"
mata: _t_put("`f'", "id,v" + char(13) + char(10) + "004,1" + char(13) + char(10) + "005,2.5" + char(13) + char(10))
dw_api_fetch csv, fetchkey(e)
assert _N == 2 & r(n_warnings) == 0
mata: _t_put("`f'", "id,v`nl'004,9`nl'")
quietly dw_warnings, clear
_run "`lf'" dw_api_fetch csv, fetchkey(e)
assert r(rc) == 459
dw_warnings
assert "`r(stop1_code)'" == "FETCH_COPY_CHANGED" & "`r(stop1_fetched_with)'" == "R"
erase "`f'.provenance.json"
dw_api_fetch csv, fetchkey(e)
assert _N == 1 & "`r(warning_codes)'" == "FETCH_NO_RECORD"

*------------------------------------------------------------------
* DET-06. records from before v0.21.0 are compared when they can be
*------------------------------------------------------------------
local f "`d'/sandbox/_apis/csv/o.csv"
* Stata's own form, one line of text; then R's, an object.
foreach args in "'url=https://x.org/a.csv'" "{'url': 'https://x.org/a.csv'}" {
    _copy "`f'" "'fetch_args': `args'"
    dw_api_fetch csv, fetchkey(o) url("https://x.org/a.csv")
    assert _N == 2 & r(n_warnings) == 0 & r(n_notes) == 0
    _run "`lf'" dw_api_fetch csv, fetchkey(o) url("https://x.org/b.csv")
    assert r(rc) == 459
}
_copy "`d'/sandbox/_apis/github_raw/o.csv" "'fetch_args': 'owner_repo=o/r, ref=main, path=a.csv'"
dw_api_fetch github_raw, fetchkey(o) ownerrepo(o/r) path(a.csv)
assert _N == 2 & r(n_notes) == 0
* A default the old record left out.
_copy "`d'/sandbox/_apis/github_raw/o.csv" "'fetch_args': {'owner_repo': 'o/r', 'path': 'a.csv'}"
dw_api_fetch github_raw, fetchkey(o) ownerrepo(o/r) path(a.csv)
assert _N == 2 & r(n_notes) == 0
* Options of another language, and a record without the arguments: said, not stopped.
_copy "`f'" "'request': {'url': 'https://x.org/a.csv', 'r:skip': '2'}"
dw_api_fetch csv, fetchkey(o) url("https://x.org/a.csv")
assert "`r(note_codes)'" == "FETCH_REQUEST_NOT_COMPARED"
assert strpos("`r(note1_message)'", "skip") > 0
_copy "`f'" "'api': 'csv'"
global dw_mode "reviewer"
dw_api_fetch csv, fetchkey(o) url("https://x.org/a.csv")
assert "`r(warning_codes)'" == "FETCH_REQUEST_NOT_COMPARED"
global dw_mode "producer"

*------------------------------------------------------------------
* ERR-04. the copies Stata cannot read stop, say why, and nothing is fetched
*------------------------------------------------------------------
mata: _t_put("`d'/sandbox/_apis/http/h.txt", "one`nl'")
_run "`lf'" dw_api_fetch http, fetchkey(h)
assert r(rc) == 198
_log_has "`lf'" "is text (.txt), and Stata reads tables only."
assert r(found) == "1"
foreach e in rds pkl {
    mata: _t_put("`d'/sandbox/_apis/wb/old_`e'.`e'", "x")
    _run "`lf'" dw_api_fetch wb, fetchkey(old_`e')
    assert r(rc) == 198
    _log_has "`lf'" "the format `=cond("`e'" == "rds", "R", "Python")' used before v0.21.0"
    assert r(found) == "1"
}
* Two copies under one key: the call has to say which.
_copy "`d'/sandbox/_apis/github_raw/two.csv" "'request': {}"
_copy "`d'/sandbox/_apis/github_raw/two.tsv" "'request': {}"
_run "`lf'" dw_api_fetch github_raw, fetchkey(two)
assert r(rc) == 198
_log_has "`lf'" "has more than one frozen copy: two.csv, two.tsv."
assert r(found) == "1"
dw_api_fetch github_raw, fetchkey(two) ext(csv)
assert _N == 2

*------------------------------------------------------------------
* DET-07. a caller's metadata() is kept; the toolkit's keys are not replaced
*------------------------------------------------------------------
_run "`lf'" dw_api_fetch csv, fetchkey(m) url("`d'/src/a.csv") metadata("my_note hello there; api other")
assert r(rc) == 0
_log_has "`lf'" "metadata() key api is set by the toolkit"
assert r(found) == "1"
quietly _dw_json using "`d'/sandbox/_apis/csv/m.csv.provenance.json", keys(metadata.my_note metadata.api) under(metadata.request)
assert "`r(v1)'" == "hello there" & "`r(v2)'" == "csv" & `"`r(under)'"' == `""url""'

*------------------------------------------------------------------
* DET-08. dw_save: the current file name, and a failed save puts the old record back
*------------------------------------------------------------------
clear
quietly set obs 2
gen id = _n
* src has no place in the deposit, which stops a producer's save.
global dw_mode ""
quietly dw_save, filename(s.dta) path("`d'/src") idvars(id)
assert "`c(filename)'" == "`d'/src/s.dta" & c(changed) == 0
quietly dw_save, filename(s.csv) path("`d'/src") idvars(id)
quietly _dw_sha256 using "`d'/src/s.csv"
local file "`r(sha256)'"
quietly _dw_sha256 using "`d'/src/s.csv.provenance.json"
local record "`r(sha256)'"
quietly replace id = id + 1
* Another program holds the file: a Java stream with a lock.
if c(os) == "Windows" & c(stata_version) >= 17 {
    global T_HOLD "`d'/src/s.csv"
    java: java.io.RandomAccessFile _tf = new java.io.RandomAccessFile(com.stata.sfi.Macro.getGlobal("T_HOLD"), "rw"); java.nio.channels.FileLock _tl = _tf.getChannel().lock();
    _run "`lf'" dw_save, filename(s.csv) path("`d'/src") idvars(id) overwrite force
    local rc = r(rc)
    java: _tl.release(); _tf.close();
    assert `rc' != 0
    _log_has "`lf'" "[cso_toolkit.dw_save] Could not write"
    assert r(found) == "1"
    quietly _dw_sha256 using "`d'/src/s.csv.provenance.json"
    assert "`r(sha256)'" == "`record'"
    global T_HOLD ""
}
quietly dw_save, filename(s.csv) path("`d'/src") idvars(id) overwrite force
quietly _dw_sha256 using "`d'/src/s.csv"
assert "`r(sha256)'" != "`file'"

quietly dw_warnings, clear
foreach g in dw_mode dw_verbose teamsRawData teamsRawDataCanonical dw_apis_allowed {
    global `g' ""
}
display as result "PASS: a frozen fetch is checked against its record and the request."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
