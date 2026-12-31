*! version 1.1 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_read_keep -- what a read of a file of the deposit leaves behind.
*
* Internal (dw_use, _dw_run_list, dw_unzip). In a session with a $dw_mode, a
* read of a file of the deposit leaves a record of a file that has none, a line
* in the folder's reads.yml and the section "Files read" of its report
* (_dw_review). It never stops: the data were read. The same in R (dw_io.R) and
* Python (dw_io.py); parity cases read_records and unzip_reads.
*
*   _dw_read_keep setting [, norecord fn(<command>)]
*       r(record): 1 or 0, from the option, else $dw_record_reads, else 1.
*   _dw_read_keep read "<file>", rows(<#>) fill(<word>) [cols dta warned zfound(<word>)]
*       The data that dw_use read are in memory. cols: only some variables of a
*       .dta were read, so the names are read from the file. warned: dw_use
*       said already that the file is not the one its record describes.
*   _dw_read_keep read "<zip>", fill(<word>) fn(dw_unzip) [warned]
*       The zip that dw_unzip extracted: its record names no rows or columns.
*   _dw_read_keep sha "<file>"
*       r(sha256): calculated once in a session. Again when the size or the
*       time of change is another, or when the file had just been changed: a
*       second change within the clock's step would not show. Stata 16 cannot
*       tell the time of a file, and reads it each time.

cap program drop _dw_read_keep
program define   _dw_read_keep, rclass
    version 16
    gettoken sub 0 : 0, parse(" ,")
    if "`sub'" == "setting" {
        syntax [, noRECORD FN(string)]
        if "`fn'" == "" local fn "dw_use"
        local x = lower(strtrim("$dw_record_reads"))
        if "`record'" == "" & !inlist("`x'", "", "1", "true", "0", "false") {
            noi di as error "{phang}[cso_toolkit.`fn'] the global dw_record_reads must be 1 or 0; got $dw_record_reads.{p_end}"
            noi di as error "{phang}  Why: it says whether a read leaves a record of a file that has none.{p_end}"
            noi di as error "{phang}  Fix: use 1 (the default) or 0.{p_end}"
            error 198
        }
        return scalar record = "`record'" == "" & !inlist("`x'", "0", "false")
        exit
    }
    if "`sub'" == "sha" {
        gettoken file : 0
        _dwrk_sha `"`file'"'
        return local sha256 "`sha'"
        exit
    }
    syntax anything(name=path id="path"), FILL(string) [ ROWS(string) COLS DTA WARNED ZFOUND(string) FN(string) ]
    local path `path'
    if "`fn'" == "" local fn "dw_use"
    local mode "$dw_mode"
    if "`mode'" == "" exit
    local state "none"
    local sha ""
    local byzip ""
    capture noisily _dwrk_record `"`path'"' "`mode'" "`rows'" "`cols'" "`dta'" "`warned'" "`fn'"
    if _rc _dwrk_failed `"`path'"' "The record" `=_rc' "`fn'"
    if "`state'" == "" exit
    capture noisily _dw_review reads `"`path'"', fill(`=cond("`mode'" == "reviewer", "`fill'", "none")') mode(`mode') sha(`sha') state(`state') zfound(`zfound') fn(`fn') `byzip'
    if _rc _dwrk_failed `"`path'"' "The list of the files read, or the report, with a line" `=_rc' "`fn'"
end

cap program drop _dwrk_failed
program define   _dwrk_failed
    args path what rc fn
    local name = substr(subinstr(`"`path'"', "\", "/", .), strrpos(subinstr(`"`path'"', "\", "/", .), "/") + 1, .)
    local fix = cond("`fn'" == "dw_use", "check the folder, then read the file again; or pass the option norecord.", "check the folder, then call again; or set the global dw_record_reads to 0.")
    _dw_warn USE_RECORD_NOT_WRITTEN, fn(`fn') path(`"`path'"') ///
        message(`"`what' of `name' could not be written (error `rc'). The file itself was read."') ///
        why("a folder that cannot be written to, or another program that holds the file.") ///
        fix("`fix'")
end

* The SHA-256 of a file into the caller's local sha.
cap program drop _dwrk_sha
program define   _dwrk_sha
    args file
    quietly _dw_run_list place `"`file'"'
    local file `"`r(file)'"'
    quietly _dw_files size `"`file'"'
    local size = strofreal(r(size), "%20.0f")
    quietly _dw_files mtime `"`file'"'
    local mtime "`r(mtime)'"
    local sha ""
    if "`mtime'" != "" mata: _dwrk_known(st_local("file"), st_local("size") + "|" + st_local("mtime"))
    if "`sha'" == "" {
        quietly _dw_utc
        local now "`r(now)'"
        quietly _dw_sha256 using `"`file'"'
        local sha = lower("`r(sha256)'")
        _dw_iso_ms "`mtime'"
        local ms = r(ms)
        _dw_iso_ms "`now'"
        if "`sha'" != "" & `ms' < r(ms) - 2000 & r(ms) < . mata: _dwrk_store(st_local("file"), st_local("size") + "|" + st_local("mtime"), st_local("sha"))
    }
    c_local sha "`sha'"
end

* The record of the file: finds it, or makes it. Leaves the caller's sha,
* state (found, read, differs or none) and byzip ("byzip" for a file whose zip
* is listed).
cap program drop _dwrk_record
program define   _dwrk_record
    args path mode rows cols dta warned fn
    quietly _dw_run_list place `"`path'"'
    local path `"`r(file)'"'
    local place `"`r(place)'"'
    _dwrk_sha `"`path'"'
    c_local sha "`sha'"
    if "`sha'" == "" {
        noi di as error `"{phang}[cso_toolkit.`fn'] The SHA-256 of `path' could not be calculated.{p_end}"'
        exit 603
    }
    _dw_publish_check places `"`path'"'
    foreach k in teams z folder key z_state {
        local `k' `"`r(`k')'"'
    }
    if `"`teams'"' == "" {                // not a file of the deposit
        c_local state ""
        exit
    }
    mata: st_local("here", strofreal(fileexists(st_local("teams"))))
    local found ""
    foreach f in path teams {
        if `"`found'"' != "" | ("`f'" == "teams" & !`here') continue
        mata: if (fileexists(st_local(st_local("f")) + ".provenance.json")) st_local("found", st_local(st_local("f")) + ".provenance.json");;
    }
    local own ""                      // where a reviewer's or a publisher's record goes
    if `"`found'"' == "" & `here' & "`mode'" != "producer" {
        local dir = subinstr(strtrim(`"$dw_records_dir"'), "\", "/", .)
        if `"`dir'"' != "" & !ustrregexm(`"`dir'"', "^([A-Za-z]:|[/~])") {
            local dir = cond(`"$projectFolder"' == "", "", subinstr(`"$projectFolder/`dir'"', "\", "/", .))
        }
        if `"`dir'"' != "" {
            local own `"`dir'/`folder'/read/`key'.json"'
            mata: if (fileexists(st_local("own"))) st_local("found", st_local("own"));;
        }
    }

    if `"`found'"' != "" {
        local said ""
        local byread 0
        capture quietly _dw_json using `"`found'"', keys(sha256 record_origin) any
        if !_rc {
            if "`r(t1)'" == "string" local said = lower(`"`r(v1)'"')
            local byread = `"`r(v2)'"' == "read"
        }
        c_local state = cond(`byread', "read", "found")
        if !`byread' {
            quietly _dw_review byzip `"`found'"', teams(`"`teams'"') mode(`mode')
            c_local byzip "`r(byzip)'"
        }
        _dw_fits_record `"`path'"', sha(`sha') record(`"`found'"')
        if "`r(fits)'" != "no" | !r(judged) exit
        tempfile eol
        foreach crlf in 0 1 {
            mata: _dwrk_eol(st_local("path"), st_local("eol"), `crlf')
            capture quietly _dw_sha256 using `"`eol'"'
            if lower("`r(sha256)'") == "`said'" exit
        }
        c_local state "differs"
        c_local byzip ""
        if "`warned'" != "" exit
        local name = substr(`"`path'"', strrpos(`"`path'"', "/") + 1, .)
        local fix "find out who changed it; the producer can save it again."
        if `byread' local fix `"find out who changed it; if the new file is the right one, delete the record an earlier read made (`found') and read it again."'
        _dw_warn USE_FILE_CHANGED, fn(`fn') path(`"`path'"') ///
            message(`"`name' is not the file its record describes: the SHA-256 differs. The data were read."') ///
            why("the file was changed after its record was written.") fix(`"`fix'"')
        exit
    }

    * No record: the producer's goes beside the file, when it is the deposit's.
    local to ""
    local home ""
    if "`mode'" == "producer" & `here' {
        _dw_swap_root `"`path'"' `"`teams'"'
        if r(under) & `"`r(rel)'"' == "" local to `"`teams'.provenance.json"'
        * In a project that sets places, the repository has the record too.
        capture quietly _dw_where `"`teams'"', fn(`fn')
        if !_rc {
            if r(set) local home `"`r(repo)'"'
        }
        if `"`to'"' == "" & `"`home'"' != "" {
            _dw_swap_root `"`path'"' `"`home'"'
            if r(under) & `"`r(rel)'"' == "" {
                quietly _dw_read_keep sha `"`teams'"'
                if "`r(sha256)'" == "`sha'" local to `"`teams'.provenance.json"'
            }
        }
    }
    else if `"`own'"' != "" local to `"`own'"'
    if `"`to'"' == "" exit

    local format = lower(ustrregexrf(`"`path'"', "[.][Gg][Zz]$", ""))
    local format = substr(`"`format'"', strrpos(`"`format'"', ".") + 1, .)
    quietly _dw_files size `"`path'"'
    local bytes = strofreal(r(size), "%20.0f")
    quietly _dw_files mtime `"`path'"'
    local mtime "`r(mtime)'"
    quietly _dw_utc
    local now "`r(now)'"
    _dw_current_user me
    _dw_written_with ww
    local content ""
    if inlist("`format'", "xlsx", "xlsm") {
        quietly _dw_content_sha256 using `"`path'"'
        local content "`r(sha256)'"
    }
    * The names in the file: a .dta read in part is described on disk, and the
    * header of a text or an Excel file is the label of a variable whose name
    * had to change. A zip has none.
    if "`cols'" != "" & "`dta'" != "" quietly describe using `"`path'"', varlist
    mata: _dwrk_text = _dwrk_make(("`cols'" != "" & "`dta'" != "") ? tokens(st_global("r(varlist)")) : _dwrk_names("`dta'" != ""))
    local rc 0
    mata: st_local("folder", pathgetparent(st_local("to")))
    quietly _dw_files mkdir `"`folder'"'
    mata: st_local("rc", strofreal(_dwrk_put(st_local("to"), _dwrk_text)))
    if !`rc' & `"`home'"' != "" {
        mata: st_local("folder", pathgetparent(st_local("home")))
        quietly _dw_files mkdir `"`folder'"'
        mata: st_local("rc", strofreal(_dwrk_put(st_local("home") + ".provenance.json", _dwrk_text)))
    }
    if !`rc' c_local state "read"
    if !`rc' & "`mode'" == "producer" & "`z_state'" == "here" & `"`z'"' != "" {
        * The same record on Z:, when the copy there is the same file.
        mata: st_local("lacks", strofreal(fileexists(st_local("z")) & !fileexists(st_local("z") + ".provenance.json")))
        if `lacks' {
            quietly _dw_files size `"`z'"'
            if strofreal(r(size), "%20.0f") == "`bytes'" {
                quietly _dw_sha256 using `"`z'"'
                if lower("`r(sha256)'") == "`sha'" mata: st_local("rc", strofreal(_dwrk_put(st_local("z") + ".provenance.json", _dwrk_text)))
            }
        }
    }
    mata: mata drop _dwrk_text
    if `rc' exit 603
end

capture mata: mata drop _dwrk_known()
capture mata: mata drop _dwrk_store()
capture mata: mata drop _dwrk_eol()
capture mata: mata drop _dwrk_js()
capture mata: mata drop _dwrk_names()
capture mata: mata drop _dwrk_make()
capture mata: mata drop _dwrk_put()

mata:

/* The SHA-256 calculated before for this size and time, into the local sha. */
void _dwrk_known(string scalar file, string scalar stamp)
{
    pointer(transmorphic) scalar p
    string rowvector e
    p = findexternal("_dwrk_shas")
    if (p == NULL) return
    if (!asarray_contains(*p, file)) return
    e = asarray(*p, file)
    if (e[1] == stamp) st_local("sha", e[2])
}

void _dwrk_store(string scalar file, string scalar stamp, string scalar sha)
{
    pointer(transmorphic) scalar p
    p = findexternal("_dwrk_shas")
    if (p == NULL) {
        p = crexternal("_dwrk_shas")
        *p = asarray_create("string", 1)
    }
    asarray(*p, file, (stamp, sha))
}

/* The file with the other line endings: a CRLF checkout of an LF file, or the
   reverse, is the same file. */
void _dwrk_eol(string scalar from, string scalar to, real scalar crlf)
{
    string scalar s, piece
    real scalar fh
    fh = fopen(from, "r")
    s = ""
    while ((piece = fread(fh, 1048576)) != J(0, 0, "")) s = s + piece
    fclose(fh)
    s = subinstr(s, char(13) + char(10), char(10))
    if (crlf) s = subinstr(s, char(10), char(13) + char(10))
    (void) _dwrk_put(to, s)
}

/* A string as JSON; an empty one is null. */
string scalar _dwrk_js(string scalar s)
{
    string scalar t
    real scalar i
    if (s == "") return("null")
    t = subinstr(subinstr(s, char(92), 2 * char(92)), char(34), char(92) + char(34))
    for (i = 1; i <= 31; i++) t = subinstr(t, char(i), " ")
    return(char(34) + t + char(34))
}

string rowvector _dwrk_names(real scalar dta)
{
    string rowvector n
    string scalar l
    real scalar i
    if (!st_nvar()) return(J(1, 0, ""))
    n = st_varname(1..st_nvar())
    if (dta) return(n)
    for (i = 1; i <= cols(n); i++) {
        l = st_varlabel(i)
        if (l != "") n[i] = l
    }
    return(n)
}

/* The text of the record. Who saved the file, and when, is not known, so
   those fields are empty. Reads the caller's locals. */
string scalar _dwrk_make(string rowvector names)
{
    string scalar s, nl, c
    real scalar i
    nl = "," + char(10) + "  "
    s = "{" + char(10) + "  " + _dwrk_js("path") + ": " + _dwrk_js(st_local("place"))
    s = s + nl + _dwrk_js("format") + ": " + _dwrk_js(st_local("format"))
    s = s + nl + _dwrk_js("record_origin") + ": " + _dwrk_js("read")
    s = s + nl + _dwrk_js("written_at") + ": null" + nl + _dwrk_js("user") + ": null"
    s = s + nl + _dwrk_js("dw_mode") + ": " + _dwrk_js(st_local("mode"))
    s = s + nl + _dwrk_js("sha256") + ": " + _dwrk_js(st_local("sha"))
    // an Excel file only: SharePoint changes its bytes on upload (issue 679)
    if (anyof(("xlsx", "xlsm"), st_local("format"))) {
        s = s + nl + _dwrk_js("content_sha256") + ": " + (st_local("content") == "" ? "null" : _dwrk_js(st_local("content")))
    }
    s = s + nl + _dwrk_js("bytes") + ": " + st_local("bytes")
    s = s + nl + _dwrk_js("file_modified_at") + ": " + _dwrk_js(st_local("mtime"))
    c = ""
    for (i = 1; i <= cols(names); i++) c = c + (i == 1 ? "" : ",") + char(10) + "      " + _dwrk_js(names[i])
    if (st_local("rows") == "") s = s + nl + _dwrk_js("schema") + ": null"
    else s = s + nl + _dwrk_js("schema") + ": {" + char(10) + "    " + _dwrk_js("rows") + ": " + st_local("rows") +
        "," + char(10) + "    " + _dwrk_js("cols") + ": " + strofreal(cols(names)) +
        "," + char(10) + "    " + _dwrk_js("columns") + ": [" + c + (c == "" ? "" : char(10) + "    ") + "]" +
        (anyof(("xlsx", "xlsm"), st_local("format")) ? "," + char(10) + "    " + _dwrk_js("sheet") + ": 1" : "") + char(10) + "  }"
    s = s + nl + _dwrk_js("read_at") + ": " + _dwrk_js(st_local("now"))
    s = s + nl + _dwrk_js("read_by") + ": " + _dwrk_js(st_local("me"))
    s = s + nl + _dwrk_js("read_with") + ": " + st_local("ww")
    s = s + nl + _dwrk_js("note") + ": " + _dwrk_js("Made by " + st_local("fn") + "() for a file that had no record: who saved the file, when and from what is not known.")
    return(s + char(10) + "}" + char(10))
}

/* Write a file whole. Returns 0, or an error code. */
real scalar _dwrk_put(string scalar file, string scalar s)
{
    real scalar fh, rc
    if (fileexists(file)) if (_unlink(file)) return(603)
    fh = _fopen(file, "w")
    if (fh < 0) return(603)
    rc = _fwrite(fh, s)
    fclose(fh)
    return(rc < 0 ? 603 : 0)
}

end
