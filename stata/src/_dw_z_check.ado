*! version 1.1 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_z_check -- the copy on Z: of a file that a reviewer's run reproduces or reads (#663).
*
* Internal (_dw_review, _dw_download). The same in R (r/R/dw_review.R) and
* Python (python/src/dw_review.py); parity case review_z.
*
* Z: is the mirror of the deposit. When a reviewer's run gives a deposited
* file again (same, or same rows), the check also looks at the file's place
* on Z: (the same path below the other root, _dw_publish_check places):
*
*   same            Z: has the same file and the same record;
*   filled          the same, and a review put it there: the record on Z: has
*                   the block z_copy, which says who, when and why;
*   differs         Z: has another file or another record. Nothing is
*                   replaced: the producer settles it;
*   missing         the file is not on Z:, and was not added (fill() is none,
*                   or the copy failed);
*   no record       the same file without its record, which was not added;
*   not checked     Z: is not connected, a file could not be read, or the
*                   file was not reproduced;
*   no Z:           the profile names no Z:, or the file has no place there.
*
* What is added is the deposit's file and record, never the reviewer's own.
* The mark z_copy is added to the record's text on Z: only; the producer's
* fields keep their bytes. The check replaces nothing on Z:, and nothing is
* written to the deposit. The verdict of the review does not depend on Z:.
* Only dw_replace_z replaces a copy on Z:, for the one file it is given (#680).
*
*   _dw_z_check setting, fn(<command>) [value(<word>)]
*       what a reviewer's run does with a file that Z: lacks: fillz(), else
*       $dw_fill_z, else reproduced. r(fill): reproduced, all or none;
*       another word stops (198).
*   _dw_z_check check "<file>", fn(<command>) review(same|same rows|not reproduced)
*                               fill(<word>) [sha(<SHA-256 of the file>)]
*       "not reproduced" is for a file that the run only read.
*       r(status) and r(filled_by), who put the copy there.
*   _dw_z_check mark "<record>" "<new>", fn(<command>) file(<path below the deposit>) sha()
*                    reason() review() [reviewed(<SHA-256>) was() wasat() kept()]
*       writes the record with the mark into <new>; was(), wasat() and kept()
*       are for a copy that is replaced. r(ok): 1, or 0 when the record is not
*       one JSON object or has the mark already.

cap program drop _dw_z_check
program define   _dw_z_check, rclass
    version 16
    gettoken sub 0 : 0, parse(" ,")
    if "`sub'" == "setting" {
        syntax , FN(string) [ VALue(string) ]
        local name = cond(`"`value'"' != "", "fillz()", "dw_fill_z")
        if `"`value'"' == "" local value `"$dw_fill_z"'
        if `"`value'"' == "" local value "reproduced"
        if !inlist(`"`value'"', "reproduced", "all", "none") {
            noi di as error `"{phang}[cso_toolkit.`fn'] Unknown `name' "`value'".{p_end}"'
            noi di as error "{phang}  Why: it says which files a reviewer's run may add to Z:, so another word is not guessed at.{p_end}"
            noi di as error "{phang}  Fix: use reproduced (the default), all or none.{p_end}"
            exit 198
        }
        return local fill "`value'"
        exit
    }
    if "`sub'" == "mark" {
        _dwzc_marked `0'
        return add
        exit
    }
    syntax anything(name=path id="file"), FN(string) REVIEW(string) FILL(string) [ SHA(string) ]
    local because "the run reproduces the file"
    if "`review'" == "not reproduced" local because "the run only read the file, and dw_fill_z is all"
    local path `path'
    _dw_publish_check places `"`path'"'
    foreach k in teams z folder key z_state {
        local `k' `"`r(`k')'"'
    }
    return local filled_by ""
    if "`z_state'" == "none" | `"`teams'"' == "" {
        return local status "no Z:"
        exit
    }
    if "`z_state'" != "here" {
        return local status "not checked"
        exit
    }
    if `"`z'"' == "" {
        return local status "no Z:"
        exit
    }
    return local status "not checked"
    local name = cond("`folder'" == "_root", `"`key'"', `"`folder'/`key'"')
    foreach s in teams z {
        mata: st_local("`s'_file", strofreal(fileexists(st_local("`s'"))))
        mata: st_local("`s'_side", strofreal(fileexists(st_local("`s'") + ".provenance.json")))
    }
    if !`teams_file' exit
    local hmax = real("$dw_review_hash_max")
    if `hmax' >= . local hmax = 2^30
    quietly _dw_files size `"`teams'"'
    local size = r(size)
    local big = (`size' > `hmax')

    * What Z: has.
    local dsha ""
    local differs ""
    if `z_file' {
        quietly _dw_files size `"`z'"'
        * SharePoint changes the size of an Excel file on upload, and not its content.
        local workbook = ustrregexm(`"`z'"', "[.]xls[xm]$", 1)
        if r(size) != `size' & !`workbook' local differs "Z: has a different file"
        else {
            if `big' exit
            capture quietly _dw_sha256 using `"`teams'"'
            if !_rc local dsha = lower("`r(sha256)'")
            local zsha ""
            capture quietly _dw_sha256 using `"`z'"'
            if !_rc local zsha = lower("`r(sha256)'")
            if "`dsha'" == "" | "`zsha'" == "" exit
            if "`dsha'" != "`zsha'" {
                local ok 0
                if `workbook' {
                    _dw_same_record `"`teams'"' `"`z'"'
                    local ok = r(same)
                }
                if !`ok' local differs "Z: has a different file"
            }
        }
        if "`differs'" == "" & `z_side' {
            * With no record in the deposit, the one on Z: holds the mark only.
            tempfile empty
            local ref `"`teams'.provenance.json"'
            if !`teams_side' {
                mata: _dwzc_put(st_local("empty"), "{" + char(10) + "}" + char(10))
                local ref `"`empty'"'
            }
            local ok 0
            if `teams_side' mata: st_local("ok", strofreal(_dwzc_get(st_local("ref")) == _dwzc_get(st_local("z") + ".provenance.json")))
            if !`ok' {
                capture quietly _dw_json using `"`ref'"', sameas(`"`z'.provenance.json"') without(z_copy places)
                if !_rc local ok = r(same)
            }
            if !`ok' local differs "Z: has the file with a different record"
            else {
                quietly _dw_json using `"`z'.provenance.json"', keys(z_copy z_copy.copied_by) any
                if "`r(t1)'" == "object" {
                    return local status "filled"
                    if "`r(t2)'" == "string" return local filled_by `"`r(v2)'"'
                }
                else return local status "same"
                exit
            }
        }
        if "`differs'" == "" & !`teams_side' {
            return local status "same"
            exit
        }
    }
    else if `z_side' local differs "Z: has a record of the file but not the file"
    if "`differs'" != "" {
        _dw_warn REVIEW_Z_DIFFERS, fn(`fn') path(`"`z'"') message(`"`name': `differs'."') ///
            why("Z: is the mirror of the deposit, and a review replaces nothing there by itself.") ///
            fix("ask the producer which one is right; saving the file again with overwrite writes both places. If the deposit has the newer one, dw_replace_z replaces the copy on Z:.")
        return local status "differs"
        exit
    }
    if "`fill'" == "none" {
        return local status = cond(`z_file', "no record", "missing")
        exit
    }

    * Add what is not there. why, when it is set, says what stopped it.
    local why ""
    capture noisily _dwzc_fill `"`teams'"' `"`z'"' `fn' "`review'" "`sha'" "`dsha'" `z_file' `teams_side' `big'
    if _rc local why "error `=_rc'"
    else local why `"`r(why)'"'
    if `"`why'"' == "" {
        _dw_current_user me, session
        local what = cond(`z_file', `"The record of `name'"', `"`name'"')
        local added = cond(`z_file', "record", "copy and its record")
        _dw_warn REVIEW_Z_FILLED, fn(`fn') path(`"`z'"') ///
            message(`"`what' was not on Z:, so this review added the deposit's `added'."') ///
            why("`because'; a file is published only when the deposit and Z: both have it.") ///
            fix("nothing; the record on Z: says who added it. Set dw_fill_z to none for a run that must add nothing.")
        return local status "filled"
        return local filled_by `"`me'"'
        exit
    }
    _dw_warn REVIEW_Z_NOT_FILLED, fn(`fn') path(`"`z'"') ///
        message(`"`name' is not complete on Z:, and could not be added: `why'."') ///
        why("`because'; a file is published only when the deposit and Z: both have it and its record.") ///
        fix("check that Z: can be written to and call again, or ask the producer to save the file again.")
    mata: st_local("z_file", strofreal(fileexists(st_local("z"))))
    return local status = cond(`z_file', "no record", "missing")
end

* Copy the deposit's file and its record, with the mark, to Z:. r(why) says
* what stopped it, and is empty when both are there.
cap program drop _dwzc_fill
program define   _dwzc_fill, rclass
    version 16
    args teams z fn review sha dsha has teams_side big
    if `big' {
        return local why "the file is too large to check the copy (a larger \$dw_review_hash_max allows it)"
        exit
    }
    if "`dsha'" == "" {
        capture quietly _dw_sha256 using `"`teams'"'
        if !_rc local dsha = lower("`r(sha256)'")
    }
    if "`dsha'" == "" {
        return local why "the deposit's file could not be read"
        exit
    }
    tempfile rec new
    local fits "not known"
    if `teams_side' {
        capture copy `"`teams'.provenance.json"' `"`rec'"', replace
        local rc = _rc
        if !`rc' {
            quietly _dw_json using `"`rec'"', keys(sha256 z_copy)
            if !r(ok) | "`r(top)'" != "object" | "`r(t2)'" != "" local rc 9
            _dw_fits_record `"`teams'"', sha(`dsha') record(`"`rec'"')
            local fits "`r(fits)'"
        }
    }
    else {
        mata: _dwzc_put(st_local("rec"), "{" + char(10) + "}" + char(10))
        local rc 0
    }
    * The review may have trusted the record: the copy is of the file itself.
    if "`fits'" == "no" | ("`review'" == "same" & lower("`sha'") != "`dsha'") {
        return local why "the deposit's file is not the one its record describes"
        exit
    }
    if `rc' {
        return local why "the deposit's record of the file could not be read"
        exit
    }

    * The mark.
    _dw_swap_root `"`teams'"' `"$teamsFolderCanonical"'
    local rel `"`r(rel)'"'
    local reason = cond(`has', "record not found on Z:", "not found on Z:")
    _dwzc_marked `"`rec'"' `"`new'"', fn(`fn') file(`"`rel'"') sha(`dsha') reason("`reason'") review("`review'") reviewed(`sha')
    local ok = r(ok)
    if !`ok' {
        return local why "the deposit's record of the file could not be read"
        exit
    }
    if !`has' {
        _dwzc_put `"`teams'"' `"`z'"' `dsha'
        if `"`r(why)'"' != "" {
            return local why `"`r(why)'"'
            exit
        }
    }
    quietly _dw_sha256 using `"`new'"'
    _dwzc_put `"`new'"' `"`z'.provenance.json"' `r(sha256)'
    return local why `"`r(why)'"'
end

* A record with the mark, into another file: r(ok).
cap program drop _dwzc_marked
program define   _dwzc_marked, rclass
    version 16
    syntax anything(name=files), FN(string) FILE(string) SHA(string) REASON(string) REVIEW(string) ///
        [ REVIEWED(string) WAS(string) WASAT(string) KEPT(string) ]
    gettoken rec files : files
    gettoken new files : files
    return scalar ok = 0
    capture quietly _dw_json using `"`rec'"', keys(z_copy) any
    if _rc exit
    if !r(ok) | "`r(top)'" != "object" | "`r(t1)'" != "" exit
    _dw_current_user me, session
    quietly _dw_utc
    local at "`r(now)'"
    if "`at'" == "" local at = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%tcCCYY-NN-DD!THH:MM:SS")
    local agent : env CLAUDE_CODE_CHILD_SESSION
    local agent = cond("`agent'" == "1", "true", "false")
    local commit `"$repoCommit"'
    if `"`commit'"' == "" {
        local root = cond(`"$projectFolder"' == "", `"`c(pwd)'"', `"$projectFolder"')
        capture quietly _dw_git info using `"`root'/.git"'
        if !_rc local commit "`r(commit)'"
    }
    local run : env CSO_RUN_DIR
    if `"$CSO_RUN_DIR"' != "" local run `"$CSO_RUN_DIR"'
    _dw_written_with ww
    mata: st_local("ok", strofreal(_dwzc_mark(st_local("rec"), st_local("new"))))
    if `ok' {
        capture quietly _dw_json using `"`rec'"', sameas(`"`new'"') without(z_copy)
        if _rc local ok 0
        else local ok = r(same)
    }
    return scalar ok = `ok'
end

* Copy a file to a place that has none, and check the copy: under another
* name first. r(why) when it is not there in the end.
cap program drop _dwzc_put
program define   _dwzc_put, rclass
    version 16
    args jfrom jto sha
    local sha = lower("`sha'")
    local tmp `"`jto'.`=string(clock("`c(current_time)'", "hms"), "%12.0f")'.tmp"'
    local dir = substr(`"`jto'"', 1, strrpos(`"`jto'"', "/") - 1)
    capture quietly _dw_files mkdir `"`dir'"'
    capture copy `"`jfrom'"' `"`tmp'"', replace
    if _rc {
        capture erase `"`tmp'"'
        return local why "the copy could not be written"
        exit
    }
    local got ""
    capture quietly _dw_sha256 using `"`tmp'"'
    if !_rc local got = lower("`r(sha256)'")
    if "`got'" != "`sha'" {
        capture erase `"`tmp'"'
        return local why "the copy is not the same as the file"
        exit
    }
    capture confirm file `"`jto'"'
    if !_rc {
        capture erase `"`tmp'"'
        return local why "another file appeared there meanwhile"
        exit
    }
    * Java gives the name in one step and never over another file. Stata 16
    * has no Java and no rename: it copies once more, and does not replace.
    local jok ""
    capture java: java.nio.file.Files.move(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("tmp")), java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal("jto"))); com.stata.sfi.Macro.setLocal("jok", "1");
    if "`jok'" != "1" {
        capture copy `"`tmp'"' `"`jto'"'
        if !_rc local jok 1
        capture erase `"`tmp'"'
    }
    if "`jok'" != "1" return local why "the copy could not be given its name"
end

capture mata: mata drop _dwzc_get()
capture mata: mata drop _dwzc_put()
capture mata: mata drop _dwzc_q()
capture mata: mata drop _dwzc_nq()
capture mata: mata drop _dwzc_mark()

mata:

/* The bytes of a file. */
string scalar _dwzc_get(string scalar f)
{
    real scalar fh
    string scalar txt, buf
    fh = _fopen(f, "r")
    if (fh < 0) return("")
    txt = ""
    while ((buf = fread(fh, 65536)) != J(0, 0, "")) txt = txt + buf
    fclose(fh)
    return(txt)
}

void _dwzc_put(string scalar f, string scalar txt)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, txt)
    fclose(fh)
}

/* A string as JSON; null when it is empty. */
string scalar _dwzc_q(string scalar s)
{
    string scalar bs, dq, t
    bs = char(92)
    dq = char(34)
    t = subinstr(subinstr(s, bs, bs + bs), dq, bs + dq)
    t = subinstr(subinstr(subinstr(t, char(10), bs + "n"), char(13), bs + "r"), char(9), bs + "t")
    return(dq + t + dq)
}
string scalar _dwzc_nq(string scalar s) return(s == "" ? "null" : _dwzc_q(s))

/* The record in one file, with the block z_copy added before its closing
   brace, into another; every other byte stays. Reads the caller's locals. 0
   when there is no closing brace. */
real scalar _dwzc_mark(string scalar from, string scalar to)
{
    string scalar txt, nl, before, after, run
    string matrix m
    real scalar pos, i
    txt = _dwzc_get(from)
    pos = strrpos(txt, "}")
    if (pos == 0) return(0)
    nl = (strpos(txt, char(13) + char(10)) ? char(13) + char(10) : char(10))
    before = substr(txt, 1, pos - 1)
    after = substr(txt, pos, .)
    while (strlen(before) & strpos(" " + char(9) + char(10) + char(13), substr(before, strlen(before), 1))) {
        before = substr(before, 1, strlen(before) - 1)
    }
    run = subinstr(st_local("run"), char(92), "/")
    while (strlen(run) > 1 & substr(run, strlen(run), 1) == "/") run = substr(run, 1, strlen(run) - 1)
    if (strrpos(run, "/")) run = substr(run, strrpos(run, "/") + 1, .)
    m = ("what", _dwzc_q("copied to Z: by a reviewer")) \
        ("reason", _dwzc_q(st_local("reason"))) \
        ("copied_by", _dwzc_nq(st_local("me"))) \
        ("copied_at", _dwzc_q(st_local("at"))) \
        ("dw_mode", _dwzc_nq(st_global("dw_mode"))) \
        ("agent", st_local("agent")) \
        ("copied_from", _dwzc_q("Teams folder")) \
        ("file", _dwzc_nq(st_local("file"))) \
        ("sha256", _dwzc_q(st_local("sha"))) \
        ("review", _dwzc_q(st_local("review"))) \
        ("reviewed_sha256", _dwzc_nq(strlower(st_local("reviewed")))) \
        ("code_commit", _dwzc_nq(st_local("commit"))) \
        ("run", _dwzc_nq(run)) \
        ("method", _dwzc_q(st_local("fn"))) \
        ("written_with", st_local("ww"))
    if (st_local("was") != "") m = m \ ("replaced_sha256", _dwzc_q(st_local("was"))) \
        ("replaced_at", _dwzc_nq(st_local("wasat"))) \ ("kept_as", _dwzc_q(st_local("kept")))
    txt = before + (substr(before, strlen(before), 1) == "{" ? nl : "," + nl) + "  " + _dwzc_q("z_copy") + ": {" + nl
    for (i = 1; i <= rows(m); i++) {
        txt = txt + "    " + _dwzc_q(m[i, 1]) + ": " + m[i, 2] + (i < rows(m) ? "," : "") + nl
    }
    _dwzc_put(to, txt + "  }" + nl + after)
    return(1)
}
end
