*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_run_list -- the files a run reads and fetches.
*
* Internal (dw_use, dw_merge, dw_api_fetch, dw_download_raw, dw_groupings,
* dw_run). While a run is on ($CSO_RUN_DIR, or the environment variable of
* that name), two lists are kept in its folder, a line of JSON for each file:
* inputs.jsonl has every file dw_use read, and fetches.jsonl every file brought
* in from a source and every frozen copy of one that was read. run.json has
* both. Outside a run nothing is written. The same in R (dw_io.R) and Python
* (dw_io.py); parity case run_files_read.
*
* A file the toolkit reads for itself (the reference of a comparison, a frozen
* copy that dw_api_fetch reads) is no input of the step: the caller sets the
* global CSO_UNLISTED to 1 before dw_use, which drops it as it starts.
*
*   _dw_run_list input "<file>" [, fn(<command>)]
*       dw_use read the file. One line for each file, content and node. The
*       SHA-256 is calculated once in a run: a file with the same size and time
*       of change is not read again, unless it changed in the second in which
*       it was listed or later. Stata 16 cannot tell the time of a file, and
*       reads it again.
*   _dw_run_list fetch "<file>", fn() status() [api() key() url() record() earlier]
*       a file was fetched (status fetched, new, same or replaced), which is
*       always listed, or a frozen copy was read (status frozen), which is
*       listed once for each node, and not after this run's own fetch of it.
*       r(on): 0 outside a run. r(seen): 1 when the list had this content.
*       r(was): the other copies of the source that were there, "key|time".
*   _dw_run_list place "<file>"
*       r(file), the whole path with /; r(place), its name from the project's
*       folders, the same in every role.
*   _dw_run_list summary "<run folder>"
*       r(n_fetches), r(fetch1)..., r(n_inputs), r(input1)...: for the log.

cap program drop _dw_run_list
program define   _dw_run_list, rclass
    version 16
    gettoken sub 0 : 0
    if !inlist("`sub'", "input", "fetch", "place", "summary") {
        noi di as error "{phang}[cso_toolkit._dw_run_list] Unknown subcommand `sub'.{p_end}"
        error 198
    }
    if "`sub'" == "place" {
        gettoken file : 0
        _dwrl_place `"`file'"'
        return local file `"`file'"'
        return local place `"`place'"'
        exit
    }
    if "`sub'" == "summary" {
        gettoken dir 0 : 0
        mata: _dwrl_summary(st_local("dir"))
        foreach w in fetch input {
            return scalar n_`w's = `n_`w''
            forvalues i = 1/`n_`w'' {
                return local `w'`i' `"`macval(`w'`i')'"'
            }
        }
        exit
    }
    syntax anything(name=file) [, FN(string) STATUS(string) API(string) KEY(string) URL(string) RECORD(string) EARLIER ]
    local file `file'
    local dir `"$CSO_RUN_DIR"'
    if `"`dir'"' == "" local dir : env CSO_RUN_DIR
    mata: st_local("on", strofreal(st_local("dir") != "" & direxists(st_local("dir"))))
    return scalar on = `on'
    return scalar seen = 0
    if !`on' exit
    if "`fn'" == "" local fn "dw_use"
    local list = cond("`sub'" == "input", "inputs.jsonl", "fetches.jsonl")
    if "`sub'" == "input" capture noisily _dwrl_input `"`file'"' `"`dir'"'
    else capture noisily _dwrl_fetch `"`file'"' `"`dir'"' "`fn'" "`status'" `"`api'"' `"`key'"' `"`url'"' `"`record'"' "`earlier'"
    if _rc {
        _dw_warn RUN_RECORD_INCOMPLETE, fn(`fn') ///
            message(`"`=substr(`"`file'"', strrpos(subinstr(`"`file'"', "\", "/", .), "/") + 1, .)' could not be added to the run's list `list'."') ///
            why("the list says which files the run used, and it lacks this one. The file itself was read or saved.") ///
            fix("check that you can write to the run's folder, then run again if the list matters.")
        exit
    }
    if "`sub'" == "fetch" {
        return scalar seen = r(seen)
        return local was `"`r(was)'"'
    }
end

* The caller's file, whole and with /, and place, its name from the project's
* folders.
cap program drop _dwrl_place
program define   _dwrl_place
    args file
    local file = subinstr(`"`file'"', "\", "/", .)
    if !ustrregexm(`"`file'"', "^([A-Za-z]:|/|~)") local file = subinstr(`"`c(pwd)'"', "\", "/", .) + `"/`file'"'

    * The same name in every role: wrk/, raw/, deposit/ or project/ and the
    * path below it, wherever the file is; the full path for another file.
    local at `"`file'"'
    if strtrim(`"$dwZDrive"') != "" & strtrim(`"$teamsFolderCanonical"') != "" {
        _dw_swap_root `"`file'"' `"$dwZDrive"' `"$teamsFolderCanonical"'
        if `"`r(path)'"' != "" local at `"`r(path)'"'
    }
    local place ""
    if "$dw_mode" == "producer" & strtrim(`"$rootFolder"') != "" {
        _dw_swap_root `"`file'"' `"$rootFolder"'
        if r(under) {
            capture quietly _dw_where `"`file'"', fn(dw_use)
            if !_rc {
                if r(set) local place `"`r(name)'"'
            }
        }
    }
    foreach g in teamsWrkDataCanonical teamsWrkData teamsRawDataCanonical teamsRawData teamsFolderCanonical teamsFolder projectFolder rootFolder {
        if `"`place'"' != "" | strtrim(`"${`g'}"') == "" continue
        _dw_swap_root `"`at'"' `"${`g'}"'
        local word = cond(strpos("`g'", "Wrk"), "wrk", cond(strpos("`g'", "Raw"), "raw", cond(strpos("`g'", "teams"), "deposit", "project")))
        if `"`r(rel)'"' != "" local place `"`word'/`r(rel)'"'
    }
    if `"`place'"' == "" local place `"`file'"'
    c_local file `"`file'"'
    c_local place `"`place'"'
end

* What both lists need, as locals of the caller: the file, its place and size,
* the node and its record.
cap program drop _dwrl_file
program define   _dwrl_file
    args file record
    _dwrl_place `"`file'"'
    local node `"$DW_RUN_NODE"'
    if `"`node'"' == "" local node : env CSO_RUN_NODE
    quietly _dw_files size `"`file'"'
    local bytes = strofreal(r(size), "%20.0f")

    if `"`record'"' == "" local record `"`file'.provenance.json"'
    local names "r_sha r_written r_user r_by r_at m_at m_url r_url m_api m_key"
    capture quietly _dw_json using `"`record'"', keys(sha256 written_at user fetched_by fetched_at metadata.fetched_at metadata.url url metadata.api metadata.fetch_key)
    if !_rc {
        forvalues i = 1/10 {
            local x : word `i' of `names'
            if "`r(t`i')'" == "string" local `x' `"`r(v`i')'"'
        }
    }
    foreach x in file place node bytes `names' {
        c_local `x' `"``x''"'
    }
end

cap program drop _dwrl_input
program define   _dwrl_input
    args file dir
    quietly _dw_utc
    local now "`r(now)'"
    _dwrl_file `"`file'"'
    quietly _dw_files mtime `"`file'"'
    local changed "`r(mtime)'"
    mata: _dwrl_known(st_local("dir") + "/inputs.jsonl")
    if "`sha'" == "" {
        quietly _dw_read_keep sha `"`file'"'
        local sha "`r(sha256)'"
        mata: _dwrl_known(st_local("dir") + "/inputs.jsonl")
    }
    if "`listed'" == "1" exit
    mata: _dwrl_add_input(st_local("dir") + "/inputs.jsonl")
end

cap program drop _dwrl_fetch
program define   _dwrl_fetch, rclass
    args file dir fn status api key url record earlier
    _dwrl_file `"`file'"' `"`record'"'
    quietly _dw_sha256 using `"`file'"'
    local sha = lower("`r(sha256)'")
    local at `"`r_at'"'
    if "`at'" == "" local at `"`m_at'"'
    if "`at'" == "" local at `"`r_written'"'
    if "`status'" != "frozen" _dw_current_user by
    else local by = cond(`"`r_user'"' != "", `"`r_user'"', `"`r_by'"')
    _dw_fetch_age days `"`at'"'
    local age "`r(days1)'"
    mata: _dwrl_add_fetch(st_local("dir") + "/fetches.jsonl")
    return scalar seen = `seen'
    return local was `"`was'"'
end

capture mata: mata drop _dwrl_js()
capture mata: mata drop _dwrl_get()
capture mata: mata drop _dwrl_read()
capture mata: mata drop _dwrl_put()
capture mata: mata drop _dwrl_pair()
capture mata: mata drop _dwrl_known()
capture mata: mata drop _dwrl_add_input()
capture mata: mata drop _dwrl_add_fetch()
capture mata: mata drop _dwrl_say()
capture mata: mata drop _dwrl_summary()

mata:

/* A string as JSON; an empty one is null. */
string scalar _dwrl_js(string scalar s)
{
    string scalar t
    real scalar i
    if (s == "") return("null")
    t = subinstr(subinstr(s, char(92), 2 * char(92)), char(34), char(92) + char(34))
    for (i = 1; i <= 31; i++) t = subinstr(t, char(i), " ")
    return(char(34) + t + char(34))
}

/* The value of one field in a line of a list, which the toolkit writes
   without spaces in the three languages; null is empty. */
string scalar _dwrl_get(string scalar line, string scalar field)
{
    string scalar out, c
    real scalar i
    i = strpos(line, char(34) + field + char(34) + ":")
    if (!i) return("")
    i = i + strlen(field) + 3
    out = ""
    if (substr(line, i, 1) != char(34)) {
        while (i <= strlen(line) & !strpos(",}", substr(line, i, 1))) out = out + substr(line, i++, 1)
        return(out == "null" ? "" : out)
    }
    for (i++; i <= strlen(line); i++) {
        c = substr(line, i, 1)
        if (c == char(34)) break
        if (c == char(92)) c = substr(line, ++i, 1)
        out = out + c
    }
    return(out)
}

string colvector _dwrl_read(string scalar file)
{
    string colvector L
    if (!fileexists(file)) return(J(0, 1, ""))
    L = cat(file)
    // A line that was cut short is left out, as in R and Python.
    if (rows(L)) L = select(L, (substr(strtrim(L), 1, 1) :== "{") :& (substr(strtrim(L), -1, 1) :== "}"))
    return(length(L) ? L : J(0, 1, ""))   // select() of one row can give 1 x 0
}

void _dwrl_put(string scalar file, string scalar line)
{
    real scalar fh
    fh = fopen(file, "a")
    fwrite(fh, "{" + line + "}" + char(10))
    fclose(fh)
}

string scalar _dwrl_pair(string scalar field, string scalar value)
{
    return(_dwrl_js(field) + ":" + _dwrl_js(value))
}

/* What the list has of the caller's file: sha, when it is unchanged since it
   was listed, and listed, whether that content is there for this node. */
void _dwrl_known(string scalar file)
{
    string colvector L
    string scalar changed
    real scalar i
    L = _dwrl_read(file)
    changed = st_local("changed")
    for (i = rows(L); i >= 1; i--) {
        if (_dwrl_get(L[i], "path") != st_local("file")) continue
        if (st_local("sha") == "" & changed != "" & _dwrl_get(L[i], "modified_at") == changed &
            _dwrl_get(L[i], "bytes") == st_local("bytes") & changed < _dwrl_get(L[i], "read_at")) st_local("sha", _dwrl_get(L[i], "sha256"))
        if (st_local("sha") != "" & _dwrl_get(L[i], "sha256") == st_local("sha") & _dwrl_get(L[i], "node") == st_local("node")) st_local("listed", "1")
    }
}

void _dwrl_add_input(string scalar file)
{
    string scalar s, source, saved_by, at
    source = (st_local("m_url") != "" ? st_local("m_url") : st_local("r_url"))
    if (source == "" & st_local("m_api") != "") source = st_local("m_api") + "/" + st_local("m_key")
    saved_by = (st_local("r_user") != "" ? st_local("r_user") : st_local("r_by"))
    at = (st_local("m_at") != "" ? st_local("m_at") : st_local("r_at"))
    s = _dwrl_pair("file", st_local("place")) + "," + _dwrl_pair("path", st_local("file")) + "," + _dwrl_js("bytes") + ":" + st_local("bytes")
    s = s + "," + _dwrl_pair("sha256", st_local("sha")) + "," + _dwrl_pair("recorded_sha256", strlower(st_local("r_sha")))
    s = s + "," + _dwrl_pair("saved_at", st_local("r_written")) + "," + _dwrl_pair("saved_by", saved_by)
    s = s + "," + _dwrl_pair("fetched_at", at) + "," + _dwrl_pair("source", source)
    s = s + "," + _dwrl_pair("node", st_local("node")) + "," + _dwrl_pair("read_at", st_local("now"))
    s = s + "," + _dwrl_pair("modified_at", st_local("changed")) + "," + _dwrl_pair("language", "Stata")
    _dwrl_put(file, s)
}

/* Add the caller's fetch or copy: seen, and was, the source's copies that were
   there, without those that fetchedat() chose. */
void _dwrl_add_fetch(string scalar file)
{
    string colvector L
    string scalar s, was
    real scalar i, seen, here
    L = _dwrl_read(file)
    was = ""
    seen = here = 0
    for (i = 1; i <= rows(L); i++) {
        if (_dwrl_get(L[i], "api") != st_local("api")) continue
        s = (st_local("api") == "" ? "file" : "fetch_key")
        if (_dwrl_get(L[i], s) == st_local(s == "file" ? "place" : "key") & _dwrl_get(L[i], "sha256") == st_local("sha")) {
            seen = 1
            if (_dwrl_get(L[i], "node") == st_local("node")) here = 1
        }
        if (_dwrl_get(L[i], "chosen") == "true" | st_local("api") == "") continue
        was = was + " " + char(96) + char(34) + _dwrl_get(L[i], "fetch_key") + "|" + _dwrl_get(L[i], "fetched_at") + char(34) + char(39)
    }
    st_local("seen", strofreal(seen))
    st_local("was", strtrim(was))
    if (here & st_local("status") == "frozen") return
    s = _dwrl_pair("api", st_local("api")) + "," + _dwrl_pair("fetch_key", st_local("key")) + "," + _dwrl_pair("file", st_local("place"))
    s = s + "," + _dwrl_pair("url", st_local("url")) + "," + _dwrl_js("bytes") + ":" + st_local("bytes") + "," + _dwrl_pair("sha256", st_local("sha"))
    s = s + "," + _dwrl_pair("fetched_at", st_local("at")) + "," + _dwrl_pair("fetched_by", st_local("by"))
    s = s + "," + _dwrl_js("age_days") + ":" + (st_local("age") == "" ? "null" : st_local("age"))
    s = s + "," + _dwrl_js("chosen") + ":" + (st_local("earlier") == "" ? "false" : "true")
    s = s + "," + _dwrl_pair("status", st_local("status")) + "," + _dwrl_pair("function", st_local("fn"))
    s = s + "," + _dwrl_pair("node", st_local("node")) + "," + _dwrl_pair("language", "Stata")
    _dwrl_put(file, s)
}

/* The lines for the log: each once, sorted; <w>1... and n_<w> in the caller. */
void _dwrl_say(string scalar w, string colvector T)
{
    real scalar i
    if (rows(T)) T = uniqrows(T)
    st_local("n_" + w, strofreal(rows(T)))
    for (i = 1; i <= rows(T); i++) st_local(w + strofreal(i), T[i])
}

void _dwrl_summary(string scalar dir)
{
    string colvector L, T
    string scalar by
    real scalar i
    L = _dwrl_read(dir + "/fetches.jsonl")
    T = J(rows(L), 1, "")
    for (i = 1; i <= rows(L); i++) {
        by = _dwrl_get(L[i], "fetched_by")
        T[i] = (_dwrl_get(L[i], "api") == "" ? _dwrl_get(L[i], "file") : _dwrl_get(L[i], "api") + "/" + _dwrl_get(L[i], "fetch_key")) + ": " +
            (_dwrl_get(L[i], "fetched_at") == "" ? "fetch time not known" : "fetched at " + _dwrl_get(L[i], "fetched_at") + ", " + _dwrl_get(L[i], "age_days") + " days old") +
            (by == "" ? "" : ", by " + by) + " (" + _dwrl_get(L[i], "function") + ", " + _dwrl_get(L[i], "status") + ")"
    }
    _dwrl_say("fetch", T)
    L = _dwrl_read(dir + "/inputs.jsonl")
    T = J(rows(L), 1, "")
    for (i = 1; i <= rows(L); i++) {
        by = _dwrl_get(L[i], "saved_by")
        by = (by == "" ? "" : ", by " + by)
        T[i] = _dwrl_get(L[i], "file") + ": SHA-256 " + substr(_dwrl_get(L[i], "sha256"), 1, 12) + ", " +
            (_dwrl_get(L[i], "saved_at") != "" ? "saved at " + _dwrl_get(L[i], "saved_at") + by :
            (_dwrl_get(L[i], "fetched_at") != "" ? "fetched at " + _dwrl_get(L[i], "fetched_at") + by : "with no record of when it was saved"))
    }
    _dwrl_say("input", T)
}

end
