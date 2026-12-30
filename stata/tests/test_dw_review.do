*! test_dw_review.do -- a reviewer's dw_save checks the file against the deposit.
*
* Mirrors r/tests/testthat/test-dw_review.R and python/tests/test_dw_review.py:
* in reviewer mode dw_save writes to the sandbox and then says whether the
* file is the same as the deposited file of the same place (same, same rows,
* differs, not deposited, not checked). With $dw_records_dir it keeps one
* review file per folder, <dw_records_dir>/<folder>/review.yml, naming the
* producer and the reviewer of each file, the same bytes R and Python write.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_review.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
global dw_mode ""

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_dw_review_`stamp'"
foreach f in "" /dep /dep/gn /dep/gn/sub /sb /sb/gn /sb/gn/sub /raw_dep /raw_sb /plain {
    capture mkdir "`d'`f'"
}
global W "`d'"
global teamsWrkData          "`d'/sb"
global teamsWrkDataCanonical "`d'/dep"
global dw_records_dir        "`d'/rec"
global dw_mode "reviewer"
global dw_verbose 1

program define _x
    clear
    quietly set obs 3
    gen str3 REF_AREA = word("AAA BBB CCC", _n)
    gen int TIME_PERIOD = 2020
    gen double OBS_VALUE = _n + 0.5
end

* _put <file> <line> [<line> ...]: write the lines, LF ended, as bytes.
program define _put
    gettoken f 0 : 0
    local n 0
    while `"`0'"' != "" {
        gettoken ln 0 : 0
        local ++n
        local l`n' `"`ln'"'
    }
    mata: _tst_put(st_local("f"), strtoreal(st_local("n")))
end

mata:
void _tst_put(string scalar f, real scalar n)
{
    real scalar fh, i
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    for (i = 1; i <= n; i++) fwrite(fh, st_local("l" + strofreal(i)) + char(10))
    fclose(fh)
}
string scalar _tst_bytes(string scalar f)
{
    real scalar fh
    string scalar s, b
    fh = fopen(f, "r")
    s = ""
    while ((b = fread(fh, 65536)) != J(0, 0, "")) s = s + b
    fclose(fh)
    return(s)
}
end

* _record <deposited file> <rows> [<user>]: the record a producer's dw_save leaves.
program define _record
    args f rows user
    if "`user'" == "" local user "alice"
    quietly _dw_sha256 using "`f'"
    _put "`f'.provenance.json" `"{"sha256": "`r(sha256)'", "user": "`user'", "isid": ["REF_AREA", "TIME_PERIOD"], "schema": {"rows": `rows'}}"'
end

* _copy <from> <to>: the same bytes.
program define _copy
    args from to
    capture erase "`to'"
    copy "`from'" "`to'"
end

* _has <file> <text>: the file holds the text.
program define _has
    args f text
    mata: st_local("found", strofreal(sum(strpos(cat(st_local("f")), st_local("text")) :> 0) > 0))
    if !`found' {
        di as error `"not found in `f': `text'"'
        type `"`f'"'
        exit 9
    }
end

* _seq <file> <line> [<line> ...]: the file holds these lines, one after
* the other; _end <file> <line> [...]: they are the file's last lines.
program define _seq
    gettoken f 0 : 0
    _tst_lines `0'
    mata: _tst_seq(st_local("f"), strtoreal(st_local("n")), 0)
end
program define _end
    gettoken f 0 : 0
    _tst_lines `0'
    mata: _tst_seq(st_local("f"), strtoreal(st_local("n")), 1)
end
program define _tst_lines
    local n 0
    while `"`0'"' != "" {
        gettoken ln 0 : 0
        local ++n
        c_local l`n' `"`ln'"'
    }
    c_local n `n'
end

mata:
void _tst_seq(string scalar f, real scalar n, real scalar atend)
{
    string colvector L, want
    real scalar i, ok
    L = cat(f)
    want = J(n, 1, "")
    for (i = 1; i <= n; i++) want[i] = st_local("l" + strofreal(i))
    ok = 0
    for (i = (atend ? rows(L) - n + 1 : 1); i >= 1 & i <= rows(L) - n + 1; i++) {
        if (L[|i \ i + n - 1|] == want) ok = 1
        if (ok | atend) break
    }
    if (!ok) {
        printf("{err}not found in %s, %s:{txt}\n", f, (atend ? "as its last lines" : "one after the other"))
        for (i = 1; i <= n; i++) printf("  %s\n", subinstr(subinstr(subinstr(want[i], "{", char(1)), "}", "{c )-}"), char(1), "{c -(}"))
        stata("type " + char(96) + char(34) + f + char(34) + char(39))
        _error(9)
    }
}
end

local head "REF_AREA,TIME_PERIOD,OBS_VALUE"
local rv "$W/rec/gn/review.yml"
local me : env USERNAME
foreach v in LOGNAME USER LNAME {
    if `"`me'"' == "" local me : env `v'
}
if `"`me'"' == "" local me `"`c(username)'"'

*---------------------------------------------------------------------
* META-01. The same file as the deposit: same, with the producer and the reviewer
*---------------------------------------------------------------------
_x
dw_save, filename(same.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD) noreview
assert "`r(review)'" == ""
capture confirm file "`rv'"
assert _rc != 0
_copy "$W/sb/gn/same.csv" "$W/dep/gn/same.csv"
_record "$W/dep/gn/same.csv" 3
_run "$W/same.log" dw_save, filename(same.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
_x
dw_save, filename(same.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "same"
assert `"`r(review_file)'"' != ""
_log_has "$W/same.log" "review: gn/same.csv is the same as the deposit, byte for byte (deposited by alice)"
assert "`r(found)'" == "1"
_has "`rv'" "verdict: reproduces"
_has "`rv'" `"  "same.csv":"'
_has "`rv'" "    status: same"
_has "`rv'" `"    producer: "alice""'
_has "`rv'" `"    reviewer: "`me'""'
_has "`rv'" "not_rerun: []"
* The data in memory is what it was.
assert _N == 3 & OBS_VALUE[2] == 2.5
di as result "PASS 1: same, with the producer and the reviewer"

*---------------------------------------------------------------------
* META-02. Other bytes, same rows: same rows; other rows: differs, with the counts
*---------------------------------------------------------------------
_put "$W/dep/gn/rows.csv" "`head'" "CCC,2020,3.5" "AAA,2020,1.5" "BBB,2020,2.5"
_record "$W/dep/gn/rows.csv" 3
_put "$W/dep/gn/diff.csv" "`head'" "AAA,2020,1.5" "BBB,2020,9" "DDD,2020,4.5"
_record "$W/dep/gn/diff.csv" 3
_x
dw_save, filename(rows.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "same rows"
assert _N == 3 & REF_AREA[3] == "CCC"
global dw_verbose 0
_run "$W/diff.log" dw_save, filename(diff.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
global dw_verbose 1
* What does not reproduce is said always, also when dw_save is quiet.
_log_has "$W/diff.log" "review: gn/diff.csv DIFFERS from the deposit: 1 rows added, 1 removed, 1 changed (deposited by alice)"
assert "`r(found)'" == "1"
_has "`rv'" "verdict: differs"
_has "`rv'" "    status: same rows"
_has "`rv'" "    rows: {added: 0, removed: 0, changed: 0}"
_has "`rv'" "    rows: {added: 1, removed: 1, changed: 1}"
* The same rows with a column more, or a column less: differs, never "same rows".
_put "$W/dep/gn/cols.csv" "`head'" "CCC,2020,3.5" "AAA,2020,1.5" "BBB,2020,2.5"
_record "$W/dep/gn/cols.csv" 3
_x
gen str1 NOTE = "x"
_run "$W/cols.log" dw_save, filename(cols.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
_log_has "$W/cols.log" "review: gn/cols.csv DIFFERS from the deposit: 0 rows added, 0 removed, 0 changed; 1 columns added, 0 removed (deposited by alice)"
assert "`r(found)'" == "1"
_has "`rv'" "    columns: {added: 1, removed: 0}"
_put "$W/dep/gn/cols.csv" "`head',NOTE" "CCC,2020,3.5,z" "AAA,2020,1.5,x" "BBB,2020,2.5,y"
_record "$W/dep/gn/cols.csv" 3
_x
dw_save, filename(cols.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "differs"
_has "`rv'" "    rows: {added: 0, removed: 0, changed: 0}"
_has "`rv'" "    columns: {added: 0, removed: 1}"
* With nothing but the keys in common dw_compare has no value to compare:
* the file differs, and the rows are not counted (R and Python count them).
_x
drop OBS_VALUE
dw_save, filename(cols.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "differs"
_put "$W/dep/gn/cols.csv" "`head',NOTE" "CCC,2020,3.5,z" "AAA,2020,1.5,x" "BBB,2020,2.5,y"
_x
dw_save, filename(cols.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
_has "`rv'" "    columns: {added: 0, removed: 1}"
* The entry is read back with its columns when another file is saved, and kept.
_x
dw_save, filename(rows.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
_has "`rv'" "    columns: {added: 0, removed: 1}"
* The same columns again: same rows, and no columns line.
_put "$W/dep/gn/cols.csv" "`head'" "CCC,2020,3.5" "AAA,2020,1.5" "BBB,2020,2.5"
_record "$W/dep/gn/cols.csv" 3
_x
dw_save, filename(cols.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "same rows"
mata: st_local("nc", strofreal(sum(strpos(cat(st_local("rv")), "columns:") :> 0)))
assert `nc' == 0
di as result "PASS 2: same rows, and differs with the counts and the columns"

*---------------------------------------------------------------------
* META-03. A file that is not in the deposit, and deposited files that were not rerun
*---------------------------------------------------------------------
_put "$W/dep/gn/sub/later.csv" "`head'" "AAA,2020,1.5"
_record "$W/dep/gn/sub/later.csv" 1
_put "$W/dep/gn/later.csv" "`head'" "AAA,2020,1.5"
_record "$W/dep/gn/later.csv" 1
_x
dw_save, filename(new.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "not deposited"
_has "`rv'" `"  "new.csv":"'
_has "`rv'" "    status: not deposited"
_has "`rv'" "    deposited: {sha256: null, rows: null, at: null}"
* later.csv, beside the files rerun, was not rerun; sub, a part of the
* folder that no entry is in, is not covered (#580).
_seq "`rv'" "covers:" `"  - ".""' "not_covered:" `"  - "sub""' "files:"
_end "`rv'" "not_rerun:" `"  - "later.csv""'
* Once they are rerun they have entries, with their place under the folder as their key.
foreach where in "$W/sb/gn/sub" "$W/sb/gn" {
    _x
    quietly keep in 1
    dw_save, filename(later.csv) path("`where'") idvars(REF_AREA TIME_PERIOD)
    assert inlist("`r(review)'", "same", "same rows")
}
_has "`rv'" `"  "sub/later.csv":"'
_seq "`rv'" "covers:" `"  - ".""' `"  - "sub""' "not_covered: []" "files:"
_end "`rv'" "not_rerun: []"
di as result "PASS 3: not deposited, and not rerun"

*---------------------------------------------------------------------
* META-04. A deposited file without a provenance record is hashed, up to a size
*---------------------------------------------------------------------
_copy "$W/sb/gn/same.csv" "$W/dep/gn/norecord.csv"
_x
dw_save, filename(norecord.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "same"
_has "`rv'" `"  "norecord.csv":"'
global dw_review_hash_max 5
_run "$W/nocheck.log" dw_save, filename(norecord.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
global dw_review_hash_max ""
_log_has "$W/nocheck.log" "review: gn/norecord.csv was NOT CHECKED"
assert "`r(found)'" == "1"
_has "`rv'" "    status: not checked"
_has "`rv'" "verdict: differs"
_x
dw_save, filename(norecord.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "same"
di as result "PASS 4: a deposited file without a record"

*---------------------------------------------------------------------
* META-05. A rerun with the same result leaves the review file byte for byte;
*    the file has LF line ends only
*---------------------------------------------------------------------
quietly _dw_sha256 using "`rv'"
local before "`r(sha256)'"
_x
dw_save, filename(same.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
quietly _dw_sha256 using "`rv'"
assert "`r(sha256)'" == "`before'"
mata: st_local("cr", strofreal(strpos(_tst_bytes(st_local("rv")), char(13))))
assert `cr' == 0
di as result "PASS 5: unchanged by a rerun, LF only"

*---------------------------------------------------------------------
* META-06. A .dta holds the time it was written: its rows are compared
*---------------------------------------------------------------------
_x
dw_save, filename(d.dta) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD) noreview
_copy "$W/sb/gn/d.dta" "$W/dep/gn/d.dta"
_record "$W/dep/gn/d.dta" 3
sleep 1100
_x
dw_save, filename(d) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert inlist("`r(review)'", "same", "same rows")
_x
quietly replace OBS_VALUE = 7 in 2
dw_save, filename(d) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "differs"
_has "`rv'" `"  "d.dta":"'
_has "`rv'" "    rows: {added: 0, removed: 0, changed: 1}"
assert OBS_VALUE[2] == 7
di as result "PASS 6: a .dta is compared by its rows"

*---------------------------------------------------------------------
* DET-01. When there is no check, and no review file
*---------------------------------------------------------------------
* Not a reviewer: no check.
global dw_mode ""
_x
dw_save, filename(p.csv) path("$W/plain") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == ""
global dw_mode "reviewer"
* A reviewer's file outside the sandbox roots: no check.
_x
dw_save, filename(q.csv) path("$W/plain") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == ""
* No $dw_records_dir: the check is made and said, and no file is kept.
quietly _dw_sha256 using "`rv'"
local before "`r(sha256)'"
global dw_records_dir ""
_x
quietly replace OBS_VALUE = 8 in 1
dw_save, filename(same.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "differs"
assert `"`r(review_file)'"' == ""
quietly _dw_sha256 using "`rv'"
assert "`r(sha256)'" == "`before'"
* The raw data is checked and said; the review files cover the working data only.
global teamsRawData          "$W/raw_sb"
global teamsRawDataCanonical "$W/raw_dep"
global dw_records_dir        "$W/rec"
_x
dw_save, filename(r.csv) path("$W/raw_sb") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "not deposited"
assert `"`r(review_file)'"' == ""
capture confirm file "$W/rec/_root/review.yml"
assert _rc != 0
* A file at the root of the working data goes into the folder _root.
_x
dw_save, filename(top.csv) path("$W/sb") idvars(REF_AREA TIME_PERIOD)
assert "`r(review)'" == "not deposited"
_has "$W/rec/_root/review.yml" "# Review of _root: does a reviewer's run give the deposited files?"
_has "$W/rec/_root/review.yml" `"  "top.csv":"'
di as result "PASS 7: when there is no check, and no review file"

*---------------------------------------------------------------------
* EDGE-01. A setting that is wrong never undoes the save
*---------------------------------------------------------------------
global dw_records_dir "records"
global projectFolder ""
_x
capture erase "$W/sb/gn/w.csv"
_run "$W/rel.log" dw_save, filename(w.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
confirm file "$W/sb/gn/w.csv"
_log_has "$W/rel.log" "no review file was written"
assert "`r(found)'" == "1"
* A relative folder is read from $projectFolder.
global projectFolder "$W"
_x
dw_save, filename(w.csv) path("$W/sb/gn") idvars(REF_AREA TIME_PERIOD)
_has "$W/records/gn/review.yml" `"  "w.csv":"'
global projectFolder ""
global dw_records_dir "$W/rec"
di as result "PASS 8: a wrong setting does not undo the save"

*---------------------------------------------------------------------
* META-07. An entry another language wrote is kept; one that cannot be read is dropped
*---------------------------------------------------------------------
capture mkdir "$W/rec/xx"
capture mkdir "$W/sb/xx"
capture mkdir "$W/dep/xx"
local h64 = 64 * "a"
_put "$W/rec/xx/review.yml" ///
    "# Review of xx: does a reviewer's run give the deposited files?" ///
    "# Written by dw_save() in reviewer mode, one entry per file it wrote. Do not edit." ///
    "verdict: reproduces" ///
    "files:" ///
    `"  "a b\\c.csv":"' ///
    "    status: same rows" ///
    `"    producer: "o\"brien""' ///
    `"    reviewer: "bob""' ///
    `"    deposited: {sha256: "`h64'", rows: 3}"' ///
    `"    reviewed: {sha256: "`h64'", rows: 3}"' ///
    "    rows: {added: 0, removed: 0, changed: 0}" ///
    `"  "bad.csv":"' ///
    "    status: nonsense" ///
    "not_rerun: []"
* Its file is in the sandbox: an entry whose file is gone is dropped (#580).
if "`c(os)'" == "Windows" {
    capture mkdir "$W/sb/xx/a b"
    _put "$W/sb/xx/a b/c.csv" "x"
}
else _put "$W/sb/xx/a b\c.csv" "x"
_x
dw_save, filename(z.csv) path("$W/sb/xx") idvars(REF_AREA TIME_PERIOD)
_has "$W/rec/xx/review.yml" `"  "a b\\c.csv":"'
_has "$W/rec/xx/review.yml" `"    producer: "o\"brien""'
* The entry was written before the deposit's time was kept: it reads as not known.
_has "$W/rec/xx/review.yml" `"    deposited: {sha256: "`h64'", rows: 3, at: null}"'
_has "$W/rec/xx/report_reviewer.md" "# Reviewer's report: xx"
_has "$W/rec/xx/report_reviewer.md" "> - **Mode:** reviewer"
_has "$W/rec/xx/report_reviewer.md" "## For the producer to settle"
_has "$W/rec/xx/review.yml" "    rows: {added: 0, removed: 0, changed: 0}"
_has "$W/rec/xx/review.yml" `"  "z.csv":"'
_has "$W/rec/xx/review.yml" "verdict: incomplete"
mata: st_local("bad", strofreal(sum(strpos(cat("$W/rec/xx/review.yml"), "bad.csv") :> 0)))
assert `bad' == 0
di as result "PASS 9: other entries are kept, unreadable ones dropped"

*---------------------------------------------------------------------
* META-08. Not checked says why, and the entry is written: the deposit's
*    folder is not on this machine; a record with no SHA-256 and no file;
*    a deposited file that cannot be hashed; the file just written cannot
*    be hashed
*---------------------------------------------------------------------
capture mkdir "$W/sb/nc"
capture mkdir "$W/dep/nc"
local rn "$W/rec/nc/review.yml"
* The deposit's library is not synced here: not checked, said whatever the
* verbosity, never "not deposited".
global teamsWrkDataCanonical "$W/not-synced"
global dw_verbose 0
_x
_run "$W/nc1.log" dw_save, filename(a.csv) path("$W/sb/nc") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
global teamsWrkDataCanonical "$W/dep"
global dw_verbose 1
_log_has "$W/nc1.log" "review: nc/a.csv was NOT CHECKED: the deposit's folder"
assert "`r(found)'" == "1"
_log_has "$W/nc1.log" "is not on this machine (is that library synced?), so nothing says whether the file was deposited"
assert "`r(found)'" == "1"
_has "`rn'" `"  "a.csv":"'
_has "`rn'" "    status: not checked"
_has "`rn'" "verdict: incomplete"
* A record that holds no SHA-256, and no file to hash.
_put "$W/dep/nc/b.csv.provenance.json" `"{"user": "alice"}"'
_x
_run "$W/nc2.log" dw_save, filename(b.csv) path("$W/sb/nc") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
_log_has "$W/nc2.log" "review: nc/b.csv was NOT CHECKED: the deposit's provenance record of it holds no SHA-256, and the file is not there to hash"
assert "`r(found)'" == "1"
_has "`rn'" `"    producer: "alice""'
* No record, and the deposited file cannot be hashed.
_x
dw_save, filename(c.csv) path("$W/sb/nc") idvars(REF_AREA TIME_PERIOD) noreview
_copy "$W/sb/nc/c.csv" "$W/dep/nc/c.csv"
global DW_TEST_FAILHASH "dep/nc/c.csv"
_x
_run "$W/nc3.log" dw_save, filename(c.csv) path("$W/sb/nc") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
global DW_TEST_FAILHASH ""
_log_has "$W/nc3.log" "review: nc/c.csv was NOT CHECKED: the deposit has no provenance record of it, and the file could not be hashed here"
assert "`r(found)'" == "1"
* The file just written cannot be hashed (no hasher runs): not checked, and
* its entry is written, as R and Python write one.
global DW_TEST_FAILHASH "sb/nc/d.csv"
_x
_run "$W/nc4.log" dw_save, filename(d.csv) path("$W/sb/nc") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
global DW_TEST_FAILHASH ""
_log_has "$W/nc4.log" "review: nc/d.csv was NOT CHECKED: it could not be hashed here (no hasher runs), so it was not compared with the deposit"
assert "`r(found)'" == "1"
_has "`rn'" `"  "d.csv":"'
_has "`rn'" "    reviewed: {sha256: null, rows: 3}"
di as result "PASS 10: not checked says why, and the entry is written"

*---------------------------------------------------------------------
* EDGE-02. A review file that cannot be replaced keeps its entries, with a
*    warning, and the save stands
*---------------------------------------------------------------------
quietly _dw_sha256 using "`rn'"
local before "`r(sha256)'"
local osrn = cond("`c(os)'" == "Windows", subinstr("`rn'", "/", "\", .), "`rn'")
local ro = cond("`c(os)'" == "Windows", "attrib +R", "chmod a-w")
local rw = cond("`c(os)'" == "Windows", "attrib -R", "chmod u+w")
local c `"`ro' "`osrn'""'
quietly _dw_shell, cmd(`c')
_x
quietly replace OBS_VALUE = 9 in 3
_run "$W/ro.log" dw_save, filename(e.csv) path("$W/sb/nc") idvars(REF_AREA TIME_PERIOD)
local rc = r(rc)
local c `"`rw' "`osrn'""'
quietly _dw_shell, cmd(`c')
assert `rc' == 0
confirm file "$W/sb/nc/e.csv"
_log_has "$W/ro.log" "REVIEW_CHECK_FAILED: The review file"
assert "`r(found)'" == "1"
_log_has "$W/ro.log" "could not be written"
assert "`r(found)'" == "1"
quietly _dw_sha256 using "`rn'"
assert "`r(sha256)'" == "`before'"
di as result "PASS 11: a review file that cannot be replaced keeps its entries"

*---------------------------------------------------------------------
* META-09. A review of one vintage covers it: the deposit's other
*    vintages are listed as not covered, and it can reproduce (#580)
*---------------------------------------------------------------------
local rt "$W/rec/vt/review.yml"
foreach f in /dep/vt /dep/vt/2025Q1 /dep/vt/2025Q2 /sb/vt /sb/vt/2025Q1 /sb/vt/2025Q2 {
    capture mkdir "$W`f'"
}
* The reviewer's own bytes, deposited with a record, in two vintages.
foreach v in 2025Q1 2025Q2 {
    foreach f in a b {
        _x
        quietly dw_save, filename(`f'.csv) path("$W/sb/vt/`v'") idvars(REF_AREA TIME_PERIOD) noreview
        _copy "$W/sb/vt/`v'/`f'.csv" "$W/dep/vt/`v'/`f'.csv"
        _record "$W/dep/vt/`v'/`f'.csv" 3
    }
}
* 2025Q2 rerun in part: its b.csv was not rerun; 2025Q1 is not covered.
_x
quietly dw_save, filename(a.csv) path("$W/sb/vt/2025Q2") idvars(REF_AREA TIME_PERIOD)
_seq "`rt'" "verdict: incomplete" "covers:" `"  - "2025Q2""' "not_covered:" `"  - "2025Q1""' "files:"
_end "`rt'" "not_rerun:" `"  - "2025Q2/b.csv""'
* 2025Q2 rerun in full: it reproduces, and the file says 2025Q1 was not reviewed.
_x
quietly dw_save, filename(b.csv) path("$W/sb/vt/2025Q2") idvars(REF_AREA TIME_PERIOD)
_seq "`rt'" "verdict: reproduces" "covers:" `"  - "2025Q2""' "not_covered:" `"  - "2025Q1""' "files:"
_end "`rt'" "not_rerun: []"
* One file of 2025Q1 rerun: that vintage is covered now, and its other file was not rerun.
_x
quietly dw_save, filename(a.csv) path("$W/sb/vt/2025Q1") idvars(REF_AREA TIME_PERIOD)
_seq "`rt'" "verdict: incomplete" "covers:" `"  - "2025Q1""' `"  - "2025Q2""' "not_covered: []" "files:"
_end "`rt'" "not_rerun:" `"  - "2025Q1/b.csv""'
* A file directly in the folder is in a part of its own, ".".
_x
quietly dw_save, filename(top.csv) path("$W/sb/vt") idvars(REF_AREA TIME_PERIOD) noreview
_copy "$W/sb/vt/top.csv" "$W/dep/vt/top.csv"
_record "$W/dep/vt/top.csv" 3
_x
quietly dw_save, filename(b.csv) path("$W/sb/vt/2025Q1") idvars(REF_AREA TIME_PERIOD)
_seq "`rt'" "verdict: reproduces" "covers:" `"  - "2025Q1""' `"  - "2025Q2""' "not_covered:" `"  - ".""' "files:"
_x
quietly dw_save, filename(top.csv) path("$W/sb/vt") idvars(REF_AREA TIME_PERIOD)
_seq "`rt'" "verdict: reproduces" "covers:" `"  - ".""' `"  - "2025Q1""' `"  - "2025Q2""' "not_covered: []" "files:"
_end "`rt'" "not_rerun: []"
di as result "PASS 12: a review of one vintage covers it, and the others are not covered"

*---------------------------------------------------------------------
* META-10. An entry whose file left the sandbox is dropped, and said;
*    its deposited file is listed again (#580)
*---------------------------------------------------------------------
local rd "$W/rec/dr/review.yml"
foreach f in /dep/dr /dep/dr/2025Q1 /sb/dr /sb/dr/2025Q1 {
    capture mkdir "$W`f'"
}
foreach f in a.csv old.csv 2025Q1/c.csv {
    local at = strpos("`f'", "/")
    local sub = cond(`at', "/" + substr("`f'", 1, `at' - 1), "")
    _x
    quietly dw_save, filename(`=substr("`f'", `at' + 1, .)') path("$W/sb/dr`sub'") idvars(REF_AREA TIME_PERIOD) noreview
    _copy "$W/sb/dr/`f'" "$W/dep/dr/`f'"
    _record "$W/dep/dr/`f'" 3
}
_x
quietly dw_save, filename(a.csv) path("$W/sb/dr") idvars(REF_AREA TIME_PERIOD)
_x
quietly keep in 1/2
quietly dw_save, filename(old.csv) path("$W/sb/dr") idvars(REF_AREA TIME_PERIOD)
_x
quietly dw_save, filename(c.csv) path("$W/sb/dr/2025Q1") idvars(REF_AREA TIME_PERIOD)
_has "`rd'" "verdict: differs"
* An output renamed: old.csv and 2025Q1/c.csv leave the sandbox, new.csv is written.
erase "$W/sb/dr/old.csv"
erase "$W/sb/dr/2025Q1/c.csv"
_x
_run "$W/dr1.log" dw_save, filename(new.csv) path("$W/sb/dr") idvars(REF_AREA TIME_PERIOD)
assert r(rc) == 0
_log_has "$W/dr1.log" "review: dr/2025Q1/c.csv is no longer in the sandbox, so its entry in the review file is dropped"
assert "`r(found)'" == "1"
_log_has "$W/dr1.log" "review: dr/old.csv is no longer in the sandbox, so its entry in the review file is dropped"
assert "`r(found)'" == "1"
* The old differs no longer pins the verdict, and nothing is hidden: the
* deposited old.csv was not rerun, and 2025Q1 is not covered.
_seq "`rd'" "verdict: incomplete" "covers:" `"  - ".""' "not_covered:" `"  - "2025Q1""' "files:"
_end "`rd'" "not_rerun:" `"  - "old.csv""'
_has "`rd'" `"  "a.csv":"'
_has "`rd'" `"  "new.csv":"'
mata: st_local("n", strofreal(sum(strpos(cat("`rd'"), char(34) + "old.csv" + char(34) + ":") :> 0) + sum(strpos(cat("`rd'"), char(34) + "2025Q1/c.csv" + char(34) + ":") :> 0)))
assert `n' == 0
* Said like the rest of dw_save: quiet when it is quiet.
_x
quietly dw_save, filename(old.csv) path("$W/sb/dr") idvars(REF_AREA TIME_PERIOD)
erase "$W/sb/dr/old.csv"
global dw_verbose 0
_x
_run "$W/dr2.log" dw_save, filename(a.csv) path("$W/sb/dr") idvars(REF_AREA TIME_PERIOD)
global dw_verbose 1
assert r(rc) == 0
_log_has "$W/dr2.log" "is no longer in the sandbox"
assert "`r(found)'" == "0"
mata: st_local("n", strofreal(sum(strpos(cat("`rd'"), char(34) + "old.csv" + char(34) + ":") :> 0)))
assert `n' == 0
di as result "PASS 13: an entry whose file left the sandbox is dropped, and said"

foreach g in dw_mode teamsWrkData teamsWrkDataCanonical teamsRawData teamsRawDataCanonical ///
        dw_records_dir dw_verbose dw_review_hash_max projectFolder W DW_TEST_FAILHASH {
    global `g' ""
}
display as result "PASS: a reviewer's dw_save checks the file against the deposit and keeps the review file."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
