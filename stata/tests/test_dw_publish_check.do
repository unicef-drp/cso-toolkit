*! test_dw_publish_check.do -- publisher mode, and the check of the two places (#604).
*
* The parity cases publish_check and publish_report compare the answers of
* the three languages. Here: r(), the kept record, the report, each stop,
* names with a space, and what a publisher's session may not do.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_publish_check.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
foreach g in dw_mode dw_apis_allowed dw_verbose dw_debug CSO_RUN_DIR dw_records_dir projectFolder network_root zDrive teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_frozen_root dw_url_allowlist {
    global `g' ""
}
global dw_verbose "0"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
global T "`d'/cso pub_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"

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
    string colvector L
    L = cat(f)
    return(invtokens(L', char(10)) + char(10))
}
real scalar _t_line(string scalar f, string scalar line) return(anyof(cat(f), line))
end

* _project <n>: a project with a file and its record in the deposit and on Z:.
* Leaves $D (its folder), $X (the deposit's file), $Z (the copy on Z:),
* $R (the publication record) and $M (the report).
capture program drop _project
program define _project
    args n
    global D "$T/`n'"
    foreach s in "teams/wrk/s1/sub a" teams/raw "z/wrk" "sand/s1/sub a" {
        _dw_files mkdir "$D/`s'"
    }
    global teamsFolderCanonical "$D/teams"
    global teamsWrkData "$D/teams/wrk"
    global teamsWrkDataCanonical "$D/teams/wrk"
    global teamsRawData "$D/teams/raw"
    global teamsRawDataCanonical "$D/teams/raw"
    global dwZDrive "$D/z"
    global dw_z_available "true"
    global dw_records_dir "$D/records"
    global dw_mode "producer"
    clear
    quietly set obs 1
    generate str1 id = "a"
    generate v = 1
    dw_save, filename(x.csv) path("$D/teams/wrk/s1/sub a") idvars(id)
    global X "$D/teams/wrk/s1/sub a/x.csv"
    global Z "$D/z/wrk/s1/sub a/x.csv"
    global R "$D/records/s1/publish/sub a/x.csv.json"
    global M "$D/records/s1/report_publisher.md"
end
* _line <text>: the report has this line.
capture program drop _line
program define _line
    mata: st_local("ok", strofreal(_t_line(st_global("M"), st_local("0"))))
    if !`ok' {
        type "$M"
        di as error `"not in the report: `0'"'
        exit 9
    }
end
* _stopped <code> <text>: a publisher stops and keeps the check; a producer is warned.
capture program drop _stopped
program define _stopped
    args code text
    global dw_mode "publisher"
    capture dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
    assert _rc == 459
    quietly dw_warnings
    local n = r(n_stops)
    assert "`r(stop`n'_code)'" == "`code'"
    assert strpos(`"`r(stop`n'_message)'"', "`text'") > 0
    _dw_json using "$R", keys(decision codes codes[1] problems)
    assert r(ok) & "`r(v1)'" == "stopped" & "`r(v3)'" == "`code'" & "`r(v4)'" != "0"
    _line **Decision:** stopped: `code'
    global dw_mode "producer"
    capture confirm file "$X"
    if !_rc {
        dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
        assert "`r(status)'" == "dry_run" & "`r(decision)'" == "stopped" & "`r(codes)'" == "`code'"
        assert "`r(warning_codes)'" == "`code'" & "`r(report)'" == ""
    }
end

*------------------------------------------------------------------
* PUB-01. a file in both places with its record is ready
*------------------------------------------------------------------
_project 1
global dw_mode "publisher"
dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
assert "`r(status)'" == "dry_run" & "`r(decision)'" == "ready" & "`r(codes)'" == "" & r(n_warnings) == 0
assert "`r(report)'" == "$M"
local sha "`r(sha256)'"
_dw_sha256 using "$X"
assert "`r(sha256)'" == "`sha'"
_dw_json using "$R", keys(format file folder decision codes same record_describes_file review sha256 z.record problems submitted dry_run written_with.language)
assert r(ok)
assert "`r(v1)'" == "dw_publish.record/1" & "`r(v2)'" == "sub a/x.csv" & "`r(v3)'" == "s1" & "`r(v4)'" == "ready"
assert "`r(v5)'" == "0" & "`r(v6)'" == "yes" & "`r(v7)'" == "yes" & "`r(v8)'" == "no review found" & "`r(v9)'" == "`sha'"
assert "`r(v10)'" == "found" & "`r(v11)'" == "0" & "`r(t12)'" == "false" & "`r(t13)'" == "true" & "`r(v14)'" == "Stata"
_line # Publisher's report: s1
_line **Decision:** ready
_line **Script rerun:** no (the check reads the two places)
_line | sub a/x.csv | `=substr("`sha'", 1, 12)' | found | found | found | found | yes |
_line - sub a/x.csv: no review found
_line - sub a/x.csv: not submitted (dry run); indicator U5MR, vintage 2025, sector hva, endpoint helix
_line Nothing.
* The same answer by the path on Z:, with backslashes, and by the path in the project.
dw_publish "`=subinstr("$Z", "/", "\", .)'", indicator(U5MR) vintage(2025) sector(hva)
assert "`r(decision)'" == "ready" & "`r(sha256)'" == "`sha'"
global teamsWrkData "$D/sand"
dw_publish "$D/sand/s1/sub a/x.csv", indicator(U5MR) vintage(2025) sector(hva)
assert "`r(decision)'" == "ready" & "`r(sha256)'" == "`sha'"
* Nothing is written in the two places.
foreach s in teams z {
    _dw_files list "$D/`s'"
    assert r(n) == 2
}
di as result "PUB-01 PASS"

*------------------------------------------------------------------
* PUB-02. only a publisher submits, and the submission is not there yet
*------------------------------------------------------------------
global teamsWrkData "$D/teams/wrk"
global dw_mode "producer"
capture dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva) live
assert _rc == 459
quietly dw_warnings
assert "`r(stop`r(n_stops)'_code)'" == "NETWORK_NOT_ALLOWED"
global dw_mode "publisher"
capture dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva) live
assert _rc == 498
di as result "PUB-02 PASS"

*------------------------------------------------------------------
* PUB-03. what is missing or different stops a publisher
*------------------------------------------------------------------
_project 2
erase "$Z"
_stopped PUBLISH_FILE_MISSING "s1/sub a/x.csv is not on Z:"
_project 3
erase "$X"
_stopped PUBLISH_FILE_MISSING "s1/sub a/x.csv is not in the deposit"
_project 4
erase "$Z.provenance.json"
_stopped PUBLISH_RECORD_MISSING "the record of s1/sub a/x.csv is not on Z:"
_project 5
mata: _t_put(st_global("Z"), "changed")
_stopped PUBLISH_COPIES_DIFFER "different versions of s1/sub a/x.csv"
_project 6
global dw_z_available "false"
_stopped PUBLISH_NOT_CHECKED "Z: cannot be reached"
* The first code stops, and the message names both.
_project 7
erase "$Z"
erase "$Z.provenance.json"
global dw_mode "publisher"
capture dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
assert _rc == 459
quietly dw_warnings
assert strpos(`"`r(stop`r(n_stops)'_message)'"', "is not on Z:; the record of") > 0
_line **Decision:** stopped: PUBLISH_FILE_MISSING, PUBLISH_RECORD_MISSING
_line - PUBLISH_FILE_MISSING: s1/sub a/x.csv is not on Z:. Who can settle it: a reviewer's run, or the producer.
di as result "PUB-03 PASS"

*------------------------------------------------------------------
* PUB-04. the mark of a copy that a review added is not a difference
*------------------------------------------------------------------
_project 8
mata: t = _t_get(st_global("Z") + ".provenance.json")
mata: _t_put(st_global("Z") + ".provenance.json", "{" + char(34) + "z_copy" + char(34) + ": {" + char(34) + "what" + char(34) + ": 1}," + substr(t, strpos(t, "{") + 1, .))
global dw_mode "publisher"
dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
assert "`r(decision)'" == "ready"
mata: _t_put(st_global("Z") + ".provenance.json", subinstr(t, "Stata", "Other"))
_stopped PUBLISH_COPIES_DIFFER "different records of s1/sub a/x.csv"
di as result "PUB-04 PASS"

*------------------------------------------------------------------
* PUB-05. no Z: in the profile; one that is named and not there; no place
*------------------------------------------------------------------
_project 9
global dwZDrive ""
global dw_z_available ""
global dw_mode "publisher"
dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
assert "`r(decision)'" == "ready"
local sha "`r(sha256)'"
_line | sub a/x.csv | `=substr("`sha'", 1, 12)' | found | found | no Z: | no Z: | no Z: |
global network_root "Z:/"
_stopped PUBLISH_NOT_CHECKED "Z: cannot be reached"
global network_root ""
mata: _t_put(st_global("D") + "/alone.csv", "a")
global dw_mode "publisher"
capture dw_publish "$D/alone.csv", indicator(U5MR) vintage(2025) sector(hva)
assert _rc == 459
capture dw_publish "$D/none.csv", indicator(U5MR) vintage(2025) sector(hva)
assert _rc == 601
global dw_records_dir ""
dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
assert "`r(report)'" == "" & "`r(decision)'" == "ready"
di as result "PUB-05 PASS"

*------------------------------------------------------------------
* PUB-06. the review of this version, and a record that is not of its file
*------------------------------------------------------------------
_project 10
global dw_mode "reviewer"
global teamsWrkData "$D/sand"
clear
quietly set obs 1
generate str1 id = "a"
generate v = 1
dw_save, filename(x.csv) path("$D/sand/s1/sub a") idvars(id)
_dw_current_user me
global dw_mode "publisher"
dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
_line - sub a/x.csv: same, by `me'
mata: _t_put(st_global("X"), "id,v" + char(10) + "a,9" + char(10))
mata: _t_put(st_global("Z"), "id,v" + char(10) + "a,9" + char(10))
dw_publish "$X", indicator(U5MR) vintage(2025) sector(hva)
assert "`r(decision)'" == "ready"
_line - sub a/x.csv: of another version, by `me'
_line ## Records that do not describe their file
di as result "PUB-06 PASS"

*------------------------------------------------------------------
* PUB-07. a publisher writes no data and reaches no network
*------------------------------------------------------------------
_project 11
global dw_mode "publisher"
global dw_apis_allowed "true"
global dw_frozen_root "$D/frozen"
global dw_url_allowlist "^https://example\.org/"
dw_use, filename("$X")
assert _N == 1 & v[1] == 1
capture dw_save, filename(n.csv) path("$D/teams/wrk/s1") idvars(id)
assert _rc == 459
capture confirm file "$D/teams/wrk/s1/n.csv"
assert _rc
capture dw_download_raw "https://example.org/a.zip", to("a.zip")
assert _rc == 459
capture dw_use, filename("https://example.org/a.csv")
assert _rc == 459
capture dw_require_no_api
assert _rc == 459
capture dw_api_fetch csv, fetchkey(none) url("https://example.org/a.csv")
assert _rc == 459
capture dw_api_fetch csv, fetchkey(none) url("https://example.org/a.csv") overwrite
assert _rc == 459
capture dw_set_collaboration single-producer, root("$D")
assert _rc == 459
dw_stage "$X"
assert "`r(status)'" == "not_reviewer"
capture dw_run
assert _rc == 459
di as result "PUB-07 PASS"

*------------------------------------------------------------------
* PUB-08. an unknown mode stops each command that asks for the mode
*------------------------------------------------------------------
global dw_mode "reviewr"
capture dw_use, filename("$X")
assert _rc == 198
capture dw_save, filename(n.csv) path("$D/teams/wrk/s1") idvars(id)
assert _rc == 198
capture dw_stage "$X"
assert _rc == 198
capture dw_publish "$X", indicator(a) vintage(b) sector(c)
assert _rc == 198
capture dw_api_fetch csv, fetchkey(none) url("https://example.org/a.csv")
assert _rc == 198
capture dw_run
assert _rc == 198
global dw_mode ""
dw_use, filename("$X")
di as result "PUB-08 PASS"

di as result "test_dw_publish_check.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
