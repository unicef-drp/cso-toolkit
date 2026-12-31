*! test_dw_review_z.do -- the copy on Z: of a file a reviewer's run reproduces (#663).
*
* The parity case review_z compares the answers of the three languages.
* Here, as in r/tests/testthat/test-dw_review_z.R and
* python/tests/test_dw_review_z.py: what is added and what never is, the mark,
* the review file's entry, the codes, and a download.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_review_z.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
foreach g in dw_mode dw_apis_allowed dw_verbose dw_debug CSO_RUN_DIR CSO_USER_ID dw_records_dir projectFolder repoCommit network_root zDrive teamsFolder teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical teamsFolderCanonical dwZDrive dw_z_available dw_frozen_root dw_url_allowlist dw_fill_z dw_review_hash_max {
    global `g' ""
}
global dw_verbose "0"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
global T "`d'/cso rz_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"

mata:
void _t_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
string scalar _t_get(string scalar f) return(invtokens(cat(f)', char(10)) + char(10))
/* The z line of the file's entry in the review file. */
string scalar _t_z(string scalar f)
{
    string colvector L
    L = select(cat(f), substr(cat(f), 1, 7) :== "    z: ")
    return(rows(L) == 1 ? L[1] : "")
}
end

* _data [<number>]: the data; a number changes the values.
capture program drop _data
program define _data
    args plus
    clear
    quietly set obs 2
    generate str3 ISO3 = cond(_n == 1, "AAA", "BBB")
    generate double V = _n + .5 + 0`plus'
end
* _project <n>: a file the producer "alice" deposited, its copies on Z:, and
* then a reviewer's session of "bob". $X the deposit's file, $Z the copy.
capture program drop _project
program define _project
    args n
    global D "$T/p`n'"
    foreach s in "Teams (CSO)/wrk/s1/v 1" "Teams (CSO)/raw" z "sand/wrk/s1/v 1" sand/raw {
        _dw_files mkdir "$D/`s'"
    }
    global teamsFolder "$D/Teams (CSO)"
    global teamsFolderCanonical "$D/Teams (CSO)"
    global teamsWrkData "$D/Teams (CSO)/wrk"
    global teamsWrkDataCanonical "$D/Teams (CSO)/wrk"
    global teamsRawData "$D/Teams (CSO)/raw"
    global teamsRawDataCanonical "$D/Teams (CSO)/raw"
    global dwZDrive "$D/z"
    global dw_z_available "true"
    global dw_records_dir "$D/records"
    global projectFolder "$D"
    global dw_fill_z ""
    global dw_mode "producer"
    global CSO_USER_ID "alice"
    _data
    quietly dw_save, filename(x.csv) path("$D/Teams (CSO)/wrk/s1/v 1") idvars(ISO3)
    global CSO_USER_ID "bob"
    global teamsWrkData "$D/sand/wrk"
    global teamsRawData "$D/sand/raw"
    global dw_mode "reviewer"
    global X "$D/Teams (CSO)/wrk/s1/v 1/x.csv"
    global Z "$D/z/wrk/s1/v 1/x.csv"
end
* _review <status> <who> <code> [, <dw_save options>]: save as the reviewer.
* Uses the data in memory.
capture program drop _review
program define _review
    gettoken status 0 : 0
    gettoken who 0 : 0
    gettoken code 0 : 0, parse(" ,")
    if "`code'" == "," {
        local 0 `", `0'"'
        local code ""
    }
    syntax [, *]
    quietly dw_warnings, clear
    capture noisily dw_save, filename(x.csv) path("$D/sand/wrk/s1/v 1") idvars(ISO3) `options'
    if _rc exit _rc
    local z "`r(z)'"
    local by "`r(z_filled_by)'"
    local file `"`r(review_file)'"'
    quietly dw_warnings
    local codes = strtrim("`r(warning_codes)' `r(note_codes)'")
    local z_codes ""
    foreach c of local codes {
        if substr("`c'", 1, 7) == "REVIEW_" local z_codes "`z_codes'`c'"
    }
    if "`z'" != "`status'" | "`by'" != "`who'" | "`z_codes'" != "`code'" {
        di as error "expected `status', `who', `code'; got `z', `by', `z_codes'"
        exit 9
    }
    mata: st_local("line", _t_z(st_local("file")))
    local q = cond("`who'" == "", "null", `""`who'""')
    assert `"`line'"' == `"    z: {status: "`status'", filled_by: `q'}"'
end
capture program drop _is_there
program define _is_there
    args f yes
    mata: st_local("x", strofreal(fileexists(st_local("f"))))
    assert `x' == `yes'
end

* DET-01. Z: has the file and the record: same, nothing written
di as txt "== 1. Z: has the file and the record: same, nothing written"
_project 1
mata: st_global("was", _t_get("$Z.provenance.json"))
_data
_review same "" ""
mata: assert(_t_get("$Z.provenance.json") == st_global("was"))

* DET-02. not on Z:: the deposit's file and record are added, with the mark
di as txt "== 2. not on Z:: the deposit's file and record are added, with the mark"
erase "$Z"
erase "$Z.provenance.json"
mata: st_global("dep", _t_get("$X.provenance.json"))
_data
_review filled bob REVIEW_Z_FILLED
mata: assert(_t_get("$X.provenance.json") == st_global("dep"))
mata: assert(_t_get("$X") == _t_get("$Z"))
_dw_files list "$D/z", pattern("tmp$")
assert r(n) == 0
_dw_json using "$X.provenance.json", sameas("$Z.provenance.json") without(z_copy)
assert r(same) == 1
_dw_json using "$Z.provenance.json", under(z_copy) keys(z_copy.what z_copy.reason z_copy.copied_by z_copy.dw_mode z_copy.agent z_copy.copied_from z_copy.file z_copy.sha256 z_copy.review z_copy.method z_copy.run z_copy.written_with.language)
local names `"`r(under)'"'
local names : list clean names
assert "`names'" == "agent code_commit copied_at copied_by copied_from dw_mode file method reason review reviewed_sha256 run sha256 what written_with"
assert "`r(v1)'" == "copied to Z: by a reviewer"
assert "`r(v2)'" == "not found on Z:"
assert "`r(v3)'" == "bob"
assert "`r(v4)'" == "reviewer"
assert inlist("`r(t5)'", "true", "false")
assert "`r(v6)'" == "Teams folder"
assert "`r(v7)'" == "wrk/s1/v 1/x.csv"
local sha "`r(v8)'"
assert "`r(v9)'" == "same"
assert "`r(v10)'" == "dw_save"
assert "`r(t11)'" == "null"
assert "`r(v12)'" == "Stata"
_dw_sha256 using "$Z"
assert "`r(sha256)'" == "`sha'"
* The producer's lines keep their bytes.
mata: a = cat("$X.provenance.json"); b = cat("$Z.provenance.json")
mata: assert(b[|1 \ rows(a) - 2|] == a[|1 \ rows(a) - 2|])

* META-01. a second review: the entry comes from the mark, no code
di as txt "== 3. a second review: the entry comes from the mark, no code"
mata: st_global("was", _t_get("$Z.provenance.json"))
_data
_review filled bob ""
mata: assert(_t_get("$Z.provenance.json") == st_global("was"))
dw_verify_z "$X.provenance.json", compare(sha256)
assert "`r(status)'" == "match_sha256"

* META-02. a record that is missing is added alone; with no record anywhere, the mark only
di as txt "== 4. a record that is missing is added alone; with no record anywhere, the mark only"
erase "$Z.provenance.json"
_data
_review filled bob REVIEW_Z_FILLED
_dw_json using "$Z.provenance.json", keys(z_copy.reason)
assert "`r(v1)'" == "record not found on Z:"
foreach f in "$X.provenance.json" "$Z" "$Z.provenance.json" {
    erase "`f'"
}
_data
_review filled bob REVIEW_Z_FILLED
_dw_json using "$Z.provenance.json", keys(z_copy sha256)
assert "`r(t1)'" == "object" & "`r(t2)'" == ""
_data
_review filled bob ""

* DET-03. another file or record on Z: is said and never replaced
di as txt "== 5. another file or record on Z: is said and never replaced"
_project 2
mata: _t_put("$Z", "other" + char(10))
_data
_review differs "" REVIEW_Z_DIFFERS
mata: assert(_t_get("$Z") == "other" + char(10))
copy "$X" "$Z", replace
mata: _t_put("$Z.provenance.json", subinstr(_t_get("$Z.provenance.json"), "alice", "carol"))
_data
_review differs "" REVIEW_Z_DIFFERS
erase "$Z"
_data
_review differs "" REVIEW_Z_DIFFERS
_is_there "$Z" 0

* DET-04. nothing is added when the run says so, Z: is away, or the file is not reproduced
di as txt "== 6. nothing is added when the run says so, Z: is away, or the file is not reproduced"
_project 3
erase "$Z"
erase "$Z.provenance.json"
_data
_review missing "" "" , fillz(none)
global dw_fill_z "none"
_data
_review missing "" ""
copy "$X" "$Z"
_data
_review "no record" "" ""
erase "$Z"
global dw_fill_z "all"
_data 1
_review "not checked" "" ""
global dw_fill_z ""
global dw_z_available "false"
_data
_review "not checked" "" ""
global dw_z_available ""
global dwZDrive ""
_data
_review "no Z:" "" ""
_is_there "$Z" 0
capture noisily _review "" "" "" , fillz(yes)
assert _rc == 198
global dw_fill_z "yes"
capture noisily _review "" "" ""
assert _rc == 198
global dw_fill_z ""

* ERR-01. a copy that fails warns; a deposit that is not its record's is not copied
di as txt "== 7. a copy that fails warns; a deposit that is not its record's is not copied"
_project 4
erase "$Z"
erase "$Z.provenance.json"
rmdir "$D/z/wrk/s1/v 1"
mata: _t_put("$D/z/wrk/s1/v 1", "a file where the folder should be")
_data
_review missing "" REVIEW_Z_NOT_FILLED
erase "$D/z/wrk/s1/v 1"
mata: _t_put("$X", "changed by hand" + char(10))
_data
_review missing "" REVIEW_Z_NOT_FILLED
_is_there "$Z" 0

* DET-05. a download that equals the deposit's file; a producer's save removes the mark
di as txt "== 8. a download that equals the deposit's file; a producer's save removes the mark"
if c(stata_version) >= 17 {
    _project 5
    _dw_files mkdir "$D/site"
    _dw_files mkdir "$D/Teams (CSO)/raw/src"
    _data
    global dw_mode ""
    quietly dw_save, filename(a.csv.gz) path("$D/site") idvars(ISO3) nosidecar
    global dw_mode "reviewer"
    copy "$D/site/a.csv.gz" "$D/Teams (CSO)/raw/src/a.csv.gz"
    global dw_url_allowlist "^file://"
    local url "file://`=cond(c(os) == "Windows", "/", "")'`=subinstr("$D/site/a.csv.gz", " ", "%20", .)'"
    quietly dw_download_raw "`url'", to(src/a.csv.gz)
    assert "`r(same_as_deposit)'" == "1"
    assert "`r(z)'" == "filled"
    assert "`r(z_filled_by)'" == "bob"
    _dw_json using "$D/z/raw/src/a.csv.gz.provenance.json", keys(z_copy.method)
    assert "`r(v1)'" == "dw_download_raw"
    clear
    quietly set obs 1
    generate key = "a"
    generate url = "`url'"
    generate rel_path = "src/a.csv.gz"
    quietly dw_download_files, sector(s1) frame(got)
    local rec `"`r(record)'"'
    frame got: assert z == "filled" & z_filled_by == "bob"
    _dw_json using "`rec'", keys(files[1].z files[1].z_filled_by)
    assert "`r(v1)'" == "filled" & "`r(v2)'" == "bob"
}
else _project 5
capture erase "$Z"
capture erase "$Z.provenance.json"
_data
_review filled bob REVIEW_Z_FILLED
global dw_mode "producer"
_data
quietly dw_save, filename(x.csv) path("$D/Teams (CSO)/wrk/s1/v 1") idvars(ISO3) overwrite force
mata: assert(_t_get("$X.provenance.json") == _t_get("$Z.provenance.json"))

* DISC-01. a file only read is listed, or added with fillz(all), and a read never stops for it
di as txt "== 9. a file only read is listed, or added with fillz(all), and a read never stops for it"
_project 6
capture program drop _use
program define _use
    args codes opts
    quietly dw_warnings, clear
    quietly dw_use, filename(x.csv) path("$D/sand/wrk/s1/v 1") verify_z(off) `opts'
    assert _N == 2
    quietly dw_warnings, clear
    assert "`r(warning_codes)'" == "`codes'"
end
* a folder for records that cannot be used is said only with a file to list
global dw_records_dir "records"
global projectFolder ""
_use ""
erase "$Z"
erase "$Z.provenance.json"
_use "REVIEW_NO_FOLDER"
global dw_records_dir "$D/records"
_use ""
_is_there "$D/records/s1/reads.yml" 1
_is_there "$Z" 0
_use "REVIEW_Z_FILLED" "fillz(all)"
_dw_json using "$Z.provenance.json", keys(z_copy.review z_copy.method z_copy.reviewed_sha256)
assert "`r(v1)'" == "not reproduced" & "`r(v2)'" == "dw_use" & "`r(t3)'" == "null"
* for one that the run writes itself, what Z: has is not looked at
erase "$Z"
erase "$Z.provenance.json"
_data
quietly replace V = V + 1
quietly dw_save, filename(x.csv) path("$D/sand/wrk/s1/v 1") idvars(ISO3)
_use "" "fillz(all)"
_is_there "$Z" 0
mata: assert(ustrregexm(cat("$D/records/s1/reads.yml")[4], "^  " + char(34) + "wrk/s1/v 1/x.csv" + char(34) + ": [{]z: null, filled_by: null, record: " + char(34) + "found" + char(34)))
capture dw_use, filename(x.csv) path("$D/sand/wrk/s1/v 1") fillz(yes)
assert _rc == 198
* the list cannot be written: a code, and the file is read
erase "$D/sand/wrk/s1/v 1/x.csv"
mata: _t_put("$D/shut", "a file")
global dw_records_dir "$D/shut"
_use "USE_RECORD_NOT_WRITTEN"
* the same for a producer's read, which looks at nothing on Z:
global dw_mode "producer"
_use "USE_RECORD_NOT_WRITTEN"
global dw_records_dir "$D/records"
_use ""
_is_there "$Z" 0

* dw_replace_z, #680. The parity case replace_z compares the answers of the
* three languages for each situation; here, what follows from a call.
* _old_on_z: the producer saved a new version while Z: was away.
capture program drop _old_on_z
program define _old_on_z
    mata: _t_put("$Z", "ISO3,V" + char(10) + "AAA,9" + char(10))
    quietly _dw_sha256 using "$Z"
    mata: _t_put("$Z.provenance.json", subinstr("{'user': 'alice', 'written_at': '2026-12-01T10:00:00Z', 'sha256': '`r(sha256)''}", "'", char(34)) + char(10))
end
* _stops <rc> <code> "<path>" [<options>]: dw_replace_z stops; "" is no code.
capture program drop _stops
program define _stops
    args rc code path options
    quietly dw_warnings, clear
    if "`options'" == "" capture noisily dw_replace_z "`path'"
    else capture noisily dw_replace_z "`path'", `options'
    assert _rc == `rc'
    quietly dw_warnings
    assert "`r(stop_codes)'" == "`code'"
end

* DET-06. an old copy is replaced and kept; a review and dw_publish then agree
di as txt "== 10. dw_replace_z: an old copy is replaced and kept; a review and dw_publish then agree"
_project 21
_old_on_z
_data
_review differs "" REVIEW_Z_DIFFERS
global dw_mode "publisher"
capture noisily dw_publish "$X", indicator(IND) vintage(2026) sector(s1)
assert _rc != 0
global dw_mode "reviewer"
mata: st_global("was", _t_get("$Z.provenance.json")); st_global("dep", _t_get("$X.provenance.json"))
dw_replace_z "$D/sand/wrk/s1/v 1/x.csv", dryrun
assert "`r(status)'" == "replaced" & "`r(kept_as)'" == ""
mata: assert(_t_get("$Z.provenance.json") == st_global("was"))
dw_replace_z "$D/sand/wrk/s1/v 1/x.csv"
assert "`r(status)'" == "replaced" & "`r(z_at)'" == "2026-12-01T10:00:00Z"
local kept "`r(kept_as)'"
mata: assert(_t_get("$Z") == _t_get("$X")); assert(_t_get("$X.provenance.json") == st_global("dep"))
mata: assert(_t_get("$D/z/wrk/s1/v 1/`kept'.provenance.json") == st_global("was"))
mata: assert(_t_get("$D/z/wrk/s1/v 1/`kept'") == "ISO3,V" + char(10) + "AAA,9" + char(10))
_dw_json using "$Z.provenance.json", under(z_copy) keys(z_copy.copied_by z_copy.review z_copy.method z_copy.kept_as z_copy.reviewed_sha256)
local names `"`r(under)'"'
local names : list clean names
assert "`names'" == "agent code_commit copied_at copied_by copied_from dw_mode file kept_as method reason replaced_at replaced_sha256 review reviewed_sha256 run sha256 what written_with"
assert "`r(v1)'" == "bob" & "`r(v2)'" == "not reproduced" & "`r(v3)'" == "dw_replace_z" & "`r(v4)'" == "`kept'" & "`r(t5)'" == "null"
_data
_review filled bob ""
global dw_mode "publisher"
dw_publish "$X", indicator(IND) vintage(2026) sector(s1)
global dw_mode "reviewer"

* DET-07. a copy that cannot be kept or made leaves Z: as it was
di as txt "== 11. dw_replace_z: a copy that cannot be kept or made leaves Z: as it was"
foreach what in keep make {
    _project 22`what'
    _old_on_z
    mata: st_global("was", _t_get("$Z") + _t_get("$Z.provenance.json"))
    if "`what'" == "keep" mata: _t_put("$D/z/wrk/s1/v 1/_superseded", "x")
    else _dw_files mkdir "$Z.tmp"
    _stops 459 REVIEW_Z_NOT_REPLACED "$X"
    mata: assert(_t_get("$Z") + _t_get("$Z.provenance.json") == st_global("was"))
}

* ERR-02. what it refuses
di as txt "== 12. dw_replace_z: what it refuses"
_project 23
_old_on_z
erase "$Z.provenance.json"
_stops 459 REVIEW_Z_NO_DATE "$X"
_stops 198 "" "$X" norecord
_stops 459 "" "$D/Teams (CSO)/wrk/s1/v 1"
_stops 459 "" "$D/x.csv"
global dw_mode "producer"
_stops 459 WRITE_NOT_ALLOWED "$X" no_record
global dw_mode "reviewer"
_dw_files list "$D/z", pattern("_superseded")
assert r(n) == 0

di as res "test_dw_review_z: all checks passed"
global cert_suite_done 1
