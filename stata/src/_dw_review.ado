*! version 1.1 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_review -- what a reviewer's dw_save says about the deposit.
*
* Internal (dw_save). Stata sibling of r/R/dw_review.R and
* python/src/dw_review.py: the same statuses, the same line, the same
* review file, byte for byte.
*
* In reviewer mode dw_save writes to the sandbox, never to the deposit.
* This then checks the file it wrote against the deposited file of the
* same place:
*
*   same            the two files have the same bytes;
*   same rows       the bytes differ, the rows and the columns do not (the
*                   rows compared by key);
*   differs         the bytes differ, and the rows or the columns differ, or
*                   the rows were not compared;
*   not deposited   the deposit has no such file;
*   not checked     the file could not be checked here: the deposit's folder
*                   is not on this machine (a library that is not synced),
*                   or the deposited file has no provenance record and could
*                   not be hashed (too large, or no hasher), or its record
*                   holds no SHA-256 and the file is not there, or the file
*                   just written could not be hashed (no hasher runs). The
*                   entry is written in every case, as R and Python write it.
*
* The deposited file is not read when it has a provenance record
* (<file>.provenance.json, which dw_save writes beside every file it
* deposits): the record holds its SHA-256, its rows, its key columns and
* the user who deposited it.
*
* When the profile sets $dw_records_dir, each check is also written into
* a review file, <dw_records_dir>/<folder>/review.yml, one per folder of
* the working data, one entry per file. The only date in it is the
* deposit's, and it holds no path, so a rerun with the same result leaves it byte for byte as it was.
* It names the producer (from the deposit's record) and the reviewer (the
* user of the session) of each file. It covers the parts of the folder its
* entries are in (a vintage's subfolder, or . for the folder's own files):
* the deposited files of those parts that were not rerun are listed
* (not_rerun), and the deposit's other parts too (not_covered). An entry
* stays while its file is in the sandbox. The reviewer's report,
* report_reviewer.md, is made from its entries, beside it, and says when the
* review was made.
*
*   _dw_review , path(<file written>) rows(<#>) [isid(<names>) sha(<hex>)
*                user(<name>) fmt(dta|csv|tsv|csv.gz|tsv.gz)
*                fill(reproduced|all|none)]
*
* A .dta file holds the time it was written, so two saves of the same data
* never have the same bytes: its rows are compared, as a .csv's and .tsv's
* are. $dw_review_hash_max (bytes, default 1 GiB) is the largest deposited
* file without a record that is hashed; $dw_review_compare_max (bytes,
* default 200 MiB) the largest file whose rows are compared.
*
* A file that is the same as the deposit's, or has the same rows, is also
* looked for on Z:, and added there when it is missing (_dw_z_check). Its
* entry then says what Z: has (z: status and filled_by).
*
* Never stops: dw_save calls it under -capture-, with the file written.
*
* Returns r(status) (empty when there was nothing to check against),
* r(producer), r(reviewer), r(file) (the review file, when one was
* written), r(z) and r(z_filled_by) and, when the rows were compared, r(added), r(removed),
* r(changed), r(cols_added) and r(cols_removed).

cap program drop _dw_review
program define _dw_review, rclass
    version 16
    gettoken sub rest : 0, parse(" ,")
    if "`sub'" == "produced" {
        _dw_produced `rest'
        return add
        exit
    }
    if "`sub'" == "reads" {
        _dw_reads `rest'
        return add
        exit
    }
    if "`sub'" == "byzip" {
        _dw_reads_byzip `rest'
        return add
        exit
    }
    if "`sub'" == "filesread" {
        gettoken base 0 : rest
        syntax , FOLDER(string) ROLE(string)
        mata: st_local("rc", strofreal(_dwrd_report(st_local("base"), st_local("folder"), _dwrd_read(st_local("base") + "/reads.yml"), st_local("role"))))
        if `rc' exit `rc'
        exit
    }
    syntax , PATH(string) ROWS(integer) [ ISID(string) SHA(string) USER(string) FMT(string) FILL(string) ]
    if "`fill'" == "" local fill "reproduced"
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")

    *----------------------------------------------------------
    * 1. The deposited counterpart: the same path under the canonical
    *    root of the sandbox root the file is in.
    *----------------------------------------------------------
    quietly _dw_normpath `"`path'"', keepcase
    local pn `"`r(path)'"'
    local win = ("`c(os)'" == "Windows")
    local found 0
    foreach root in wrk raw {
        local g = cond("`root'" == "wrk", "teamsWrkData", "teamsRawData")
        local loc `"${`g'}"'
        local can `"${`g'Canonical}"'
        if `"`loc'"' == "" | `"`can'"' == "" continue
        quietly _dw_normpath `"`loc'"', keepcase
        local ln `"`r(path)'"'
        quietly _dw_normpath `"`can'"', keepcase
        local cn `"`r(path)'"'
        local a `"`pn'"'
        local b `"`ln'"'
        local c `"`cn'"'
        if `win' {
            local a = lower(`"`a'"')
            local b = lower(`"`b'"')
            local c = lower(`"`c'"')
        }
        if `"`b'"' == `"`c'"' continue
        if substr(`"`a'"', 1, strlen(`"`b'"') + 1) != `"`b'/"' continue
        local rel = substr(`"`pn'"', strlen(`"`ln'"') + 2, .)
        * Kept in a macro of its own: the loop's is gone once it ends.
        local which "`root'"
        local found 1
        continue, break
    }
    if !`found' exit
    local k = strpos(`"`rel'"', "/")
    * The folder in the deposit and in the sandbox (for the review file's
    * entries, whose files must still be there).
    if `k' == 0 {
        local folder "_root"
        local key `"`rel'"'
        local canon_folder `"`cn'"'
        local sbfolder `"`ln'"'
    }
    else {
        local folder = substr(`"`rel'"', 1, `k' - 1)
        local key = substr(`"`rel'"', `k' + 1, .)
        local canon_folder `"`cn'/`folder'"'
        local sbfolder `"`ln'/`folder'"'
    }
    local ref `"`cn'/`rel'"'
    local file = cond("`folder'" == "_root", `"`key'"', `"`folder'/`key'"')
    * Why a file is not checked, for the line said in step 5; the review
    * file does not keep it.
    local why ""
    * The deposit's own folder is not on this machine (a library that is
    * not synced): nothing here says whether the file was deposited.
    mata: st_local("croot", strofreal(direxists(st_local("cn"))))
    if !`croot' local why "no deposit"

    *----------------------------------------------------------
    * 2. The file just written: its SHA-256 (dw_save's, when it has one).
    *    When it cannot be hashed (no hasher runs) the file is not checked,
    *    and its entry is still written.
    *----------------------------------------------------------
    if "`sha'" == "" {
        capture quietly _dw_sha256 using `"`path'"'
        if !_rc local sha "`r(sha256)'"
    }
    local sha = lower("`sha'")
    if "`sha'" == "" & "`why'" == "" local why "own"

    *----------------------------------------------------------
    * 3. The deposit's record of the file, and its bytes if there is none
    *----------------------------------------------------------
    local status "not deposited"
    local producer ""
    local dsha ""
    local drows ""
    local dat ""
    local dkeys ""
    capture confirm file `"`ref'"'
    local ref_there = (_rc == 0)
    local rec_read 0
    capture confirm file `"`ref'.provenance.json"'
    if !_rc {
        capture quietly _dw_json using `"`ref'.provenance.json"', keys(sha256 user schema.rows isid written_at)
        if !_rc {
            local ok = r(ok)
            forvalues i = 1/5 {
                local t`i' "`r(t`i')'"
                local v`i' `"`r(v`i')'"'
            }
            if `ok' == 1 {
                local rec_read 1
                if "`t1'" == "string" local dsha `"`v1'"'
                if "`t2'" == "string" local producer `"`v2'"'
                if "`t5'" == "string" local dat `"`v5'"'
                if "`t3'" == "number" {
                    local x = real("`v3'")
                    if `x' < . & `x' >= 0 & `x' == floor(`x') local drows = strtrim(strofreal(`x', "%20.0f"))
                }
                if "`t4'" == "array" & "`isid'" == "" {
                    local jk ""
                    forvalues i = 1/`v4' {
                        local jk "`jk' isid[`i']"
                    }
                    if "`jk'" != "" {
                        capture quietly _dw_json using `"`ref'.provenance.json"', keys(`jk')
                        if !_rc {
                            forvalues i = 1/`v4' {
                                if "`r(t`i')'" == "string" local dkeys `"`dkeys' `r(v`i')'"'
                            }
                        }
                    }
                }
            }
        }
    }
    if "`why'" != "" local status "not checked"
    else if `ref_there' | `rec_read' {
        if `"`dsha'"' == "" & !`ref_there' local why "no file"
        if `"`dsha'"' == "" & `ref_there' {
            * No record of the deposited file: its bytes are read to hash them.
            local hmax = real("$dw_review_hash_max")
            if `hmax' >= . local hmax = 2^30
            quietly _dw_files size `"`ref'"'
            if r(size) > `hmax' local why "too large"
            else {
                capture quietly _dw_sha256 using `"`ref'"'
                if !_rc local dsha "`r(sha256)'"
                if `"`dsha'"' == "" local why "unhashed"
            }
        }
        if `"`dsha'"' == "" local status "not checked"
        else {
            local dsha = lower(`"`dsha'"')
            local status = cond(`"`dsha'"' == "`sha'", "same", "differs")
        }
    }

    *----------------------------------------------------------
    * 4. The bytes differ. The rows may still be the same (another order
    *    of rows, another way of writing a number; a .dta's time stamp):
    *    compare them by key when that is cheap.
    *----------------------------------------------------------
    local hasrows 0
    local cadded 0
    local cremoved 0
    local keys `isid'
    if "`keys'" == "" local keys `dkeys'
    if "`status'" == "differs" & "`keys'" != "" & `ref_there' & inlist("`fmt'", "dta", "csv", "tsv") {
        local cmax = real("$dw_review_compare_max")
        if `cmax' >= . local cmax = 200 * 1024^2
        quietly _dw_files size `"`path'"'
        local s1 = r(size)
        quietly _dw_files size `"`ref'"'
        local s2 = r(size)
        if max(`s1', `s2') <= `cmax' {
            local cur `"`path'"'
            local old `"`ref'"'
            local rc 0
            if "`fmt'" != "dta" {
                * Both files are read where they are, with the reader dw_use
                * has: in reviewer mode dw_use reads a sandbox path from the
                * deposit, so the mode is put aside for the two reads.
                tempfile tc to
                local cur `"`tc'.dta"'
                local old `"`to'.dta"'
                local mode_was `"$dw_mode"'
                * Data the caller has preserved cannot be preserved again:
                * the rows are then not compared.
                capture preserve
                local rc = _rc
                if !`rc' {
                    global dw_mode ""
                    capture {
                        global CSO_UNLISTED 1
                        quietly dw_use, filename(`"`path'"') verify_z(off)
                        quietly save `"`cur'"', replace
                        global CSO_UNLISTED 1
                        quietly dw_use, filename(`"`ref'"') verify_z(off)
                        quietly save `"`old'"', replace
                    }
                    local rc = _rc
                    global dw_mode `"`mode_was'"'
                    restore
                }
            }
            if !`rc' {
                local was_off "$DW_WARN_OFF"
                global DW_WARN_OFF 1
                capture quietly dw_compare, current(`"`cur'"') reference(`"`old'"') idvars(`keys')
                local crc = _rc
                global DW_WARN_OFF "`was_off'"
                if !`crc' {
                    local added = r(n_added)
                    local removed = r(n_removed)
                    local changed = r(n_changed_rows)
                    * dw_compare compares the columns the two have in
                    * common: a column that only one of them has is counted.
                    local cadded : word count `r(col_only_cur)'
                    local cremoved : word count `r(col_only_ref)'
                    if `added' < . & `removed' < . & `changed' < . {
                        local hasrows 1
                        if !`added' & !`removed' & !`changed' & !`cadded' & !`cremoved' local status "same rows"
                    }
                }
            }
            if "`fmt'" != "dta" {
                capture erase `"`cur'"'
                capture erase `"`old'"'
            }
        }
    }

    *----------------------------------------------------------
    * 5. The line: what reproduces is said like the rest of dw_save; what
    *    does not is said always.
    *----------------------------------------------------------
    local who ""
    if `"`producer'"' != "" local who `" (deposited by `producer')"'
    if "`status'" == "same" {
        if `verbose' noi di as txt `"{pstd}dw_save: review: `file' is the same as the deposit, byte for byte`who'{p_end}"'
    }
    else if "`status'" == "same rows" {
        if `verbose' noi di as txt `"{pstd}dw_save: review: `file' has the same rows as the deposit; the bytes differ`who'{p_end}"'
    }
    else if "`status'" == "not deposited" {
        if `verbose' noi di as txt `"{pstd}dw_save: review: `file' is not in the deposit, so there is nothing to compare it with{p_end}"'
    }
    else if "`status'" == "differs" & `hasrows' {
        local colpart ""
        if `cadded' | `cremoved' local colpart "; `cadded' columns added, `cremoved' removed"
        noi di as txt `"{pstd}dw_save: review: `file' DIFFERS from the deposit: `added' rows added, `removed' removed, `changed' changed`colpart'`who'{p_end}"'
    }
    else if "`status'" == "differs" {
        noi di as txt `"{pstd}dw_save: review: `file' DIFFERS from the deposit; the rows were not compared`who'{p_end}"'
    }
    else {
        if "`why'" == "no deposit" local reason `"the deposit's folder `cn' is not on this machine (is that library synced?), so nothing says whether the file was deposited"'
        else if "`why'" == "own" local reason "it could not be hashed here (no hasher runs), so it was not compared with the deposit"
        else if "`why'" == "no file" local reason "the deposit's provenance record of it holds no SHA-256, and the file is not there to hash"
        else if "`why'" == "unhashed" local reason "the deposit has no provenance record of it, and the file could not be hashed here (no hasher runs, or it could not be read)"
        else local reason "the deposit has no provenance record of it and the file is too large to hash (it is larger than \$dw_review_hash_max, 1 GiB unless set)"
        noi di as txt `"{pstd}dw_save: review: `file' was NOT CHECKED: `reason'{p_end}"'
    }

    *----------------------------------------------------------
    * 6. The copy on Z:, of a file that is reproduced
    *----------------------------------------------------------
    local z_status "not checked"
    local z_by ""
    _dw_publish_check places `"`path'"'
    if `"`r(teams)'"' != "" _dw_manifest look `"`r(teams)'"', fn(dw_save)
    if inlist("`status'", "same", "same rows") {
        _dw_z_check check `"`path'"', fn(dw_save) review(`status') sha(`sha') fill(`fill')
        local z_status "`r(status)'"
        local z_by `"`r(filled_by)'"'
    }

    *----------------------------------------------------------
    * 7. The review file, for the working data, when the profile names
    *    the folder for records
    *----------------------------------------------------------
    local rfile ""
    local rdir = strtrim(`"$dw_records_dir"')
    if `"`rdir'"' != "" & "`which'" == "wrk" {
        if !ustrregexm(`"`rdir'"', "^([A-Za-z]:|[/\\~])") {
            if `"$projectFolder"' == "" {
                _dw_warn REVIEW_NO_FOLDER, fn(dw_save) ///
                    message("The global dw_records_dir is a relative folder and the global projectFolder is not set; no review file was written.") ///
                    why("the review file goes to the project's folder for records.") ///
                    fix("run the project profile, or give dw_records_dir as a full path.")
                local rdir ""
            }
            else local rdir `"$projectFolder/`rdir'"'
        }
    }
    if `"`rdir'"' != "" & "`which'" == "wrk" {
        * The deposited files of the folder that have a record: those of a
        * part the review covers with no entry are listed as not rerun, so
        * a run of some of a part's files cannot read as a review of all of
        * them; the other parts are listed as not covered.
        quietly _dw_files list `"`canon_folder'"', pattern("[.]provenance[.]json$")
        local deplist `"`r(files)'"'
        quietly _dw_files mkdir `"`rdir'/`folder'"'
        local rfile `"`rdir'/`folder'/review.yml"'
        local srows "`rows'"
        capture quietly _dw_utc
        local now = cond(_rc, "time not known", "`r(now)'")
        local notwritten ""
        * The run writes this file, so it is not only read.
        _dw_reads `"`path'"', fill(none) dir(`"`rdir'"')
        mata: _dw_review_write()
        if "`notwritten'" != "" _dw_warn REVIEW_CHECK_FAILED, fn(dw_save) path(`"`path'"') ///
            message(`"The review file `rfile' could not be written (error `notwritten'); it was left as it was. The file itself was written."') ///
            why("the review file is open in another program, or the folder for records cannot be written to.") ///
            fix("close the review file, then save the file again.")
    }

    return local status "`status'"
    return local producer `"`producer'"'
    return local reviewer `"`user'"'
    return local file `"`rfile'"'
    return local z "`z_status'"
    return local z_filled_by `"`z_by'"'
    if `hasrows' {
        return scalar added = `added'
        return scalar removed = `removed'
        return scalar changed = `changed'
        return scalar cols_added = `cadded'
        return scalar cols_removed = `cremoved'
    }
end

* ----------------------------------------------------------------------------
* The files that were read
*
* Every file of the deposit that dw_use reads in a session with a mode is
* listed in <dw_records_dir>/<folder>/reads.yml: its content, its record, and
* who first read that content in each role. The section "Files read" of the
* folder's report for that role is made from it. Reading a file does not
* confirm it, so a reviewer's read of one that is not complete on Z: only says
* so there; with $dw_fill_z all it is added to Z:, and the mark says "not
* reproduced". What the toolkit reads for itself is listed only when it is not
* complete on Z:. A zip that dw_unzip extracts is listed as a file that was
* read; a file of that zip is then left out, so that one input has one line.
* Parity cases review_z, read_records and unzip_reads.
*
*   _dw_review reads "<file>", fill(<word>) [dir(<folder for records>)
*                    mode(<role>) sha(<hex>) state(<word>) zfound(<word>)
*                    fn(<command>) byzip]
*       Says nothing of a file outside the deposit. What Z: has is not looked
*       at when Z: is not connected, nor for a file that a reviewer's run
*       writes itself (the sandbox has it, and not as a staged copy). mode(),
*       sha() and state() are what dw_use found (_dw_read_keep); without them,
*       a read of the toolkit's own or a save. zfound(): same or differs, when
*       the read compared the copy on Z: with the deposit's file; without it the
*       entry says there. fn(): the command that read the file, for the
*       messages. byzip: the file's zip is listed. Called under -capture-.
*   _dw_review byzip "<record>", teams(<the file in the deposit>) mode(<role>)
*       r(byzip): byzip when reads.yml has the zip that the file of this
*       record was extracted from, for the same role and with the content the
*       record names. A file that was read and not extracted by that role
*       keeps its line, since nothing else names it.
*   _dw_review filesread "<folder of the reports>", folder(<name>) role(<role>)
*       Brings the section "Files read" of that role's report up to date.
* ----------------------------------------------------------------------------
cap program drop _dw_reads
program define   _dw_reads, rclass
    version 16
    syntax anything(name=path id="path"), FILL(string) [ DIR(string) MODE(string) SHA(string) STATE(string) ZFOUND(string) FN(string) BYZIP ]
    local path `path'
    if "`fn'" == "" local fn "dw_use"
    _dw_publish_check places `"`path'"'
    foreach k in teams z folder z_state {
        local `k' `"`r(`k')'"'
    }
    local seen = `"`z'"' != "" & "`z_state'" == "here"
    if `"`teams'"' == "" | ("`mode'" == "" & !`seen') exit
    local z_file 0
    local z_side 0
    foreach s in teams z {
        if `"``s''"' == "" continue
        mata: st_local("`s'_file", strofreal(fileexists(st_local("`s'"))))
        mata: st_local("`s'_side", strofreal(fileexists(st_local("`s'") + ".provenance.json")))
    }
    if !`teams_file' exit
    local own 0
    foreach k in Wrk Raw {
        if `"${teams`k'DataCanonical}"' == "" | `"${teams`k'Data}"' == "" continue
        _dw_swap_root `"`teams'"' `"${teams`k'DataCanonical}"' `"${teams`k'Data}"'
        if r(same_root) continue
        local mine `"`r(path)'"'
        if `"`mine'"' == "" continue
        mata: st_local("own", strofreal(st_local("own") == "1" | (fileexists(st_local("mine")) & !fileexists(st_local("mine") + ".staged.json"))))
    }
    local z_by ""
    local z_status = cond(!`seen', "", cond(!`z_file', "missing", cond(`teams_side' & !`z_side', "no record", "there")))
    if !`own' & !inlist("`z_status'", "", "there") & "`fill'" == "all" {
        _dw_z_check check `"`teams'"', fn(`fn') review(not reproduced) fill(all)
        local z_status "`r(status)'"
        local z_by `"`r(filled_by)'"'
    }
    if "`z_status'" == "there" & "`zfound'" != "" local z_status "`zfound'"
    return local z "`z_status'"
    return local z_filled_by `"`z_by'"'

    if `"`dir'"' == "" {
        local dir = subinstr(strtrim(`"$dw_records_dir"'), "\", "/", .)
        if `"`dir'"' == "" exit
        if !ustrregexm(`"`dir'"', "^([A-Za-z]:|[/~])") {
            if `"$projectFolder"' == "" {
                * Said only when there is a file to list.
                if `own' | !inlist("`z_status'", "missing", "no record", "differs", "filled") exit
                _dw_warn REVIEW_NO_FOLDER, fn(`fn') ///
                    message("The global dw_records_dir is a relative folder and the global projectFolder is not set; no list of the files only read was written.") ///
                    why("the list of the files only read goes to the project's folder for records.") ///
                    fix("run the project profile, or give dw_records_dir as a full path.")
                exit
            }
            local dir = subinstr(`"$projectFolder/`dir'"', "\", "/", .)
        }
    }
    _dw_swap_root `"`teams'"' `"$teamsFolderCanonical"'
    local rel `"`r(rel)'"'
    if `"`rel'"' == "" {
        quietly _dw_run_list place `"`teams'"'
        local rel `"`r(place)'"'
    }
    if "`mode'" != "" {
        _dw_current_user me
        quietly _dw_utc
        local now "`r(now)'"
    }
    local rfile `"`dir'/`folder'/reads.yml"'
    local put 0
    mata: _dwrd_lines()
    if `put' exit `put'
end

cap program drop _dw_reads_byzip
program define   _dw_reads_byzip, rclass
    version 16
    syntax anything(name=rec id="record"), MODE(string) [ TEAMS(string) ]
    local rec `rec'
    local dir = subinstr(strtrim(`"$dw_records_dir"'), "\", "/", .)
    if `"`teams'"' == "" | `"`dir'"' == "" exit
    if !ustrregexm(`"`dir'"', "^([A-Za-z]:|[/~])") {
        if `"$projectFolder"' == "" exit
        local dir = subinstr(`"$projectFolder/`dir'"', "\", "/", .)
    }
    capture quietly _dw_json using `"`rec'"', keys(metadata.zip metadata.zip_sha256 metadata.zip_member)
    if _rc exit
    if "`r(t1)'" != "string" | "`r(t2)'" != "string" | "`r(t3)'" != "string" exit
    foreach p in "1 zip" "2 sha" "3 member" {
        gettoken i to : p
        local to = strtrim("`to'")
        mata: st_local("`to'", st_global("r(v`i')"))
    }
    local cut = strlen(`"`teams'"') - strlen(`"`member'"') - 1
    if `cut' < 1 exit
    if substr(`"`teams'"', `cut' + 1, .) != `"/`member'"' exit
    * The zip is beside the folder its files are in.
    local beside = substr(`"`teams'"', 1, `cut')
    local beside = substr(`"`beside'"', 1, strrpos(`"`beside'"', "/"))
    local zip = `"`beside'"' + substr(`"`zip'"', strrpos(`"`zip'"', "/") + 1, .)
    _dw_publish_check places `"`zip'"'
    local folder `"`r(folder)'"'
    _dw_swap_root `"`zip'"' `"$teamsFolderCanonical"'
    local rel `"`r(rel)'"'
    if `"`rel'"' == "" {
        quietly _dw_run_list place `"`zip'"'
        local rel `"`r(place)'"'
    }
    mata: st_local("byzip", _dwrd_has(st_local("dir") + "/" + st_local("folder") + "/reads.yml", st_local("rel"), strlower(st_local("sha")), st_local("mode")) ? "byzip" : "")
    return local byzip "`byzip'"
end

* ----------------------------------------------------------------------------
* The producer's report
*
* When the profile sets $dw_records_dir, a producer's dw_save of a file of the
* working data puts an entry into <dw_records_dir>/<folder>/produced.yml: what
* was saved, by whom, whether it changed since the last deposit, whether it is
* in the deposit and on Z:, the codes of the warnings of that save, and the
* inputs its record names. The producer's report, report_producer.md, is made
* from the entries, beside it. Parity case produced_report.
*
*   _dw_review produced before "<file>"
*       Before the file is written. Returns r(on), 1 when an entry is to be
*       written, r(was), the SHA-256 in the deposit's record, and r(there), 1
*       when the deposit has the file.
*   _dw_review produced after "<file>", rows(<#>) from(<#>) there(<0|1>)
*       [was(<hex>) keys(<names>) sha(<hex>) user(<name>)]
*       Once the copies are made. from(): how many warnings and notes the
*       session had when the save began. sha(): the SHA-256 in the record that
*       this save wrote; empty when it wrote none.
* ----------------------------------------------------------------------------
cap program drop _dw_produced
program define   _dw_produced, rclass
    version 16
    gettoken sub 0 : 0
    if "`sub'" == "before" {
        args sub path
        return scalar on = 0
        if strtrim(`"$dw_records_dir"') == "" exit
        _dw_publish_check places `"`path'"'
        local teams `"`r(teams)'"'
        if `"`teams'"' == "" | !r(wrk) exit
        local was ""
        mata: st_local("there", strofreal(fileexists(st_local("teams"))))
        mata: st_local("side", strofreal(fileexists(st_local("teams") + ".provenance.json")))
        if `side' {
            capture quietly _dw_json using `"`teams'.provenance.json"', keys(sha256)
            if !_rc {
                if "`r(t1)'" == "string" local was = lower(`"`r(v1)'"')
            }
        }
        return scalar on = 1
        return scalar there = `there'
        return local was "`was'"
        exit
    }
    syntax anything(name=path id="path"), ROWS(string) FROM(integer) THERE(integer) [ WAS(string) KEYS(string) SHA(string) USER(string) ]
    local path `path'
    local path = subinstr(`"`path'"', "\", "/", .)

    quietly dw_warnings, from(`from')
    local codes "`r(warning_codes)' `r(note_codes)'"
    local codes : list uniq codes
    local codes : list sort codes

    _dw_publish_check places `"`path'"'
    foreach k in teams z folder key z_state {
        local `k' `"`r(`k')'"'
    }
    local deposit = r(deposit)

    local rdir = subinstr(strtrim(`"$dw_records_dir"'), "\", "/", .)
    if !ustrregexm(`"`rdir'"', "^([A-Za-z]:|[/~])") {
        if `"$projectFolder"' == "" {
            _dw_warn REVIEW_NO_FOLDER, fn(dw_save) ///
                message("The global dw_records_dir is a relative folder and the global projectFolder is not set; no producer's report was written.") ///
                why("the producer's report goes to the project's folder for records.") ///
                fix("run the project profile, or give dw_records_dir as a full path.")
            exit
        }
        local rdir = subinstr(`"$projectFolder/`rdir'"', "\", "/", .)
    }

    * What the record of this save says. The record beside the file is of an
    * earlier save when this one wrote none.
    local when ""
    local vintage ""
    local n_inputs 0
    if "`sha'" != "" {
        quietly _dw_json using `"`path'.provenance.json"', keys(user written_at vintage metadata.vintage metadata.inputs)
        if r(ok) {
            foreach p in "1 user" "2 when" "3 vintage" "4 vintage" {
                gettoken i to : p
                local to = strtrim("`to'")
                if "`r(t`i')'" == "string" mata: st_local("`to'", st_global("r(v`i')"))
            }
            if "`r(t5)'" == "array" local n_inputs = real("0`r(v5)'")
        }
        forvalues i = 1/`n_inputs' {
            quietly _dw_json using `"`path'.provenance.json"', keys(metadata.inputs[`i'].file metadata.inputs[`i'].sha256 metadata.inputs[`i'])
            local in_f`i' ""
            local in_h`i' ""
            if "`r(t1)'" == "string" mata: st_local("in_f`i'", st_global("r(v1)"))
            if "`r(t2)'" == "string" local in_h`i' `"`r(v2)'"'
            if "`r(t3)'" == "string" mata: st_local("in_f`i'", st_global("r(v3)"))
        }
    }
    else {
        capture quietly _dw_sha256 using `"`path'"'
        if !_rc local sha "`r(sha256)'"
    }
    local sha = lower("`sha'")
    if `"`when'"' == "" {
        quietly _dw_utc
        local when "`r(now)'"
    }
    local changed = cond(!`there', "first deposit", cond("`was'" == "", "not known", cond("`was'" == "`sha'", "no", "yes")))
    quietly dw_toolkit_version
    local with "Stata `=strofreal(c(stata_version))', cso-toolkit `r(version)'"

    local d_state = cond(`deposit', "here", "away")
    foreach s in teams z {
        local state = cond("`s'" == "z", "`z_state'", "`d_state'")
        if "`state'" == "none" local at_`s' "no Z:"
        else if "`state'" != "here" local at_`s' "not connected"
        else mata: st_local("at_`s'", _dwpr_place(st_local("path"), st_local("`s'")))
    }

    local base `"`rdir'/`folder'"'
    quietly _dw_files mkdir `"`base'"'
    local kr = subinstr("`keys'", " ", ", ", .)
    local rc 0
    mata: _dwpr_write()
    if `rc' {
        noi di as error `"{phang}[cso_toolkit.dw_save] The producer's report in `base' could not be written (r(`rc')).{p_end}"'
        exit `rc'
    }
end

capture mata: mata drop _dw_review_write()
capture mata: mata drop _dw_review_q()
capture mata: mata drop _dw_review_unq()
capture mata: mata drop _dw_review_n()
capture mata: mata drop _dw_review_part()
capture mata: mata drop _dw_review_list()
capture mata: mata drop _dw_review_put()
capture mata: mata drop _dw_review_some()
capture mata: mata drop _dw_review_section()
capture mata: mata drop _dw_review_each()
capture mata: mata drop _dw_review_report()
capture mata: mata drop _dwrd_read()
capture mata: mata drop _dwrd_byread()
capture mata: mata drop _dwrd_lines()
capture mata: mata drop _dwrd_role()
capture mata: mata drop _dwrd_has()
capture mata: mata drop _dwrd_section()
capture mata: mata drop _dwrd_report()
capture mata: mata drop _dwpr_place()
capture mata: mata drop _dwpr_size()
capture mata: mata drop _dwpr_read()
capture mata: mata drop _dwpr_write()
capture mata: mata drop _dwpr_lines()
capture mata: mata drop _dwpr_report()

mata:

/* A string as a double-quoted YAML scalar, or null. */
string scalar _dw_review_q(string scalar s)
{
    string scalar bs, dq
    bs = char(92)
    dq = char(34)
    if (s == "") return("null")
    return(dq + subinstr(subinstr(s, bs, bs + bs), dq, bs + dq) + dq)
}

/* The text of a double-quoted YAML scalar; "" for null or anything else. */
string scalar _dw_review_unq(string scalar s)
{
    string scalar bs, dq, t
    bs = char(92)
    dq = char(34)
    if (strlen(s) < 2) return("")
    if (substr(s, 1, 1) != dq | substr(s, strlen(s), 1) != dq) return("")
    t = substr(s, 2, strlen(s) - 2)
    t = subinstr(t, bs + bs, char(1))
    t = subinstr(t, bs + dq, dq)
    return(subinstr(t, char(1), bs))
}

/* A whole number as YAML, or null. */
string scalar _dw_review_n(string scalar s)
{
    return(s == "" ? "null" : s)
}

/* The part of a folder a file is in: its first subfolder (a vintage, as
   <sector>/<vintage>/<name>), or "." for a file directly in the folder. */
string scalar _dw_review_part(string scalar k)
{
    real scalar p
    p = strpos(k, "/")
    return(p ? substr(k, 1, p - 1) : ".")
}

/* A list of a review file: name: [], or one quoted item a line. */
string colvector _dw_review_list(string scalar name, string colvector x)
{
    string colvector out
    real scalar i
    if (!rows(x)) return(name + ": []")
    out = name + ":"
    for (i = 1; i <= rows(x); i++) out = out \ "  - " + _dw_review_q(x[i])
    return(out)
}

/* Put the check into its folder's review file. The entry of the file
   replaces the one that was there; another entry stays while its file is
   in the sandbox, and one whose file is gone (an output renamed or
   removed) is dropped, and said. The review covers the parts of the
   folder its entries are in; a deposited file of a covered part with no
   entry is not rerun, and the deposit's other parts are not covered, so a
   review of one vintage cannot read as a review of the folder. Written by
   hand so that the file is the same bytes whatever wrote it: keys in byte
   order, every string in double quotes, LF line ends. An entry of the old
   file that does not have this format's fields is dropped: the file is
   rewritten from what can be read. Reads the caller's locals. */
void _dw_review_write()
{
    string scalar file, folder, key, ln, t, k, verdict, suffix, sbf
    string colvector L, keys, dep, out, nr, cov, ncov
    string rowvector e, tok
    transmorphic A
    real scalar i, j, infiles, differs, unsure, rc

    file = st_local("rfile")
    folder = st_local("folder")
    A = asarray_create("string", 1)

    /* The entries of the file that is there. */
    L = J(0, 1, "")
    if (fileexists(file)) L = cat(file)
    key = ""
    infiles = 0
    for (i = 1; i <= rows(L); i++) {
        ln = subinstr(L[i], char(13), "")
        if (ln == "files:") {
            infiles = 1
            continue
        }
        if (!infiles) continue
        if (substr(ln, 1, 2) != "  ") {
            infiles = 0
            key = ""
            continue
        }
        if (substr(ln, 1, 4) != "    ") {
            t = substr(ln, 3, .)
            key = ""
            if (substr(t, strlen(t), 1) == ":") key = _dw_review_unq(substr(t, 1, strlen(t) - 1))
            if (key != "") asarray(A, key, J(1, 15, ""))
            continue
        }
        if (key == "") continue
        t = substr(ln, 5, .)
        e = asarray(A, key)
        if (substr(t, 1, 8) == "status: ") e[1] = substr(t, 9, .)
        else if (substr(t, 1, 10) == "producer: ") e[2] = _dw_review_unq(substr(t, 11, .))
        else if (substr(t, 1, 10) == "reviewer: ") e[3] = _dw_review_unq(substr(t, 11, .))
        else if (ustrregexm(t, "^deposited: \{sha256: (.*), rows: ([0-9]+|null)(, at: (.*))?\}")) {
            e[4] = _dw_review_unq(ustrregexs(1))
            e[5] = (ustrregexs(2) == "null" ? "" : ustrregexs(2))
            e[15] = _dw_review_unq(ustrregexs(4))
        }
        else if (ustrregexm(t, "^reviewed: \{sha256: (.*), rows: ([0-9]+|null)\}")) {
            e[6] = _dw_review_unq(ustrregexs(1))
            e[7] = (ustrregexs(2) == "null" ? "" : ustrregexs(2))
        }
        else if (ustrregexm(t, "^rows: \{added: ([0-9]+), removed: ([0-9]+), changed: ([0-9]+)\}")) {
            e[8] = ustrregexs(1)
            e[9] = ustrregexs(2)
            e[10] = ustrregexs(3)
        }
        else if (ustrregexm(t, "^columns: \{added: ([0-9]+), removed: ([0-9]+)\}")) {
            e[11] = ustrregexs(1)
            e[12] = ustrregexs(2)
        }
        else if (ustrregexm(t, "^z: \{status: (.*), filled_by: (.*)\}")) {
            e[13] = _dw_review_unq(ustrregexs(1))
            e[14] = _dw_review_unq(ustrregexs(2))
        }
        asarray(A, key, e)
    }
    keys = asarray_keys(A)
    for (i = 1; i <= rows(keys); i++) {
        e = asarray(A, keys[i])
        if (!anyof(("same", "same rows", "differs", "not deposited", "not checked"), e[1])) asarray_remove(A, keys[i])
    }

    /* An entry whose file is no longer in the sandbox (an output renamed
       or removed) is dropped, and said like the rest of dw_save: it no
       longer describes what the run writes. */
    sbf = st_local("sbfolder")
    keys = asarray_keys(A)
    if (rows(keys)) keys = sort(keys, 1)
    for (i = 1; i <= rows(keys); i++) {
        if (keys[i] == st_local("key") | fileexists(sbf + "/" + keys[i])) continue
        asarray_remove(A, keys[i])
        if (st_local("verbose") == "1") {
            displayas("txt")
            printf("{pstd}dw_save: review: %s is no longer in the sandbox, so its entry in the review file is dropped{p_end}\n",
                   (folder == "_root" ? keys[i] : folder + "/" + keys[i]))
        }
    }

    /* This check. */
    e = J(1, 15, "")
    e[1] = st_local("status")
    e[2] = st_local("producer")
    e[3] = st_local("user")
    e[4] = (e[1] == "not deposited" | e[1] == "not checked" ? "" : st_local("dsha"))
    e[5] = st_local("drows")
    e[6] = st_local("sha")
    e[7] = st_local("srows")
    if (st_local("hasrows") == "1") {
        e[8] = st_local("added")
        e[9] = st_local("removed")
        e[10] = st_local("changed")
        if (st_local("cadded") != "0" | st_local("cremoved") != "0") {
            e[11] = st_local("cadded")
            e[12] = st_local("cremoved")
        }
    }
    e[13] = st_local("z_status")
    e[14] = st_local("z_by")
    e[15] = st_local("dat")
    asarray(A, st_local("key"), e)
    keys = sort(asarray_keys(A), 1)

    /* The parts of the folder the entries are in. */
    cov = J(0, 1, "")
    for (i = 1; i <= rows(keys); i++) {
        t = _dw_review_part(keys[i])
        if (!anyof(cov, t)) cov = cov \ t
    }
    cov = sort(cov, 1)

    /* The deposited files with a record: those of a covered part with no
       entry, and the other parts. Under its own folder; for a file at the
       root, the root's own files only. */
    suffix = ".provenance.json"
    tok = tokens(st_local("deplist"))
    dep = J(0, 1, "")
    ncov = J(0, 1, "")
    for (j = 1; j <= cols(tok); j++) {
        k = tok[j]
        if (substr(k, 1, 1) == char(34) & strlen(k) >= 2) k = substr(k, 2, strlen(k) - 2)
        if (strlen(k) <= strlen(suffix)) continue
        k = substr(k, 1, strlen(k) - strlen(suffix))
        if (folder == "_root" & strpos(k, "/")) continue
        /* A name that starts with a dot is left out, as R and Python leave it out. */
        if (substr(k, 1, 1) == "." | strpos(k, "/.")) continue
        t = _dw_review_part(k)
        if (anyof(cov, t)) {
            // A file whose record a read made is an input that was placed there, not an output.
            if (!asarray_contains(A, k) & !_dwrd_byread(st_local("canon_folder") + "/" + tok[j])) dep = dep \ k
        }
        else if (!anyof(ncov, t)) ncov = ncov \ t
    }
    nr = (rows(dep) ? sort(dep, 1) : dep)
    if (rows(ncov)) ncov = sort(ncov, 1)

    /* The verdict: differs when a file differs; else incomplete when a
       file could not be confirmed or a deposited file of a covered part
       was not rerun; else reproduces. The parts not covered are listed
       apart, and do not change it. */
    differs = 0
    unsure = (rows(nr) > 0)
    for (i = 1; i <= rows(keys); i++) {
        e = asarray(A, keys[i])
        if (e[1] == "differs") differs = 1
        if (e[1] == "not deposited" | e[1] == "not checked") unsure = 1
    }
    verdict = (differs ? "differs" : (unsure ? "incomplete" : "reproduces"))

    out = "# Review of " + folder + ": does a reviewer's run give the deposited files?" \
          "# Written by dw_save() in reviewer mode, one entry per file it wrote. Do not edit." \
          "verdict: " + verdict \
          _dw_review_list("covers", cov) \
          _dw_review_list("not_covered", ncov) \
          "files:"
    for (i = 1; i <= rows(keys); i++) {
        e = asarray(A, keys[i])
        out = out \
            "  " + _dw_review_q(keys[i]) + ":" \
            "    status: " + e[1] \
            "    producer: " + _dw_review_q(e[2]) \
            "    reviewer: " + _dw_review_q(e[3]) \
            "    deposited: {sha256: " + _dw_review_q(e[4]) + ", rows: " + _dw_review_n(e[5]) + ", at: " + _dw_review_q(e[15]) + "}" \
            "    reviewed: {sha256: " + _dw_review_q(e[6]) + ", rows: " + _dw_review_n(e[7]) + "}"
        if (e[8] != "" & e[9] != "" & e[10] != "") {
            out = out \ "    rows: {added: " + e[8] + ", removed: " + e[9] + ", changed: " + e[10] + "}"
        }
        if (e[11] != "" & e[12] != "") {
            out = out \ "    columns: {added: " + e[11] + ", removed: " + e[12] + "}"
        }
        if (e[13] != "") out = out \ "    z: {status: " + _dw_review_q(e[13]) + ", filled_by: " + _dw_review_q(e[14]) + "}"
    }
    out = out \ _dw_review_list("not_rerun", nr)

    /* The reviewer's report, from the same entries. It says when the review
       was made, so it is written each time. */
    rc = _dw_review_put(_dw_review_report(folder, A, keys, nr, ncov, verdict, st_local("now"),
                                          _dwrd_read(substr(file, 1, strlen(file) - strlen("review.yml")) + "reads.yml")),
                        substr(file, 1, strlen(file) - strlen("review.yml")) + "report_reviewer.md")
    st_local("notwritten", rc ? strofreal(rc) : "")

    /* A rerun with the same result leaves the file as it was. */
    for (i = 1; i <= rows(L); i++) L[i] = subinstr(L[i], char(13), "")
    if (rows(L) == rows(out)) {
        if (L == out) return
    }
    /* Written to a temporary file, then copied over the review file: a
       review file that cannot be replaced (open elsewhere, read-only)
       keeps every entry it had, as R and Python leave it when their
       write fails. */
    rc = _dw_review_put(out, file)
    if (rc) st_local("notwritten", strofreal(rc))
}

/* Lines into a file, by way of a temporary file. Returns Stata's code. */
real scalar _dw_review_put(string colvector out, string scalar file)
{
    string scalar tmp, q1, q2
    real scalar i, fh, rc
    tmp = st_tempfilename()
    fh = fopen(tmp, "w")
    for (i = 1; i <= rows(out); i++) fwrite(fh, out[i] + char(10))
    fclose(fh)
    q1 = char(96) + char(34)
    q2 = char(34) + char(39)
    rc = _stata("quietly copy " + q1 + tmp + q2 + " " + q1 + file + q2 + ", replace", 1)
    if (fileexists(tmp)) unlink(tmp)
    return(rc)
}

/* The values that are not empty, each once, in byte order. */
string colvector _dw_review_some(string colvector x)
{
    string colvector y
    y = J(0, 1, "")
    if (rows(x)) y = select(x, x :!= "")
    return(rows(y) ? uniqrows(y) : J(0, 1, ""))
}

/* A section of the report: its title, and one item a line. */
string colvector _dw_review_section(string scalar title, string colvector x)
{
    return("" \ ("## " + title) \ "" \ (rows(x) ? "- " :+ x : "Nothing."))
}

/* The files whose value is v, each with the text. */
string colvector _dw_review_each(string colvector keys, string colvector values, string scalar v, string scalar text)
{
    string colvector k
    k = select(keys, values :== v)
    return(rows(k) ? k :+ text : J(0, 1, ""))
}

/* The lines of the reviewer's report, made from the entries of the folder's
   review file and nothing else, but for the time of the review. */
string colvector _dw_review_report(string scalar folder, transmorphic A, string colvector keys, string colvector nr,
                                   string colvector ncov, string scalar verdict, string scalar now, string matrix rd)
{
    string matrix E
    string colvector out, made, times, seen, z, x, zr
    string rowvector k, t
    string scalar mirror, bar, line
    real scalar i, n

    n = rows(keys)
    E = J(n, 15, "")
    for (i = 1; i <= n; i++) E[i, .] = asarray(A, keys[i])
    for (i = 1; i <= n; i++) if (E[i, 13] == "") E[i, 13] = "not checked"
    z = E[., 13]
    bar = char(92) + "|"
    made = _dw_review_some(E[., 2])
    times = _dw_review_some(E[., 15])
    seen = _dw_review_some(E[., 3])

    /* Z: is looked at for the files that are reproduced. */
    zr = select(z, (E[., 1] :== "same") :| (E[., 1] :== "same rows"))
    k = ("same", "filled", "differs", "missing", "no record", "not checked")
    t = ("in place", "added by a review", "different", "missing", "without its record", "not checked")
    if (!rows(zr)) mirror = "not checked (no file is reproduced)"
    else if (all(zr :== "no Z:")) mirror = "the project names no Z:"
    else {
        mirror = ""
        for (i = 1; i <= cols(k); i++) {
            if (!any(zr :== k[i])) continue
            mirror = mirror + (mirror == "" ? "" : ", ") + strofreal(sum(zr :== k[i])) + " " + t[i]
        }
    }

    line = "not recorded"
    if (rows(made)) line = invtokens(made', ", ") + (rows(times) ? ", " + times[rows(times)] : "")
    out = ("# Reviewer's report: " + folder) \ "" \
        ("> - **Produced by:** " + line) \
        ("> - **Reviewed by:** " + (rows(seen) ? invtokens(seen', ", ") : "not recorded") + ", " + now) \
        "> - **Mode:** reviewer" \ "" \
        ("**Verdict:** " + verdict) \ "" \
        ("**Copies on Z:** " + mirror) \ "" \
        "| File | Result | Rows added | Rows removed | Rows changed | In the deposit | On Z: | Added to Z: by |" \
        "|---|---|---|---|---|---|---|---|"
    for (i = 1; i <= n; i++) {
        out = out \ ("| " + subinstr(keys[i], "|", bar) + " | " + E[i, 1] + " | " + E[i, 8] + " | " + E[i, 9] + " | " + E[i, 10] +
            " | " + (E[i, 1] == "not deposited" ? "no" : (E[i, 1] == "not checked" ? "not checked" : "yes")) +
            " | " + z[i] + " | " + subinstr(E[i, 14], "|", bar) + " |")
    }

    x = J(0, 1, "")
    if (rows(nr)) x = nr :+ ": in the deposit, not rerun."
    for (i = 1; i <= rows(ncov); i++) {
        x = x \ ((ncov[i] == "." ? "The folder's own files" : ncov[i]) + ": not covered by this review.")
    }
    out = out \ _dw_review_section("Not rerun, or not covered", x)
    out = out \ _dw_review_section("Only read, and not complete on Z:",
        _dw_review_each(rd[., 1], rd[., 2], "missing", ": it is not on Z:.") \
        _dw_review_each(rd[., 1], rd[., 2], "no record", ": its record is not on Z:.") \
        _dw_review_each(rd[., 1], rd[., 2], "differs", ": Z: has another file or another record."))
    x = J(0, 1, "")
    for (i = 1; i <= n; i++) {
        if (z[i] == "filled") x = x \ (keys[i] + ": by " + (E[i, 14] == "" ? "somebody" : E[i, 14]) + ".")
    }
    for (i = 1; i <= rows(rd); i++) {
        if (rd[i, 2] == "filled") x = x \ (rd[i, 1] + ": by " + (rd[i, 3] == "" ? "somebody" : rd[i, 3]) + "; only read, not reproduced.")
    }
    out = out \ _dw_review_section("Added to Z:", x)
    out = out \ _dw_review_section("Not confirmed",
        _dw_review_each(keys, E[., 1], "not checked", ": it could not be compared with the deposit."))
    x = J(0, 1, "")
    for (i = 1; i <= n; i++) {
        if (E[i, 1] != "differs") continue
        line = "the rows were not compared."
        if (E[i, 8] != "") {
            line = E[i, 8] + " rows added, " + E[i, 9] + " removed, " + E[i, 10] + " changed" +
                (E[i, 11] == "" ? "." : "; " + E[i, 11] + " columns added, " + E[i, 12] + " removed.")
        }
        x = x \ (keys[i] + ": it differs from the deposit; " + line)
    }
    x = x \ _dw_review_each(keys, E[., 1], "not deposited", ": it is not in the deposit.") \
        _dw_review_each(keys, z, "differs", ": Z: has another file or another record.") \
        _dw_review_each(keys, z, "missing", ": it is not on Z:.") \
        _dw_review_each(keys, z, "no record", ": its record is not on Z:.")
    return(out \ _dw_review_section("For the producer to settle", x) \ _dwrd_section(rd, "reviewer"))
}

/* The entries of reads.yml, one row a file: its path below the deposit's root,
   what Z: has, who added it there, the state of its record, its SHA-256, and
   who first read it as the producer, a reviewer and the publisher. */
string matrix _dwrd_read(string scalar file)
{
    string colvector L
    string matrix R
    string rowvector e
    string scalar t, v
    real scalar i, j
    R = J(0, 8, "")
    if (!fileexists(file)) return(R)
    L = cat(file)
    v = "(null|" + char(34) + ".*?" + char(34) + ")"
    for (i = 1; i <= rows(L); i++) {
        t = subinstr(L[i], char(13), "")
        e = J(1, 8, "")
        if (ustrregexm(t, "^  (.+?): \{z: " + v + ", filled_by: " + v + ", record: " + v + ", sha256: " + v +
                          ", producer: " + v + ", reviewer: " + v + ", publisher: " + v + "\}$")) {
            for (j = 1; j <= 8; j++) e[j] = _dw_review_unq(ustrregexs(j))
        }
        // As v0.21.0 wrote it.
        else if (ustrregexm(t, "^  (.+?): \{z: " + v + ", filled_by: " + v + "\}$")) {
            for (j = 1; j <= 3; j++) e[j] = _dw_review_unq(ustrregexs(j))
        }
        if (e[1] != "") R = R \ e
    }
    return(rows(R) ? sort(R, 1) : R)
}

/* Whether a record was made by a read. */
real scalar _dwrd_byread(string scalar file)
{
    st_local("__dwrd_f", subinstr(file, char(34), ""))
    if (_stata("quietly _dw_json using " + char(96) + char(34) + char(96) + "__dwrd_f'" + char(34) + char(39), 1)) return(0)
    return(st_global("r(top)") == "read")
}

real scalar _dwrd_role(string scalar role)
{
    return(role == "producer" ? 6 : (role == "reviewer" ? 7 : 8))
}

/* Whether reads.yml has a file with this content, read in this role. */
real scalar _dwrd_has(string scalar file, string scalar rel, string scalar sha, string scalar role)
{
    string matrix R
    real scalar i
    R = _dwrd_read(file)
    for (i = 1; i <= rows(R); i++) if (R[i, 1] == rel) return(R[i, 5] == sha & R[i, _dwrd_role(role)] != "")
    return(0)
}

/* The section "Files read" of a report, the last one of each. */
string colvector _dwrd_section(string matrix R, string scalar role)
{
    string colvector out
    string matrix S
    string scalar bar, s
    real scalar i, c
    c = _dwrd_role(role)
    bar = char(92) + "|"
    out = "" \ "## Files read" \ ""
    S = J(0, 8, "")
    for (i = 1; i <= rows(R); i++) if (R[i, c] != "") S = S \ R[i, .]
    if (!rows(S)) return(out \ "Nothing.")
    out = out \ "Reading a file does not say that it was reproduced or compared." \ "" \
        "| File | First read by | SHA-256 | Its record |" \ "|---|---|---|---|"
    for (i = 1; i <= rows(S); i++) {
        s = S[i, 4]
        s = (s == "found" ? "there" : (s == "read" ? "made by a read" : (s == "differs" ? "of another content" : (s == "none" ? "none" : "not known"))))
        out = out \ ("| " + subinstr(S[i, 1], "|", bar) + " | " + subinstr(S[i, c], "|", bar) + " | " +
            (S[i, 5] == "" ? "not known" : substr(S[i, 5], 1, 12)) + " | " + s + " |")
    }
    return(out)
}

/* Bring the section "Files read" of a role's report up to date. The rest of a
   report that is there stays as it was: it says when the files were saved,
   reviewed or checked, and a read changes nothing of that. Returns Stata's
   code. */
real scalar _dwrd_report(string scalar base, string scalar folder, string matrix R, string scalar role)
{
    string colvector old, top, out
    string scalar file
    real scalar i
    file = base + "/report_" + role + ".md"
    old = J(0, 1, "")
    if (fileexists(file)) {
        old = cat(file)
        for (i = 1; i <= rows(old); i++) old[i] = subinstr(old[i], char(13), "")
        top = old
        for (i = 1; i <= rows(old); i++) {
            if (old[i] != "## Files read") continue
            top = (i > 2 ? old[|1 \ i - 2|] : J(0, 1, ""))
            break
        }
    }
    else {
        top = ("# " + strproper(role) + "'s report: " + folder) \ "" \ ("> - **Mode:** " + role) \ "" \
            ("No file was " + (role == "producer" ? "saved" : (role == "reviewer" ? "reviewed" : "checked")) +
             " yet: this report has only the files that were read.")
    }
    out = top \ _dwrd_section(R, role)
    if (rows(old) == rows(out)) if (old == out) return(0)
    return(_dw_review_put(out, file))
}

/* Put the file that was looked at into reads.yml, and, when dw_use read it,
   into the report of its role. Reads the caller's locals; sets put to Stata's
   code when a file could not be written. */
void _dwrd_lines()
{
    string matrix R
    string rowvector e, F
    string colvector L, out
    string scalar file, z, rel, mode, t
    real scalar i, j, c, own, same, rc
    file = st_local("rfile")
    rel = st_local("rel")
    z = st_local("z_status")
    mode = st_local("mode")
    own = (st_local("own") == "1")
    R = _dwrd_read(file)
    e = (rel, J(1, 7, ""))
    out = J(0, 1, "")
    L = J(0, 1, "")
    for (i = 1; i <= rows(R); i++) if (R[i, 1] == rel) e = R[i, .]
    if (rows(R)) {
        R = select(R, R[., 1] :!= rel)
        if (!length(R)) R = J(0, 8, "")
    }
    if (mode != "") {
        // Another content: who read the one before says nothing of this one.
        if (e[5] != st_local("sha")) e = (e[|1 \ 3|], J(1, 5, ""))
        c = _dwrd_role(mode)
        if (st_local("byzip") != "") {
            e[c] = ""
            if (e[6] + e[7] + e[8] == "") e[4] = e[5] = ""
        }
        else {
            e[5] = st_local("sha")
            e[4] = st_local("state")
            if (substr(e[c], 1, strlen(st_local("me")) + 2) != st_local("me") + ", ") e[c] = st_local("me") + ", " + st_local("now")
        }
    }
    if (own) e[2] = e[3] = ""
    else if (!(anyof(("same", "there"), z) & e[2] == "filled")) {
        e[2] = z
        e[3] = st_local("z_by")
    }
    // Without a reader, an entry is there only for what Z: lacks.
    if (e[6] + e[7] + e[8] != "" | (!own & anyof(("missing", "no record", "differs", "filled"), e[2]))) R = R \ e
    if (rows(R)) R = sort(R, 1)
    else if (!fileexists(file)) return
    // The folder is made only when there is something to write.
    rc = _stata("quietly _dw_files mkdir " + char(96) + char(34) + char(96) + "dir'/" + char(96) + "folder'" + char(34) + char(39))
    if (rc) {
        st_local("put", strofreal(rc))
        return
    }
    F = ("", "z", "filled_by", "record", "sha256", "producer", "reviewer", "publisher")
    out = ("# Files of " + st_local("folder") + " that were read, and who first read this content in each role.") \
          "# Written by dw_use(), one entry per file. Reading a file does not confirm it. Do not edit." \
          (rows(R) ? "files:" : "files: {}")
    for (i = 1; i <= rows(R); i++) {
        t = ""
        for (j = 2; j <= 8; j++) t = t + (j == 2 ? "" : ", ") + F[j] + ": " + _dw_review_q(R[i, j])
        out = out \ ("  " + _dw_review_q(R[i, 1]) + ": {" + t + "}")
    }
    same = 0
    if (fileexists(file)) {
        L = cat(file)
        for (i = 1; i <= rows(L); i++) L[i] = subinstr(L[i], char(13), "")
        if (rows(L) == rows(out)) same = (L == out)
    }
    rc = (same ? 0 : _dw_review_put(out, file))
    if (!rc & mode != "") rc = _dwrd_report(substr(file, 1, strlen(file) - strlen("/reads.yml")), st_local("folder"), R, mode)
    st_local("put", strofreal(rc))
}

/* How a copy of the file just saved stands. */
string scalar _dwpr_place(string scalar path, string scalar copy)
{
    string scalar x
    x = ".provenance.json"
    if (copy == "" | !fileexists(copy)) return("missing")
    if (_dwpr_size(path) != _dwpr_size(copy)) return("different")
    if (!fileexists(path + x)) return("in place")
    if (!fileexists(copy + x)) return("no record")
    return(_dwpr_size(path + x) == _dwpr_size(copy + x) ? "in place" : "different")
}

/* The size of a file in bytes. */
real scalar _dwpr_size(string scalar f)
{
    real scalar fh, n
    fh = fopen(f, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fclose(fh)
    return(n)
}

/* The entries of produced.yml, by file. An entry holds saved_by, saved_at,
   saved_with, sha256, rows, keys, vintage, changed, deposit, z, codes, and its
   inputs: file and SHA-256 with a tab between, and a line end between two. An
   entry without a SHA-256 is dropped. */
transmorphic _dwpr_read(string scalar file, string rowvector F)
{
    transmorphic A
    string colvector L, K
    string rowvector e
    string scalar t, key
    real scalar i, j, in

    A = asarray_create("string", 1)
    if (!fileexists(file)) return(A)
    L = cat(file)
    key = ""
    in = 0
    for (i = 1; i <= rows(L); i++) {
        t = subinstr(L[i], char(13), "")
        if (t == "files:") {
            in = 1
            continue
        }
        if (!in) continue
        if (substr(t, 1, 2) != "  ") break
        if (substr(t, 1, 4) != "    ") {
            key = (substr(t, strlen(t), 1) == ":" ? _dw_review_unq(substr(t, 3, strlen(t) - 3)) : "")
            if (key != "") asarray(A, key, J(1, 12, ""))
            continue
        }
        if (key == "") continue
        e = asarray(A, key)
        t = substr(t, 5, .)
        if (ustrregexm(t, "^  - \{file: (.*), sha256: (.*)\}$")) {
            e[12] = e[12] + (e[12] == "" ? "" : char(10)) + _dw_review_unq(ustrregexs(1)) + char(9) + _dw_review_unq(ustrregexs(2))
        }
        else {
            for (j = 1; j <= 11; j++) {
                if (strpos(t, F[j] + ": ") != 1) continue
                t = substr(t, strlen(F[j]) + 3, .)
                e[j] = (F[j] == "rows" ? (t == "null" ? "" : t) : _dw_review_unq(t))
                break
            }
        }
        asarray(A, key, e)
    }
    K = asarray_keys(A)
    for (i = 1; i <= rows(K); i++) {
        e = asarray(A, K[i])
        if (e[4] == "") asarray_remove(A, K[i])
    }
    return(A)
}

/* Put this save into produced.yml, and write the report. Reads the caller's
   locals, and sets rc. */
void _dwpr_write()
{
    transmorphic A
    string rowvector F, e
    string colvector K
    string scalar file, key, up1, up2, f
    real scalar i, rc

    F = ("saved_by", "saved_at", "saved_with", "sha256", "rows", "keys", "vintage", "changed", "deposit", "z", "codes")
    file = st_local("base") + "/produced.yml"
    key = st_local("key")
    A = _dwpr_read(file, F)
    e = (st_local("user"), st_local("when"), st_local("with"), st_local("sha"), st_local("rows"), st_local("kr"),
         st_local("vintage"), st_local("changed"), st_local("at_teams"), st_local("at_z"), st_local("codes"), "")
    for (i = 1; i <= strtoreal(st_local("n_inputs")); i++) {
        f = st_local("in_f" + strofreal(i))
        if (f == "") continue
        e[12] = e[12] + (e[12] == "" ? "" : char(10)) + f + char(9) + st_local("in_h" + strofreal(i))
    }
    asarray(A, key, e)

    /* An entry stays while its file is beside the one saved, or in the deposit. */
    up1 = substr(st_local("path"), 1, strlen(st_local("path")) - strlen(key))
    up2 = substr(st_local("teams"), 1, strlen(st_local("teams")) - strlen(key))
    K = asarray_keys(A)
    for (i = 1; i <= rows(K); i++) {
        if (K[i] != key & !fileexists(up1 + K[i]) & !fileexists(up2 + K[i])) asarray_remove(A, K[i])
    }
    K = sort(asarray_keys(A), 1)
    rc = _dw_review_put(_dwpr_lines(st_local("folder"), A, K, F), file)
    if (!rc) rc = _dw_review_put(_dwpr_report(st_local("folder"), A, K) \ _dwrd_section(_dwrd_read(st_local("base") + "/reads.yml"), "producer"), st_local("base") + "/report_producer.md")
    st_local("rc", strofreal(rc))
}

/* The lines of produced.yml. */
string colvector _dwpr_lines(string scalar folder, transmorphic A, string colvector K, string rowvector F)
{
    string colvector out
    string rowvector e, in
    real scalar i, j
    out = ("# What was saved in " + folder + ", and where it is.") \
        "# Written by dw_save() in producer mode, one entry per file it saved. Do not edit." \ "files:"
    for (i = 1; i <= rows(K); i++) {
        e = asarray(A, K[i])
        out = out \ ("  " + _dw_review_q(K[i]) + ":")
        for (j = 1; j <= 11; j++) out = out \ ("    " + F[j] + ": " + (F[j] == "rows" ? _dw_review_n(e[j]) : _dw_review_q(e[j])))
        if (e[12] == "") {
            out = out \ "    inputs: []"
            continue
        }
        out = out \ "    inputs:"
        in = tokens(e[12], char(10))
        for (j = 1; j <= cols(in); j++) {
            if (in[j] == char(10)) continue
            out = out \ ("      - {file: " + _dw_review_q(substr(in[j], 1, strpos(in[j], char(9)) - 1)) + ", sha256: " +
                _dw_review_q(substr(in[j], strpos(in[j], char(9)) + 1, .)) + "}")
        }
    }
    return(out)
}

/* The lines of the producer's report, from the entries and nothing else. */
string colvector _dwpr_report(string scalar folder, transmorphic A, string colvector K)
{
    string matrix E
    string colvector out, x, t, made
    string rowvector in
    string scalar bar, places, sha
    real colvector fine, z_ok
    real scalar i, j, n

    n = rows(K)
    E = J(n, 12, "")
    for (i = 1; i <= n; i++) E[i, .] = asarray(A, K[i])
    bar = char(92) + "|"
    z_ok = (E[., 10] :== "in place") :| (E[., 10] :== "no Z:")
    fine = (E[., 9] :== "in place") :& z_ok
    places = (all(E[., 10] :== "no Z:") ? "in the deposit (the project names no Z:)" : "in the deposit and on Z:")
    t = _dw_review_some(E[., 2])
    made = _dw_review_some(E[., 1]) \ (rows(t) ? t[rows(t)] : J(0, 1, "")) \ _dw_review_some(E[., 3])
    out = ("# Producer's report: " + folder) \ "" \
        ("> - **Produced by:** " + invtokens(made', ", ")) \
        "> - **Mode:** producer" \ "" \
        ("**Files:** " + strofreal(n) + " saved; " + strofreal(sum(fine)) + " in place " + places + ", " + strofreal(n - sum(fine)) + " not") \ "" \
        "| File | Rows | Keys | Vintage | Changed since the last deposit | In the deposit | On Z: |" \
        "|---|---|---|---|---|---|---|"
    for (i = 1; i <= n; i++) {
        out = out \ ("| " + subinstr(K[i], "|", bar) + " | " + E[i, 5] + " | " + subinstr(E[i, 6], "|", bar) + " | " +
            subinstr(E[i, 7], "|", bar) + " | " + E[i, 8] + " | " + E[i, 9] + " | " + E[i, 10] + " |")
    }
    x = J(0, 1, "")
    for (i = 1; i <= n; i++) {
        in = tokens(E[i, 12], char(10))
        for (j = 1; j <= cols(in); j++) {
            if (in[j] == char(10)) continue
            sha = substr(in[j], strpos(in[j], char(9)) + 1, .)
            x = x \ (K[i] + ": from " + substr(in[j], 1, strpos(in[j], char(9)) - 1) +
                (sha == "" ? "" : ", SHA-256 " + substr(sha, 1, 12)) + ".")
        }
    }
    out = out \ _dw_review_section("Sources, as the files' records name them", x)
    x = J(0, 1, "")
    for (i = 1; i <= n; i++) if (E[i, 11] != "") x = x \ (K[i] + ": " + subinstr(E[i, 11], " ", ", ") + ".")
    out = out \ _dw_review_section("Warnings", x)
    x = J(0, 1, "")
    for (i = 1; i <= n; i++) if (E[i, 9] != "in place") x = x \ (K[i] + ": in the deposit it is " + E[i, 9] + ".")
    for (i = 1; i <= n; i++) if (!z_ok[i]) x = x \ (K[i] + ": on Z: it is " + E[i, 10] + ".")
    return(out \ _dw_review_section("Left for somebody", x))
}

end
