*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_set_collaboration -- set the project's collaboration model (#168).
*
* Stata sibling of R/Python dw_set_collaboration(). Writes or updates
* cso_project.yml at root() and, unless -nobaseline-, adds a "baseline"
* object (collaboration, at, by) to every *.provenance.json under root(),
* so the outputs that predate the switch count as project-owned: the first
* multi-producer write over one of them is not reported as a change of
* producer.
*
*   dw_set_collaboration single-producer|multi-producer
*       [, root(<folder>) members(<names>) nobaseline]
*
* The file has the bytes R and Python write (LF line endings): the four
* comment lines, schema:, collaboration:, collaboration_since: (kept while
* the model stays the same, else today) and, when there are members, a
* members: list. members() replaces the list; without it the old list is
* kept. Other top-level keys of an existing file are kept as written.
* The file is rewritten only when the model or the members change.
*
* A sidecar is baselined once: one that already has a top-level "baseline"
* or "collaboration" key, or that does not parse, is left alone. The
* object is added as text before the closing brace, so every other byte
* stays as written; the result is checked (it parses, and its sha256 is
* unchanged) before it replaces the sidecar. Sidecars under .git are
* skipped.
*
* Refused in reviewer mode (459): the call writes the project file and the
* sidecars. An unknown model is 198; a root() that does not exist is 601.
* The session then follows the new setting ($dw_collaboration_model,
* $dw_project_file, and $dw_session_start restarts).
*
* Returns r(project_file), r(collaboration), r(project_file_changed) (1/0),
* r(sidecars_found), r(sidecars_updated) and r(updated) (the sidecars
* baselined, relative to root(); a name with spaces in double quotes).

cap program drop dw_set_collaboration
program define   dw_set_collaboration, rclass
    version 16
    local n_before = 0$DW_WARN_N
    syntax anything(name=model id="model") [, ROOT(string) MEMbers(string) NOBASEline ]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    local model `model'

    if !inlist(`"`model'"', "single-producer", "multi-producer") {
        noi di as error `"{phang}[cso_toolkit.dw_set_collaboration] Unknown collaboration model '`model''.{p_end}"'
        noi di as error "{phang}  Fix: pass single-producer or multi-producer.{p_end}"
        error 198
    }
    _dw_mode, fn(dw_set_collaboration) notpublisher("does not change the project's collaboration model")
    if "$dw_mode" == "reviewer" {
        _dw_warn WRITE_NOT_ALLOWED, fn(dw_set_collaboration) rc(459) ///
            message("Reviewer mode cannot change the project's collaboration model: the call writes cso_project.yml and the provenance sidecars.") ///
            fix("run it in a producer session, then open one pull request with the result for review.")
    }
    if `"`root'"' == "" local root `"$rootFolder"'
    if `"`root'"' == "" local root `"`c(pwd)'"'
    local root = subinstr(`"`root'"', "\", "/", .)
    while length(`"`root'"') > 1 & substr(`"`root'"', -1, 1) == "/" {
        local root = substr(`"`root'"', 1, length(`"`root'"') - 1)
    }
    mata: st_local("isdir", strofreal(direxists(st_local("root"))))
    if !`isdir' {
        noi di as error `"{phang}[cso_toolkit.dw_set_collaboration] Folder not found: `root'{p_end}"'
        noi di as error "{phang}  Fix: pass the repository root as root().{p_end}"
        error 601
    }
    local file `"`root'/cso_project.yml"'

    _dw_current_user me
    quietly _dw_utc
    local now "`r(now)'"

    *---------------------------------------------------------------
    * 1. cso_project.yml
    *---------------------------------------------------------------
    local has_old 0
    local old_collab ""
    local old_since ""
    local old_members ""
    capture confirm file `"`file'"'
    if !_rc {
        local has_old 1
        mata: _dwsc_read_project(st_local("file"))
    }
    local keep_members `"`old_members'"'
    if `"`members'"' != "" local keep_members `"`members'"'
    local keep_members : list retokenize keep_members
    local old_members : list retokenize old_members
    local changed = !`has_old' | `"`old_collab'"' != `"`model'"' | ///
        (`"`members'"' != "" & `"`keep_members'"' != `"`old_members'"')
    if `changed' {
        if `has_old' & `"`old_collab'"' == `"`model'"' & `"`old_since'"' != "" local since `"`old_since'"'
        else local since = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD")
        mata: _dwsc_write_project(st_local("file"), st_local("model"), st_local("since"), ///
            st_local("keep_members"), (`has_old' ? st_local("extra") : ""))
        if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_set_collaboration] wrote `file': collaboration = `model'{p_end}"'
    }
    else if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_set_collaboration] `file' already sets collaboration = `model'; unchanged{p_end}"'

    *---------------------------------------------------------------
    * 2. Baseline the existing sidecars
    *---------------------------------------------------------------
    quietly _dw_files list `"`root'"', pattern("\.provenance\.json$")
    local all `"`r(files)'"'
    local found ""
    foreach f of local all {
        if substr(`"`f'"', 1, 5) == ".git/" | strpos(`"`f'"', "/.git/") continue
        local found `"`found' "`f'""'
    }
    local n_found : word count `found'
    local updated ""
    local n_upd 0
    if "`nobaseline'" == "" {
        foreach f of local found {
            local sc `"`root'/`f'"'
            quietly _dw_json using `"`sc'"', keys(baseline collaboration sha256)
            if r(ok) != 1 | "`r(top)'" != "object" | "`r(t1)'" != "" | "`r(t2)'" != "" {
                if `debug' noi di as txt `"{pstd}dw_set_collaboration: skipped `f'{p_end}"'
                continue
            }
            local sha_t "`r(t3)'"
            local sha_v `"`r(v3)'"'
            local tmp `"`sc'.tmp"'
            mata: st_local("wrote", strofreal(_dwsc_baseline(st_local("sc"), st_local("tmp"), ///
                st_local("model"), st_local("now"), st_local("me"))))
            local ok 0
            if `wrote' {
                quietly _dw_json using `"`tmp'"', keys(baseline.by sha256)
                local ok = r(ok) == 1 & `"`r(v1)'"' == `"`me'"' & "`r(t2)'" == "`sha_t'" & `"`r(v2)'"' == `"`sha_v'"'
                if `ok' {
                    capture copy `"`tmp'"' `"`sc'"', replace
                    local ok = _rc == 0
                }
            }
            capture erase `"`tmp'"'
            if !`ok' {
                _dw_warn PROJECT_RECORD_NOT_UPDATED, fn(dw_set_collaboration) path(`"`sc'"') ///
                    message(`"Could not update `sc'."') ///
                    why("another program holds the file, or this session may not write there.") ///
                    fix("close any program holding the file and run dw_set_collaboration again (it skips sidecars already baselined).")
                continue
            }
            if strpos(`"`f'"', " ") local updated `"`updated' "`f'""'
            else local updated `"`updated' `f'"'
            local ++n_upd
        }
        if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_set_collaboration] baselined `n_upd' of `n_found' provenance sidecar(s) under `root'{p_end}"'
    }

    *---------------------------------------------------------------
    * 3. The session follows the new setting
    *---------------------------------------------------------------
    global dw_collaboration_model "`model'"
    global dw_project_file `"`file'"'
    global dw_session_start "`now'"

    quietly dw_warnings, from(`n_before')
    return add
    return local project_file `"`file'"'
    return local collaboration "`model'"
    return scalar project_file_changed = `changed'
    return scalar sidecars_found = `n_found'
    return scalar sidecars_updated = `n_upd'
    return local updated `"`: list retokenize updated'"'
end

mata:
// Bytes of a file ("" when empty).
string scalar _dwsc_bytes(string scalar f)
{
    real scalar fh, n
    string scalar b
    fh = fopen(f, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fseek(fh, 0, -1)
    b = (n > 0 ? fread(fh, n) : "")
    fclose(fh)
    return(b)
}

void _dwsc_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}

// An unquoted YAML scalar: trailing comment off, one level of quotes off.
string scalar _dwsc_scalar(string scalar v)
{
    real scalar h
    string scalar l, r
    v = strtrim(v)
    h = strpos(v, " #")
    if (h > 0) v = strtrim(substr(v, 1, h - 1))
    if (strlen(v) >= 2) {
        l = substr(v, 1, 1)
        r = substr(v, strlen(v), 1)
        if ((l == char(34) & r == char(34)) | (l == "'" & r == "'")) v = substr(v, 2, strlen(v) - 2)
    }
    return(v)
}

// Read cso_project.yml into the locals old_collab, old_since, old_members
// and extra (the other top-level keys, with their indented lines, as
// written, LF-joined).
void _dwsc_read_project(string scalar f)
{
    string colvector L
    string scalar txt, ln, key, extra, members, collab, since
    real scalar i, c, inmembers, inextra
    txt = subinstr(_dwsc_bytes(f), char(13), "")
    L = J(0, 1, "")
    while (strlen(txt)) {
        c = strpos(txt, char(10))
        if (c == 0) {
            L = L \ txt
            txt = ""
        }
        else {
            L = L \ substr(txt, 1, c - 1)
            txt = substr(txt, c + 1, .)
        }
    }
    collab = since = members = extra = ""
    inmembers = inextra = 0
    for (i = 1; i <= rows(L); i++) {
        ln = L[i]
        if (strtrim(ln) == "" | substr(strtrim(ln), 1, 1) == "#") {
            if (inextra & strtrim(ln) != "") extra = extra + ln + char(10)
            continue
        }
        if (substr(ln, 1, 1) == " " | substr(ln, 1, 1) == char(9) | substr(ln, 1, 1) == "-") {
            if (inmembers & substr(strtrim(ln), 1, 1) == "-") {
                members = members + " " + _dwsc_scalar(substr(strtrim(ln), 2, .))
            }
            else if (inextra) extra = extra + ln + char(10)
            continue
        }
        inmembers = inextra = 0
        c = strpos(ln, ":")
        key = (c > 0 ? strtrim(substr(ln, 1, c - 1)) : "")
        if (key == "collaboration") collab = _dwsc_scalar(substr(ln, c + 1, .))
        else if (key == "collaboration_since") since = _dwsc_scalar(substr(ln, c + 1, .))
        else if (key == "members") inmembers = 1
        else if (key == "schema" | key == "file") {}
        else {
            inextra = 1
            extra = extra + ln + char(10)
        }
    }
    st_local("old_collab", collab)
    st_local("old_since", since)
    st_local("old_members", strtrim(members))
    st_local("extra", extra)
}

void _dwsc_write_project(string scalar f, string scalar model, string scalar since,
                         string scalar members, string scalar extra)
{
    string rowvector m
    string scalar t, nl
    real scalar i
    nl = char(10)
    t = "# cso_project.yml -- project-level cso-toolkit settings. Commit this file." + nl +
        "# Session modes (dw_mode: producer | reviewer | publisher) stay per person in" + nl +
        "# ~/.config/user_config.yml; this file says how many people may produce." + nl +
        "# Change it with dw_set_collaboration() in one reviewed pull request." + nl +
        "schema: cso_project/1" + nl +
        "collaboration: " + model + nl +
        "collaboration_since: " + since + nl
    m = tokens(members)
    if (cols(m)) {
        t = t + "members:" + nl
        for (i = 1; i <= cols(m); i++) t = t + "  - " + m[i] + nl
    }
    t = t + extra
    _dwsc_put(f, t)
}

// A JSON string literal.
string scalar _dwsc_jstr(string scalar s)
{
    s = subinstr(s, "\", "\\")
    s = subinstr(s, char(34), "\" + char(34))
    return(char(34) + s + char(34))
}

// Write the sidecar f, with the baseline object added before its closing
// brace, to tmp; 0 when there is no closing brace.
real scalar _dwsc_baseline(string scalar f, string scalar tmp, string scalar model,
                           string scalar at, string scalar by)
{
    string scalar txt, nl, before, after, member, sep, rev
    real scalar pos
    txt = _dwsc_bytes(f)
    rev = strreverse(txt)
    pos = strpos(rev, "}")
    if (pos == 0) return(0)
    pos = strlen(txt) - pos + 1
    nl = (strpos(txt, char(13) + char(10)) ? char(13) + char(10) : char(10))
    before = substr(txt, 1, pos - 1)
    after = substr(txt, pos, .)
    while (strlen(before) & strpos(" " + char(9) + char(10) + char(13), substr(before, -1, 1))) {
        before = substr(before, 1, strlen(before) - 1)
    }
    member = "  " + char(34) + "baseline" + char(34) + ": {" + nl +
             "    " + char(34) + "collaboration" + char(34) + ": " + _dwsc_jstr(model) + "," + nl +
             "    " + char(34) + "at" + char(34) + ": " + _dwsc_jstr(at) + "," + nl +
             "    " + char(34) + "by" + char(34) + ": " + _dwsc_jstr(by) + nl +
             "  }"
    sep = (substr(before, -1, 1) == "{" ? nl : "," + nl)
    _dwsc_put(tmp, before + sep + member + nl + after)
    return(1)
}
end
