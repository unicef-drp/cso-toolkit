*! test_dw_download.do -- dw_download_raw and dw_download_files.
*
* The parity case download_raw checks the statuses and the checksums across
* languages; this suite checks the rest: what is saved and where by mode,
* the record and its history, each check of a downloaded file (a gzip file
* cut short, one of two members and the same cut short, a page saved as
* .gz, a zip file, an Excel file), each refusal and what it leaves behind, the copy to Z: that fails,
* and the list command: its manifest, the copies of the manifest, a file
* that fails among files that do not, and the list it does not accept.
*
* No network: every address is a file:// address of a file in a temporary
* folder, which the commands download as they would a web address. The
* commands need Stata 17 or later (Java); in Stata 16 the suite checks the
* refusal and ends.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_download.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
local GL dw_mode dw_verbose dw_debug teamsFolderCanonical dwZDrive dw_z_available ///
    teamsRawData teamsWrkData teamsFolder teamsRawDataCanonical teamsWrkDataCanonical ///
    dw_url_allowlist projectFolder dw_records_dir repoBranch repoCommit
foreach g of local GL {
    global `g' ""
}

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_download_`stamp'"
capture mkdir "`d'"
local lf "`d'/run.log"

capture program drop _put
program define _put
    * _put <file> <line> [<line> ...]: write the lines, LF-terminated.
    gettoken f 0 : 0
    tempname fh
    capture erase `"`f'"'
    file open `fh' using `"`f'"', write text
    foreach l of local 0 {
        file write `fh' `"`l'"' _n
    }
    file close `fh'
end

capture program drop _absent
program define _absent
    * _absent <file>: neither the file, nor its record, nor a .part is there.
    args f
    foreach x in "" ".provenance.json" ".part" ".provenance.json.part" {
        capture confirm file `"`f'`x'"'
        assert _rc != 0
    }
end

* The site: the files a source publishes, as file:// addresses.
local S "`d'/site"
_dw_files mkdir "`S'"
foreach f in population.csv.gz population_corrected.csv.gz cut_short.csv.gz two_members.csv.gz two_members_cut_short.csv.gz codes.zip {
    _fixture "download/`f'"
    copy "`r(path)'" "`S'/`f'"
}
* Two parts, cut in the first bytes of the second (which starts at byte 105): Java's reader alone takes these for whole files.
capture mata: mata drop _tdl_head()
mata:
void _tdl_head(string scalar a, real scalar n, string scalar out)
{
    // out = the first n bytes of a.
    real scalar fh
    string scalar x
    fh = fopen(a, "r"); x = fread(fh, n); fclose(fh)
    if (fileexists(out)) unlink(out)
    fh = fopen(out, "w"); fwrite(fh, x); fclose(fh)
}
end
mata: _tdl_head("`S'/two_members.csv.gz", 109, "`S'/cut_header.csv.gz")
mata: _tdl_head("`S'/two_members.csv.gz", 118, "`S'/cut_start.csv.gz")
_put "`S'/page.csv.gz" "<html><body>Sign in to continue</body></html>"
_put "`S'/text.zip" "not a zip file"
clear
quietly set obs 2
gen str3 area = cond(_n == 1, "BFA", "MLI")
gen double value = _n
quietly export excel using "`S'/table.xlsx", firstrow(variables) replace
clear
local site = "file://" + cond(substr("`S'", 1, 1) == "/", "", "/") + "`S'"
quietly _dw_sha256 using "`S'/population.csv.gz"
local sha_a = lower("`r(sha256)'")
quietly _dw_sha256 using "`S'/population_corrected.csv.gz"
local sha_b = lower("`r(sha256)'")
assert "`sha_a'" != "`sha_b'" & strlen("`sha_a'") == 64

* A producer session: the raw data folder is the deposit, with Z: beside it.
local T "`d'/deposit"
local Z "`d'/z"
local SB "`d'/sandbox"
_dw_files mkdir "`T'/raw"
_dw_files mkdir "`Z'/raw"
_dw_files mkdir "`SB'/raw"
global dw_mode "producer"
global teamsFolder "`T'"
global teamsFolderCanonical "`T'"
global teamsRawData "`T'/raw"
global teamsRawDataCanonical "`T'/raw"
global dwZDrive "`Z'"
global dw_z_available "1"
global dw_url_allowlist `""^file://""'

*------------------------------------------------------------------
* ENV-01. Stata 17 or later has the Java the commands use; in Stata 16 they stop (693) without downloading, and the suite ends here
*------------------------------------------------------------------
if c(stata_version) < 17 {
    _run "`lf'" dw_download_raw "`site'/population.csv.gz", to("src/2024/population.csv.gz")
    assert r(rc) == 693
    _log_has "`lf'" "[cso_toolkit.dw_download_raw]"
    assert r(found) == "1"
    _absent "`T'/raw/src/2024/population.csv.gz"
    foreach g of local GL {
        global `g' ""
    }
    display as result "PASS: dw_download_raw refuses in Stata 16 (the other checks need Stata 17)."
    global cert_suite_done 1
    exit
}
capture java: System.out.print("")
assert _rc == 0

*------------------------------------------------------------------
* SMOKE-01. a first download is saved as published: status new, the source's bytes, the returned values
*------------------------------------------------------------------
dw_download_raw "`site'/population.csv.gz", to("src/2024/population.csv.gz") vintage(2024)
assert "`r(status)'" == "new" & "`r(file)'" == "src/2024/population.csv.gz"
assert "`r(sha256)'" == "`sha_a'" & r(bytes) == 104 & "`r(warning)'" == ""
assert "`r(path)'" == "`T'/raw/src/2024/population.csv.gz"
assert "`r(same_as_deposit)'" == "1"
quietly _dw_sha256 using "`T'/raw/src/2024/population.csv.gz"
assert lower("`r(sha256)'") == "`sha_a'"
capture confirm file "`T'/raw/src/2024/population.csv.gz.part"
assert _rc != 0

*------------------------------------------------------------------
* DET-01. a producer's file is also copied to Z:, with its record
*------------------------------------------------------------------
quietly _dw_sha256 using "`Z'/raw/src/2024/population.csv.gz"
assert lower("`r(sha256)'") == "`sha_a'"
confirm file "`Z'/raw/src/2024/population.csv.gz.provenance.json"

*------------------------------------------------------------------
* META-01. the record has dw_save's fields and, under metadata, the address, the size and one download
*------------------------------------------------------------------
local rec "`T'/raw/src/2024/population.csv.gz.provenance.json"
_dw_json using "`rec'", keys(path format vintage sha256 dw_mode written_at user metadata.url metadata.bytes metadata.fetched_at metadata.downloads metadata.downloads[1].status metadata.downloads[1].sha256 metadata.downloads[1].replaced_sha256)
assert r(ok) == 1
assert "`r(v1)'" == "`T'/raw/src/2024/population.csv.gz" & "`r(v2)'" == "gz" & "`r(v3)'" == "2024"
assert "`r(v4)'" == "`sha_a'" & "`r(v5)'" == "producer"
assert ustrregexm("`r(v6)'", "^[0-9]{4}-[0-9][0-9]-[0-9][0-9]T") & "`r(v7)'" != ""
assert "`r(v8)'" == "`site'/population.csv.gz" & "`r(v9)'" == "104" & "`r(v10)'" == "`r(v6)'"
assert "`r(t11)'" == "array" & "`r(v11)'" == "1" & "`r(v12)'" == "new" & "`r(v13)'" == "`sha_a'"
assert "`r(t14)'" == "null"
local written1 "`r(v6)'"
* dw_provenance_read reads it.
dw_provenance_read "`T'/raw/src/2024/population.csv.gz"
assert r(found) == 1 & "`r(sha256)'" == "`sha_a'"

*------------------------------------------------------------------
* DET-02. a second download of the same file keeps it: status same, the download added to the record, who saved it unchanged
*------------------------------------------------------------------
sleep 1100
dw_download_raw "`site'/population.csv.gz", to("src/2024/population.csv.gz") vintage(2024)
assert "`r(status)'" == "same" & "`r(sha256)'" == "`sha_a'"
_dw_json using "`rec'", keys(metadata.downloads metadata.downloads[2].status written_at metadata.fetched_at metadata.downloads[2].fetched_at)
assert "`r(v1)'" == "2" & "`r(v2)'" == "same" & "`r(v3)'" == "`written1'"
assert "`r(v4)'" == "`r(v5)'" & "`r(v4)'" != "`written1'"

*------------------------------------------------------------------
* ERR-01. a different file at the address stops (459), names where the file differs, and leaves the file and its record as they were
*------------------------------------------------------------------
_run "`lf'" dw_download_raw "`site'/population_corrected.csv.gz", to("src/2024/population.csv.gz")
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_download_raw] FILE_DIFFERS: population.csv.gz is different from the file already in the raw data folder and Z:"
assert r(found) == "1"
_log_has "`lf'" "Fix:"
assert r(found) == "1"
quietly _dw_sha256 using "`T'/raw/src/2024/population.csv.gz"
assert lower("`r(sha256)'") == "`sha_a'"
_dw_json using "`rec'", keys(metadata.downloads)
assert "`r(v1)'" == "2"
capture confirm file "`T'/raw/src/2024/population.csv.gz.part"
assert _rc != 0

*------------------------------------------------------------------
* DET-03. overwrite replaces it in every place: status replaced, and the record keeps the checksum of the file it replaced
*------------------------------------------------------------------
dw_download_raw "`site'/population_corrected.csv.gz", to("src/2024/population.csv.gz") vintage(2024) overwrite
assert "`r(status)'" == "replaced" & "`r(sha256)'" == "`sha_b'" & r(bytes) == 105
foreach root in "`T'" "`Z'" {
    quietly _dw_sha256 using "`root'/raw/src/2024/population.csv.gz"
    assert lower("`r(sha256)'") == "`sha_b'"
    _dw_json using "`root'/raw/src/2024/population.csv.gz.provenance.json", keys(sha256 metadata.downloads metadata.downloads[3].status metadata.downloads[3].replaced_sha256 metadata.downloads[1].status metadata.bytes)
    assert "`r(v1)'" == "`sha_b'" & "`r(v2)'" == "3" & "`r(v3)'" == "replaced" & "`r(v4)'" == "`sha_a'"
    assert "`r(v5)'" == "new" & "`r(v6)'" == "105"
}

*------------------------------------------------------------------
* DET-03a. the replaced file is kept, with its record, in every place: the note names it, r() returns it, and a file that cannot be kept is not replaced
* REG-601
*------------------------------------------------------------------
foreach root in "`T'" "`Z'" {
    local kept : dir "`root'/raw/src/2024/_superseded" files "population__*.csv.gz", respectcase
    assert `: word count `kept'' == 1
    local kept : word 1 of `kept'
    assert ustrregexm("`kept'", "^population__[0-9]{8}T[0-9]{6}Z__`=substr("`sha_a'", 1, 8)'[.]csv[.]gz$")
    quietly _dw_sha256 using "`root'/raw/src/2024/_superseded/`kept'"
    assert lower("`r(sha256)'") == "`sha_a'"
    confirm file "`root'/raw/src/2024/_superseded/`kept'.provenance.json"
    _dw_json using "`root'/raw/src/2024/population.csv.gz.provenance.json", keys(metadata.downloads[3].kept_as)
    assert "`r(v1)'" == "_superseded/`kept'"
}
* one file in two places: both are kept, and the note names each
_dw_files mkdir "`T'/raw/src/kept"
_dw_files mkdir "`Z'/raw/src/kept"
quietly copy "`S'/population.csv.gz" "`T'/raw/src/kept/a.csv.gz", replace
quietly copy "`S'/two_members.csv.gz" "`Z'/raw/src/kept/a.csv.gz", replace
dw_download_raw "`site'/population_corrected.csv.gz", to("src/kept/a.csv.gz") overwrite
assert "`r(status)'" == "replaced" & r(n_notes) == 1 & "`r(note_codes)'" == "DOWNLOAD_REPLACED" & r(n_warnings) == 0
assert strpos(`"`r(note1_message)'"', "a.csv.gz was replaced in the raw data folder and Z: by a file that is different.") == 1
assert ustrregexm(`"`r(note1_fix)'"', "a__[0-9]{8}T[0-9]{6}Z__[0-9a-f]{8}[.]csv[.]gz [(][0-9]+ bytes[)] in the raw data folder, _superseded/a__[0-9]{8}T[0-9]{6}Z__[0-9a-f]{8}[.]csv[.]gz [(][0-9]+ bytes[)] in Z:[.]$")
* a file named _superseded in the way: the raw data folder stops, Z: warns
_dw_files mkdir "`T'/raw/src/way"
_dw_files mkdir "`Z'/raw/src/way"
foreach root in "`T'" "`Z'" {
    quietly copy "`S'/population.csv.gz" "`root'/raw/src/way/a.csv.gz", replace
}
_put "`T'/raw/src/way/_superseded" "x"
_run "`lf'" dw_download_raw "`site'/population_corrected.csv.gz", to("src/way/a.csv.gz") overwrite
assert r(rc) == 603
_log_has "`lf'" "The file that would be replaced could not be kept"
assert r(found) == "1"
_log_has "`lf'" "Nothing was replaced."
assert r(found) == "1"
foreach root in "`T'" "`Z'" {
    quietly _dw_sha256 using "`root'/raw/src/way/a.csv.gz"
    assert lower("`r(sha256)'") == "`sha_a'"
}
erase "`T'/raw/src/way/_superseded"
_put "`Z'/raw/src/way/_superseded" "x"
dw_download_raw "`site'/population_corrected.csv.gz", to("src/way/a.csv.gz") overwrite
assert "`r(status)'" == "replaced" & strpos(`"`r(warning)'"', "the file there could not be kept") > 0
assert strpos(`"`r(note1_message)'"', "replaced in the raw data folder by") > 0
quietly _dw_sha256 using "`T'/raw/src/way/a.csv.gz"
assert lower("`r(sha256)'") == "`sha_b'"
quietly _dw_sha256 using "`Z'/raw/src/way/a.csv.gz"
assert lower("`r(sha256)'") == "`sha_a'"

*------------------------------------------------------------------
* ERR-02. a gzip file cut short is refused (459): no file, no record, no temporary file
*------------------------------------------------------------------
_run "`lf'" dw_download_raw "`site'/cut_short.csv.gz", to("src/2024/cut_short.csv.gz")
assert r(rc) == 459
_log_has "`lf'" "cut_short.csv.gz: the gzip file cannot be read to its end"
assert r(found) == "1"
_log_has "`lf'" "Nothing was saved."
assert r(found) == "1"
_absent "`T'/raw/src/2024/cut_short.csv.gz"
_absent "`Z'/raw/src/2024/cut_short.csv.gz"

*------------------------------------------------------------------
* ERR-03. a gzip file of two members that was cut short is refused (459): no file, no record, no temporary file
* REG-620
*------------------------------------------------------------------
_run "`lf'" dw_download_raw "`site'/two_members_cut_short.csv.gz", to("src/2024/two_members_cut_short.csv.gz")
assert r(rc) == 459
_log_has "`lf'" "two_members_cut_short.csv.gz: the gzip file cannot be read to its end"
assert r(found) == "1"
_log_has "`lf'" "Nothing was saved."
assert r(found) == "1"
_absent "`T'/raw/src/2024/two_members_cut_short.csv.gz"
_absent "`Z'/raw/src/2024/two_members_cut_short.csv.gz"

*------------------------------------------------------------------
* ERR-04. a page saved under a .gz name is refused (459): it is not a gzip file
*------------------------------------------------------------------
_run "`lf'" dw_download_raw "`site'/page.csv.gz", to("src/2024/page.csv.gz")
assert r(rc) == 459
_log_has "`lf'" "page.csv.gz: what the server sent is not a gzip file"
assert r(found) == "1"
_absent "`T'/raw/src/2024/page.csv.gz"

*------------------------------------------------------------------
* DET-04. a zip file and an Excel file pass when their contents can be listed
*------------------------------------------------------------------
dw_download_raw "`site'/codes.zip", to("src/2024/codes.zip")
assert "`r(status)'" == "new" & r(bytes) == 292
dw_download_raw "`site'/table.xlsx", to("src/2024/table.xlsx")
assert "`r(status)'" == "new"
_dw_json using "`T'/raw/src/2024/table.xlsx.provenance.json", keys(format vintage)
assert "`r(v1)'" == "xlsx" & "`r(t2)'" == "null"

*------------------------------------------------------------------
* ERR-05. a zip file that is not an Excel file is refused as .xlsx, and a text file as .zip (459)
*------------------------------------------------------------------
_run "`lf'" dw_download_raw "`site'/codes.zip", to("src/2024/codes.xlsx")
assert r(rc) == 459
_log_has "`lf'" "codes.xlsx: what the server sent is not an Excel file"
assert r(found) == "1"
_absent "`T'/raw/src/2024/codes.xlsx"
_run "`lf'" dw_download_raw "`site'/text.zip", to("src/2024/text.zip")
assert r(rc) == 459
_log_has "`lf'" "text.zip: what the server sent is not a zip file"
assert r(found) == "1"
_absent "`T'/raw/src/2024/text.zip"

*------------------------------------------------------------------
* ERR-06. an address, a place or a type that cannot be used stops (198) before anything is fetched
*------------------------------------------------------------------
foreach bad in "ftp://example.org/a.csv.gz" "population.csv.gz" "" {
    _run "`lf'" dw_download_raw "`bad'", to("src/a.csv.gz")
    assert r(rc) == 198
    _log_has "`lf'" "[cso_toolkit.dw_download_raw] The address must be one address"
    assert r(found) == "1"
}
foreach bad in "../a.csv.gz" "src/../../a.csv.gz" "/a.csv.gz" "C:/a.csv.gz" "~/a.csv.gz" {
    _run "`lf'" dw_download_raw "`site'/population.csv.gz", to("`bad'")
    assert r(rc) == 198
    _log_has "`lf'" "The place must be inside the raw data folder"
    assert r(found) == "1"
}
foreach bad in "src/a.csv" "src/a.dta" "src/a" {
    _run "`lf'" dw_download_raw "`site'/population.csv.gz", to("`bad'")
    assert r(rc) == 198
    _log_has "`lf'" "a file of this type cannot be checked"
    assert r(found) == "1"
}
_absent "`T'/raw/src/a.csv"
_absent "`d'/a.csv.gz"

*------------------------------------------------------------------
* ERR-07. an address outside $dw_url_allowlist stops (459), and so does any address when the list is empty
*------------------------------------------------------------------
_run "`lf'" dw_download_raw "https://example.org/a.csv.gz", to("src/a.csv.gz")
assert r(rc) == 459
_log_has "`lf'" "This address is not in the global dw_url_allowlist: https://example.org/a.csv.gz"
assert r(found) == "1"
global dw_url_allowlist ""
_run "`lf'" dw_download_raw "`site'/population.csv.gz", to("src/a.csv.gz")
assert r(rc) == 459
global dw_url_allowlist `""^file://""'
_absent "`T'/raw/src/a.csv.gz"

*------------------------------------------------------------------
* ERR-08. without $teamsRawData the command stops (198): the profile is not loaded
*------------------------------------------------------------------
global teamsRawData ""
_run "`lf'" dw_download_raw "`site'/population.csv.gz", to("src/a.csv.gz")
assert r(rc) == 198
_log_has "`lf'" "the global teamsRawData is not set"
assert r(found) == "1"
global teamsRawData "`T'/raw"

*------------------------------------------------------------------
* ERR-09. a file that is not at the address stops (631), and nothing is saved
*------------------------------------------------------------------
_run "`lf'" dw_download_raw "`site'/absent.csv.gz", to("src/2024/absent.csv.gz")
assert r(rc) == 631
_log_has "`lf'" "absent.csv.gz could not be downloaded"
assert r(found) == "1"
_absent "`T'/raw/src/2024/absent.csv.gz"

*------------------------------------------------------------------
* ERR-10. a record that cannot be read stops (459) before the download, and is left as it is
*------------------------------------------------------------------
_dw_files mkdir "`T'/raw/src/broken"
_put "`T'/raw/src/broken/population.csv.gz.provenance.json" "{ not json"
_run "`lf'" dw_download_raw "`site'/population.csv.gz", to("src/broken/population.csv.gz")
assert r(rc) == 459
_log_has "`lf'" "The provenance file cannot be read"
assert r(found) == "1"
capture confirm file "`T'/raw/src/broken/population.csv.gz"
assert _rc != 0
assert strpos(fileread("`T'/raw/src/broken/population.csv.gz.provenance.json"), "{ not json") == 1

*------------------------------------------------------------------
* META-02. a field added to the record by hand is kept by the next download
*------------------------------------------------------------------
dw_download_raw "`site'/population.csv.gz", to("src/kept/population.csv.gz")
local krec "`T'/raw/src/kept/population.csv.gz.provenance.json"
local t = fileread("`krec'")
local t = subinstr(`"`t'"', `""metadata": {"', `""note": "checked against the printed table", "z_copy": {"copied_by": "a reviewer"}, "metadata": {"', 1)
assert strpos(`"`t'"', "printed table") > 0
tempname fh
file open `fh' using "`krec'", write text replace
file write `fh' `"`t'"'
file close `fh'
dw_download_raw "`site'/population.csv.gz", to("src/kept/population.csv.gz")
assert "`r(status)'" == "same"
_dw_json using "`krec'", keys(note metadata.downloads z_copy)
assert "`r(v1)'" == "checked against the printed table" & "`r(v2)'" == "2"
assert "`r(t3)'" == ""        // the mark of a review's copy to Z: is not the producer's

*------------------------------------------------------------------
* EDGE-01. a file placed by hand, without a record: the download finds it the same and records no one as having saved it
*------------------------------------------------------------------
global dw_mode "reviewer"
global teamsRawData "`SB'/raw"
_dw_files mkdir "`SB'/raw/src/hand"
copy "`S'/population.csv.gz" "`SB'/raw/src/hand/population.csv.gz"
dw_download_raw "`site'/population.csv.gz", to("src/hand/population.csv.gz")
assert "`r(status)'" == "same" & "`r(same_as_deposit)'" == ""
_dw_json using "`SB'/raw/src/hand/population.csv.gz.provenance.json", keys(written_at user dw_mode sha256 metadata.downloads)
assert "`r(t1)'" == "null" & "`r(t2)'" == "null" & "`r(t3)'" == "null" & "`r(v4)'" == "`sha_a'" & "`r(v5)'" == "1"

*------------------------------------------------------------------
* DET-05. a reviewer's download goes to the sandbox only, and says whether it equals the deposit's file
*------------------------------------------------------------------
* The deposit has the corrected file at this place: the first edition differs from it.
dw_download_raw "`site'/population.csv.gz", to("src/2024/population.csv.gz")
assert "`r(status)'" == "new" & "`r(same_as_deposit)'" == "0"
assert "`r(path)'" == "`SB'/raw/src/2024/population.csv.gz"
_dw_json using "`SB'/raw/src/2024/population.csv.gz.provenance.json", keys(dw_mode)
assert "`r(v1)'" == "reviewer"
dw_download_raw "`site'/codes.zip", to("src/2024/codes.zip")
assert "`r(same_as_deposit)'" == "1"
* Neither the deposit nor Z: changed.
quietly _dw_sha256 using "`T'/raw/src/2024/population.csv.gz"
assert lower("`r(sha256)'") == "`sha_b'"
_dw_json using "`Z'/raw/src/2024/population.csv.gz.provenance.json", keys(metadata.downloads)
assert "`r(v1)'" == "3"
capture confirm file "`Z'/raw/src/hand/population.csv.gz"
assert _rc != 0

*------------------------------------------------------------------
* ERR-10b. overwrite in a reviewer session stops (459); replace stops (198) and names overwrite
*------------------------------------------------------------------
_run "`lf'" dw_download_raw "`site'/population.csv.gz", to("src/reviewer/population.csv.gz") overwrite
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_download_raw] WRITE_NOT_ALLOWED: A reviewer session does not replace a downloaded file."
assert r(found) == "1"
_run "`lf'" dw_download_files using "`d'/any.csv", sector(census) overwrite(pop)
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_download_files] WRITE_NOT_ALLOWED: A reviewer session does not replace a downloaded file."
assert r(found) == "1"
_run "`lf'" dw_download_raw "`site'/population.csv.gz", to("src/reviewer/population.csv.gz") replace
assert r(rc) == 198
_log_has "`lf'" "The option replace was renamed overwrite in v0.21.0."
assert r(found) == "1"
_run "`lf'" dw_download_files using "`d'/any.csv", sector(census) replace(pop)
assert r(rc) == 198
_log_has "`lf'" "The option replace() was renamed overwrite() in v0.21.0."
assert r(found) == "1"

*------------------------------------------------------------------
* ERR-11. a reviewer's download into the deposit or into Z: stops (459)
*------------------------------------------------------------------
foreach root in "`T'" "`Z'" {
    global teamsRawData "`root'/raw"
    _run "`lf'" dw_download_raw "`site'/population.csv.gz", to("src/reviewer/population.csv.gz")
    assert r(rc) == 459
    _log_has "`lf'" "A reviewer session does not download into the deposit"
    assert r(found) == "1"
    _absent "`root'/raw/src/reviewer/population.csv.gz"
}
global dw_mode "producer"
global teamsRawData "`T'/raw"

*------------------------------------------------------------------
* DET-06. when only the copy to Z: fails the file stays saved, the command says so, and the next call completes the copy
*------------------------------------------------------------------
* A file where Z: needs a folder.
_put "`Z'/raw/blocked" "a file, not a folder"
_run "`lf'" dw_download_raw "`site'/population.csv.gz", to("blocked/population.csv.gz")
assert r(rc) == 0
_log_has "`lf'" "population.csv.gz is saved in the raw data folder, but the copy to Z: failed"
assert r(found) == "1"
quietly _dw_sha256 using "`T'/raw/blocked/population.csv.gz"
assert lower("`r(sha256)'") == "`sha_a'"
erase "`Z'/raw/blocked"
dw_download_raw "`site'/population.csv.gz", to("blocked/population.csv.gz")
assert "`r(status)'" == "same" & "`r(warning)'" == ""
quietly _dw_sha256 using "`Z'/raw/blocked/population.csv.gz"
assert lower("`r(sha256)'") == "`sha_a'"
_dw_json using "`Z'/raw/blocked/population.csv.gz.provenance.json", keys(metadata.downloads)
assert "`r(v1)'" == "2"

*------------------------------------------------------------------
* DET-07. dw_download_files downloads a list from a CSV file, returns each file's status, and leaves the data in memory alone
*------------------------------------------------------------------
_put "`d'/list.csv" "key,url,rel_path" "pop,`site'/population.csv.gz,census/2024/population.csv.gz" "codes,`site'/codes.zip,census/2024/codes.zip"
clear
quietly set obs 3
gen byte mine = _n
datasignature
local sig "`r(datasignature)'"
capture frame drop got
dw_download_files using "`d'/list.csv", sector(census) vintage(2024) frame(got)
assert r(n) == 2 & r(n_failed) == 0 & "`r(keys)'" == "pop codes" & "`r(status)'" == "new new"
assert `"`r(sha256)'"' != "" & "`r(record)'" == ""
local shas `"`r(sha256)'"'
assert `"`: word 1 of `shas''"' == "`sha_a'"
datasignature
assert "`r(datasignature)'" == "`sig'" & _N == 3
frame got {
    assert _N == 2 & key[1] == "pop" & file[1] == "census/2024/population.csv.gz" & status[2] == "new"
    assert bytes[1] == 104 & sha256[1] == "`sha_a'" & same_as_deposit[1] == 1
}
frame drop got
confirm file "`Z'/raw/census/2024/codes.zip"

*------------------------------------------------------------------
* META-03. with $dw_records_dir the list leaves download.json in a folder of its own beside the runs, one entry per file
*------------------------------------------------------------------
local P "`d'/project"
_dw_files mkdir "`P'"
global projectFolder "`P'"
global dw_records_dir "records"
global repoBranch "main"
global repoCommit "abc1234"
* The list as the data in memory.
clear
quietly set obs 2
gen str10 key = cond(_n == 1, "pop", "codes")
gen str244 url = cond(_n == 1, "`site'/population.csv.gz", "`site'/codes.zip")
gen str80 rel_path = cond(_n == 1, "census/2024/population.csv.gz", "census/2024/codes.zip")
dw_download_files, sector(census) vintage(2024)
assert r(n) == 2 & r(n_failed) == 0 & "`r(status)'" == "same same"
local mf "`r(record)'"
assert _N == 2 & key[2] == "codes"
confirm file "`mf'"
assert ustrregexm("`mf'", "^`P'/records/census/runs/[0-9]{8}T[0-9]{6}Z_producer_[^/]+/download\.json$")
_dw_json using "`mf'", keys(format run sector vintage mode user branch commit toolkit files_listed files_failed files files[1].key files[1].file files[1].url files[1].status files[1].bytes files[1].sha256 files[1].same_as_deposit files[2].key started finished)
assert r(ok) == 1 & "`r(v1)'" == "dw_download.record/1" & "`r(v3)'" == "census" & "`r(v4)'" == "2024"
assert strpos("`mf'", "/`r(v2)'/download.json") > 0
assert "`r(v5)'" == "producer" & "`r(v6)'" != "" & "`r(v7)'" == "main" & "`r(v8)'" == "abc1234" & "`r(v9)'" != ""
assert "`r(v10)'" == "2" & "`r(v11)'" == "0" & "`r(v12)'" == "2"
assert "`r(v13)'" == "pop" & "`r(v14)'" == "census/2024/population.csv.gz" & "`r(v15)'" == "`site'/population.csv.gz"
assert "`r(v16)'" == "same" & "`r(v17)'" == "104" & "`r(v18)'" == "`sha_a'" & "`r(t19)'" == "true" & "`r(v20)'" == "codes"
assert ustrregexm("`r(v21)'", "^[0-9]{4}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$") & "`r(v22)'" >= "`r(v21)'"
local run1 "`r(v2)'"

*------------------------------------------------------------------
* META-04. a producer's manifest is copied to the shared stores under the same path
*------------------------------------------------------------------
foreach root in "`T'" "`Z'" {
    confirm file "`root'/records/census/runs/`run1'/download.json"
    quietly _dw_sha256 using "`root'/records/census/runs/`run1'/download.json"
    local s1 "`r(sha256)'"
    quietly _dw_sha256 using "`mf'"
    assert "`s1'" == "`r(sha256)'"
}

*------------------------------------------------------------------
* ERR-12. a file of the list that fails does not stop the others: they are saved, the manifest names the failure, then the command stops (459)
*------------------------------------------------------------------
sleep 1100
_put "`d'/list2.csv" "key,url,rel_path" "gone,`site'/absent.csv.gz,census/2025/absent.csv.gz" "pop,`site'/population.csv.gz,census/2025/population.csv.gz" "cut,`site'/cut_short.csv.gz,census/2025/cut_short.csv.gz"
capture frame drop got
_run "`lf'" dw_download_files using "`d'/list2.csv", sector(census) vintage(2025) frame(got)
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_download_files] 2 of 3 files failed:"
assert r(found) == "1"
_log_has "`lf'" "absent.csv.gz could not be downloaded"
assert r(found) == "1"
_log_has "`lf'" "cut_short.csv.gz: the gzip file cannot be read to its end"
assert r(found) == "1"
confirm file "`T'/raw/census/2025/population.csv.gz"
_absent "`T'/raw/census/2025/absent.csv.gz"
_absent "`T'/raw/census/2025/cut_short.csv.gz"
frame got: assert _N == 1 & key[1] == "pop" & status[1] == "new"
frame drop got
_dw_files dirs "`P'/records/census/runs"
assert r(n) == 2
local runs `"`r(dirs)'"'
local run2 : list runs - run1
local run2 = strtrim("`run2'")
_dw_json using "`P'/records/census/runs/`run2'/download.json", keys(files_listed files_failed files[1].status files[1].error files[1].sha256 files[2].status files[3].status files[3].error)
assert "`r(v1)'" == "3" & "`r(v2)'" == "2" & "`r(v3)'" == "failed" & "`r(t5)'" == ""
assert strpos(`"`r(v4)'"', "[cso_toolkit.dw_download_raw] SOURCE_NO_ANSWER: absent.csv.gz could not be downloaded") == 1
assert "`r(v6)'" == "new" & "`r(v7)'" == "failed" & strpos(`"`r(v8)'"', "cannot be read to its end") > 0
confirm file "`Z'/records/census/runs/`run2'/download.json"

*------------------------------------------------------------------
* DET-08. overwrite() names, by key, the files of the list that may replace a different file; the others stop
*------------------------------------------------------------------
sleep 1100
_put "`d'/list3.csv" "key,url,rel_path" "pop,`site'/population_corrected.csv.gz,census/2024/population.csv.gz" "codes,`site'/codes.zip,census/2024/codes.zip"
_run "`lf'" dw_download_files using "`d'/list3.csv", sector(census)
assert r(rc) == 459
_log_has "`lf'" "population.csv.gz is different from the file already in"
assert r(found) == "1"
quietly _dw_sha256 using "`T'/raw/census/2024/population.csv.gz"
assert lower("`r(sha256)'") == "`sha_a'"
sleep 1100
dw_download_files using "`d'/list3.csv", sector(census) overwrite(pop)
assert "`r(status)'" == "replaced same" & r(n_failed) == 0
quietly _dw_sha256 using "`T'/raw/census/2024/population.csv.gz"
assert lower("`r(sha256)'") == "`sha_b'"

*------------------------------------------------------------------
* ERR-13. a list without its columns, with a key twice, an unknown key in overwrite() or a sector that is not one name stops (198) before any download
*------------------------------------------------------------------
_dw_files dirs "`P'/records/census/runs"
local nruns = r(n)
_put "`d'/bad1.csv" "key,address,rel_path" "pop,`site'/population.csv.gz,x/population.csv.gz"
_run "`lf'" dw_download_files using "`d'/bad1.csv", sector(census)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_download_files] The list must have at least one row and the columns key, url and rel_path"
assert r(found) == "1"
_run "`lf'" dw_download_files using "`d'/none.csv", sector(census)
assert r(rc) == 198
_put "`d'/bad2.csv" "key,url,rel_path" "pop,`site'/population.csv.gz,x/population.csv.gz" "pop,`site'/codes.zip,x/codes.zip"
_run "`lf'" dw_download_files using "`d'/bad2.csv", sector(census)
assert r(rc) == 198
_log_has "`lf'" "the same key or rel_path twice"
assert r(found) == "1"
_run "`lf'" dw_download_files using "`d'/list.csv", sector(census) overwrite(other)
assert r(rc) == 198
_log_has "`lf'" "overwrite() names a file that is not in the list: other"
assert r(found) == "1"
foreach bad in "" "two words" "a/b" "-x" {
    _run "`lf'" dw_download_files using "`d'/list.csv", sector(`bad')
    assert r(rc) == 198
    _log_has "`lf'" "sector() must be one name"
    assert r(found) == "1"
}
_absent "`T'/raw/x/population.csv.gz"
_dw_files dirs "`P'/records/census/runs"
assert r(n) == `nruns'

*------------------------------------------------------------------
* DET-09. a reviewer's list is saved in the sandbox, and its manifest stays in the project's records only
*------------------------------------------------------------------
sleep 1100
global dw_mode "reviewer"
global teamsRawData "`SB'/raw"
_dw_files dirs "`T'/records/census/runs"
local shared = r(n)
dw_download_files using "`d'/list.csv", sector(census) vintage(2024)
assert "`r(status)'" == "new new"
local mf "`r(record)'"
assert ustrregexm("`mf'", "/records/census/runs/[0-9]{8}T[0-9]{6}Z_reviewer_[^/]+/download\.json$")
_dw_json using "`mf'", keys(mode files[1].same_as_deposit files[2].same_as_deposit)
* The deposit now has the corrected population file, and the same codes.
assert "`r(v1)'" == "reviewer" & "`r(t2)'" == "false" & "`r(t3)'" == "true"
confirm file "`SB'/raw/census/2024/population.csv.gz"
_dw_files dirs "`T'/records/census/runs"
assert r(n) == `shared'

*------------------------------------------------------------------
* DET-10. a gzip file of two members is saved as published: it is read to its end as a file of one member is
* REG-620
*------------------------------------------------------------------
quietly _dw_sha256 using "`S'/two_members.csv.gz"
local sha_m = lower("`r(sha256)'")
dw_download_raw "`site'/two_members.csv.gz", to("src/2024/two_members.csv.gz")
assert "`r(status)'" == "new" & r(bytes) == 209 & "`r(sha256)'" == "`sha_m'"
quietly _dw_sha256 using "`SB'/raw/src/2024/two_members.csv.gz"
assert lower("`r(sha256)'") == "`sha_m'"
confirm file "`SB'/raw/src/2024/two_members.csv.gz.provenance.json"

*------------------------------------------------------------------
* ERR-14. a gzip file cut in the first bytes of its second member is refused (459), as in R and Python
* REG-620
*------------------------------------------------------------------
foreach f in cut_header cut_start {
    _run "`lf'" dw_download_raw "`site'/`f'.csv.gz", to("src/2024/`f'.csv.gz")
    assert r(rc) == 459
    _log_has "`lf'" "`f'.csv.gz: the gzip file cannot be read to its end"
    assert r(found) == "1"
    _absent "`SB'/raw/src/2024/`f'.csv.gz"
}

foreach g of local GL {
    global `g' ""
}
display as result "PASS: dw_download_raw and dw_download_files."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
