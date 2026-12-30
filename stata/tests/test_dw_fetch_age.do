*! test_dw_fetch_age.do -- how old a frozen fetch is (#603).
*
* The parity cases fetch_age and publish_fetch_age check what the languages
* share; here are the messages, the forms the settings take, and which copy of
* a source is behind a file. Mirrors: r/tests/testthat/test-dw_fetch_age.R and
* python/tests/test_dw_fetch_age.py. The lines a run prints are in
* test_dw_run.do.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_fetch_age.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_debug CSO_RUN_DIR dw_fetch_max_age dw_fetch_max_spread dwZDrive dw_z_available {
    global `g' ""
}
global dw_verbose "0"
global D = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
global D "$D/cso_age_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
local lf "$D/run.log"
foreach s in raw/_apis/csv/_superseded wrk/s1 run {
    _dw_files mkdir "$D/`s'"
}
global teamsFolderCanonical "$D"
foreach g in teamsRawData teamsRawDataCanonical {
    global `g' "$D/raw"
}
foreach g in teamsWrkData teamsWrkDataCanonical {
    global `g' "$D/wrk"
}
global dw_records_dir "$D/records"
global dw_mode "producer"
global dw_apis_allowed "true"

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
* _ago <days>: r(at), the time that many days ago.
program define _ago, rclass
    args days
    quietly _dw_utc
    quietly _dw_iso_ms "`r(now)'"
    return local at = string(r(ms) - (`days') * 86400000 - 300000, "%tcCCYY-NN-DD!THH:MM:SS") + "Z"
end
* _copy <file> <value> <days>: a frozen copy fetched that long ago; r(sha).
program define _copy, rclass
    args name v days
    local f "$D/raw/_apis/csv/`name'"
    mata: _t_put(st_local("f"), "id,v" + char(10) + "a,`v'" + char(10))
    quietly _dw_sha256 using "`f'"
    local sha "`r(sha256)'"
    _ago `days'
    local t `"{"sha256": "`sha'", "user": "ana", "metadata": {"fetched_at": "`r(at)'"}}"'
    mata: _t_put(st_local("f") + ".provenance.json", st_local("t"))
    return local sha "`sha'"
end
* _behind <file> <sha>: a file to publish whose record names that input.
program define _behind
    args file sha
    local f "$D/wrk/s1/out.csv"
    mata: _t_put(st_local("f"), "id,v" + char(10) + "x,1" + char(10))
    quietly _dw_sha256 using "`f'"
    local t `"{"user": "ana", "sha256": "`r(sha256)'", "metadata": {"inputs": [{"file": "`file'", "sha256": "`sha'"}]}}"'
    mata: _t_put(st_local("f") + ".provenance.json", st_local("t"))
end
local publish `"dw_publish "$D/wrk/s1/out.csv", indicator(IND) vintage(2026) sector(s1)"'

* AGE-01. Is the age whole days, never negative, and unknown without a time?
_ago 3
local a "`r(at)'"
_ago 0
local b "`r(at)'"
_ago -5
_dw_fetch_age days "`a'" "`b'" "`r(at)'" "" "last week"
assert "`r(days1)' `r(days2)' `r(days3)'" == "3 0 0"
assert "`r(days4)'`r(days5)'" == ""

* AGE-02. Can the limit be one number, a number for each source, or not set?
foreach p in "|" "365|365" "csv 0|0" "uis 3 csv 12.5|12.5" "uis 1|" {
    gettoken set want : p, parse("|")
    if `"`p'"' == "|" local set ""
    global dw_fetch_max_age "`set'"
    _dw_fetch_age limits csv, fn(x)
    assert "`r(max_age)'" == subinstr("`want'", "|", "", 1)
    assert "`r(spread)'" == "90"
}

* AGE-03. Does a setting that is no number of days stop, by its name?
_copy k.csv 1 3
foreach bad in "-1" "csv year" "csv 365 uis" "x" {
    global dw_fetch_max_age "`bad'"
    _run "`lf'" dw_api_fetch csv, fetchkey(k)
    assert r(rc) == 198
    _log_has "`lf'" "The setting dw_fetch_max_age is not a number of days"
    assert r(found) == "1"
}
global dw_fetch_max_age ""
foreach bad in "-1" "1 2" "x" {
    global dw_fetch_max_spread "`bad'"
    _run "`lf'" dw_api_fetch csv, fetchkey(k)
    assert r(rc) == 198
    _log_has "`lf'" "The setting dw_fetch_max_spread is not a number of days"
    assert r(found) == "1"
}
global dw_fetch_max_spread ""

* AGE-04. Does the warning give the age, the limit and the way out, and is a copy as old as the limit not too old?
_copy k.csv 1 400
_copy same.csv 1 365
global dw_fetch_max_age "csv 365"
quietly dw_warnings, clear
_run "`lf'" dw_api_fetch csv, fetchkey(same)
assert r(rc) == 0 & 0$DW_WARN_N == 0
_run "`lf'" dw_api_fetch csv, fetchkey(k)
assert r(rc) == 0 & 0$DW_WARN_N == 1
assert "$DW_WARN1_code $DW_WARN1_level" == "FETCH_OLD warning"
_log_has "`lf'" "The frozen copy of csv/k is 400 days old, and the project's limit for csv is 365."
assert r(found) == "1"
_log_has "`lf'" "fetch it again with overwrite"
assert r(found) == "1"

* AGE-05. Does a run list a copy once, and say once that the dates are mixed?
global dw_fetch_max_age ""
_copy a.csv 11 400
_copy b.csv 12 100
_copy c.csv 13 1
quietly dw_warnings, clear
global CSO_RUN_DIR "$D/run"
foreach k in a a b c {
    _run "`lf'" dw_api_fetch csv, fetchkey(`k')
    assert r(rc) == 0
    if "`k'" == "b" {
        _log_has "`lf'" "fetched 300 days apart: a on "
        assert r(found) == "1"
    }
}
global CSO_RUN_DIR ""
mata: st_local("n", strofreal(rows(cat("$D/run/fetches.jsonl"))))
assert `n' == 3
assert 0$DW_WARN_N == 1 & "$DW_WARN1_code" == "FETCH_DATES_MIXED"

* AGE-06. Is the copy behind a file the one with its SHA-256, also one that was replaced?
_copy k.csv 2 5
local new "`r(sha)'"
_copy _superseded/k__20251101T000000Z__aaaaaaaa.csv 1 400
local old = upper("`r(sha)'")
global dw_fetch_max_age "365"
_behind k.csv `new'
quietly `publish'
assert `"`r(codes)'"' == ""
_behind "C:/somewhere/k.csv" `old'
quietly `publish'
assert `"`r(codes)'"' == "FETCH_OLD"
_behind k.csv `=substr("0" * 64, 1, 64)'
quietly `publish'
assert `"`r(codes)'"' == ""

* AGE-07. Is a publisher told how to accept, a producer only warned, and no other code accepted?
_copy k.csv 1 400
_behind k.csv `r(sha)'
quietly `publish'
assert `"`r(codes)'"' == "FETCH_OLD"
global dw_mode "publisher"
global dw_apis_allowed "false"
_run "`lf'" `publish'
assert r(rc) != 0
_log_has "`lf'" "acknowledge(FETCH_OLD)"
assert r(found) == "1"
quietly `publish' acknowledge(FETCH_OLD)
assert `"`r(codes)'"' == ""
foreach bad in "PUBLISH_COPIES_DIFFER" "FETCH_OLD x" {
    _run "`lf'" `publish' acknowledge(`bad')
    assert r(rc) == 198
    _log_has "`lf'" "cannot accept"
    assert r(found) == "1"
}

quietly dw_warnings, clear
display as result "PASS: how old a frozen fetch is."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
