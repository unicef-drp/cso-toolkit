*! test_same_content.do -- an Excel file that SharePoint repackaged is the same file (#679).
*
* The publisher's check, a review's look at Z:, and what dw_use says and
* returns. The parity case same_content compares dw_use and dw_verify_z in the
* three languages. Stata's dw_save writes no workbook, so what is recorded at a
* save is tested in the mirrors: r/tests/testthat/test-same_content.R,
* python/tests/test_same_content.py.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_same_content.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
local GL dw_mode dw_apis_allowed dw_verbose dw_debug CSO_RUN_DIR CSO_USER_ID dw_records_dir projectFolder ///
    teamsFolder teamsFolderCanonical teamsRawData teamsRawDataCanonical teamsWrkData teamsWrkDataCanonical ///
    dwZDrive dw_z_available dw_fill_z
foreach g of local GL {
    global `g' ""
}
global dw_verbose "0"
global CSO_USER_ID "ana"
global BOOKS "`repo'/conformance/fixtures/workbook"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
global T "`d'/cso same_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"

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

* _book <n> <on Teams> <on Z:> <content: 1 or 0> <mode>: a workbook in the
* deposit ($X) and on Z: ($Z), with the producer's records of it.
capture program drop _book
program define _book
    args n on_teams on_z content mode
    local top "$T/p`n'"
    foreach f in teams/raw teams/wrk/s1 z/wrk/s1 sand/raw sand/wrk {
        _dw_files mkdir "`top'/`f'"
    }
    local here "`top'/`=cond("`mode'" == "reviewer", "sand", "teams")'"
    global dw_mode "`mode'"
    global teamsFolder "`here'"
    global teamsFolderCanonical "`top'/teams"
    global teamsRawData "`here'/raw"
    global teamsRawDataCanonical "`top'/teams/raw"
    global teamsWrkData "`here'/wrk"
    global teamsWrkDataCanonical "`top'/teams/wrk"
    global dwZDrive "`top'/z"
    global dw_z_available "1"
    global dw_records_dir "`top'/records"
    global X "`top'/teams/wrk/s1/x.xlsx"
    global Z "`top'/z/wrk/s1/x.xlsx"
    copy "$BOOKS/`on_teams'.xlsx" "$X"
    copy "$BOOKS/`on_z'.xlsx" "$Z"
    quietly _dw_sha256 using "$BOOKS/as_saved.xlsx"
    local r `""user": "ana", "written_at": "2026-12-28T10:00:00Z", "sha256": "`r(sha256)'""'
    if `content' {
        quietly _dw_content_sha256 using "$BOOKS/as_saved.xlsx"
        local r `"`r', "content_sha256": "`r(sha256)'""'
    }
    mata: _t_put(st_global("X") + ".provenance.json", "{" + st_local("r") + "}" + char(10))
    mata: _t_put(st_global("Z") + ".provenance.json", "{" + st_local("r") + "}" + char(10))
end
* _codes <command>: r(codes), what the command raised, each once, in order.
capture program drop _codes
program define _codes, rclass
    quietly dw_warnings, clear
    quietly `0'
    return add
    quietly dw_warnings, clear
    local codes "`r(warning_codes)' `r(note_codes)' `r(stop_codes)'"
    local codes : list uniq codes
    local codes : list sort codes
    return local codes "`codes'"
end
local pub `"indicator(IND_X) vintage(2026-01) sector(s1)"'

* DET-01. a publisher is not told of a repackaged workbook
_book 1 repackaged as_saved 1 producer
_codes dw_publish "$X", `pub'
assert "`r(codes)'" == ""

* DET-02. a publisher is told of a changed one, on Teams alone or in both places
_book 2 one_cell as_saved 1 producer
_codes dw_publish "$X", `pub'
assert "`r(codes)'" == "PUBLISH_COPIES_DIFFER PUBLISH_RECORD_DIFFERS"
_book 3 one_cell one_cell 1 producer
_codes dw_publish "$X", `pub'
assert "`r(codes)'" == "PUBLISH_RECORD_DIFFERS"

* EDGE-01. without the checksum of the content, a workbook that differs from its record is not told
_book 4 one_cell one_cell 0 producer
_codes dw_publish "$X", `pub'
assert "`r(codes)'" == ""

* DET-03. a review finds the same workbook on Z:, or another
_book 5 repackaged as_saved 1 reviewer
_codes _dw_z_check check "$X", fn(dw_use) review(not reproduced) fill(none)
assert "`r(codes)'" == "" & "`r(status)'" == "same"
_book 6 one_cell as_saved 1 reviewer
_codes _dw_z_check check "$X", fn(dw_use) review(not reproduced) fill(none)
assert "`r(codes)'" == "REVIEW_Z_DIFFERS" & "`r(status)'" == "differs"

* DET-04. a repackaged workbook is added to Z: when it is not there; it was missing when it was read
_book 7 repackaged as_saved 1 reviewer
erase "$Z"
erase "$Z.provenance.json"
_codes dw_use, filename("$X") fillz(all)
assert "`r(codes)'" == "REVIEW_Z_FILLED USE_COPIES_DIFFER"
quietly _dw_sha256 using "$Z"
local on_z "`r(sha256)'"
quietly _dw_sha256 using "$X"
assert "`on_z'" == "`r(sha256)'"

* DET-05. a changed workbook is not added
_book 8 one_cell as_saved 1 reviewer
erase "$Z"
erase "$Z.provenance.json"
_codes dw_use, filename("$X") fillz(all)
local codes "`r(codes)'"
local want REVIEW_Z_NOT_FILLED
assert `: list want in codes'
capture confirm file "$Z"
assert _rc == 601

* DATA-01. the comparison of the two workbooks leaves the data that were read
_book 9 repackaged as_saved 1 producer
_codes dw_use, filename("$X")
assert "`r(codes)'" == "" & "`r(z_status)'" == "match_size"
assert _N == 3 & REF_AREA[1] == "AAA" & OBS_VALUE[2] == 2.5 & REF_AREA[3] == "Ação"
_book 10 one_cell as_saved 1 producer
_codes dw_use, filename("$X")
assert "`r(z_status)'" == "size_mismatch" & _N == 3 & OBS_VALUE[2] == 2.6

* EXT-01. the content of a file that is not a workbook has no checksum, and no error
mata: _t_put(st_global("T") + "/not a book.xlsx", "id,v" + char(10))
_dw_content_sha256 using "$T/not a book.xlsx"
assert "`r(sha256)'" == ""

* EDGE-02. two files without a checksum of their content are not the same
mata: _t_put(st_global("T") + "/another.xlsx", "id,v,w" + char(10))
_dw_same_record "$T/not a book.xlsx" "$T/another.xlsx"
assert r(same) == 0

foreach g of local GL {
    global `g' ""
}
display as result "PASS: a repackaged workbook is the same file."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
