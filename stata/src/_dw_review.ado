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
* the working data, one entry per file. The file holds no date and no
* path, so a rerun with the same result leaves it byte for byte as it was.
* It names the producer (from the deposit's record) and the reviewer (the
* user of the session) of each file. It covers the parts of the folder its
* entries are in (a vintage's subfolder, or . for the folder's own files):
* the deposited files of those parts that were not rerun are listed
* (not_rerun), and the deposit's other parts too (not_covered). An entry
* stays while its file is in the sandbox.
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
                        quietly dw_use, filename(`"`path'"') verify_z(off)
                        quietly save `"`cur'"', replace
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
            if (!asarray_contains(A, k)) dep = dep \ k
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
    rc = _dw_review_put(_dw_review_report(folder, A, keys, nr, ncov, verdict, st_local("now")),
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
                                   string colvector ncov, string scalar verdict, string scalar now)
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
    x = J(0, 1, "")
    for (i = 1; i <= n; i++) {
        if (z[i] == "filled") x = x \ (keys[i] + ": by " + (E[i, 14] == "" ? "somebody" : E[i, 14]) + ".")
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
    return(out \ _dw_review_section("For the producer to settle", x))
}

end
