*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_fetch_age -- how old a frozen fetch is (#603).
*
* Internal (dw_api_fetch, dw_api_inventory, dw_publish, dw_run). A frozen fetch
* never expires. What the toolkit does is say how old it is: in
* dw_api_inventory, in the list of the copies a run read, and, when the project
* sets a limit for a source, with a warning. dw_publish makes the same two
* checks on the copies behind a file, and stops a publisher unless the call
* accepts them by name. The same in R (dw_api.R) and Python (dw_api.py); parity
* cases fetch_age and publish_fetch_age.
*
*   _dw_fetch_age days "<time>" [...]
*       the whole days since each fetch time: r(days1), r(days2)...; empty for
*       a time that is not known.
*   _dw_fetch_age limits <api>, fn(<command>)
*       the project's settings: r(max_age), the days after which a copy of this
*       source is old ($dw_fetch_max_age: "uis 365 wb 180", or one number for
*       all; empty without a limit), and r(spread), how many days apart the
*       copies of one source may be fetched ($dw_fetch_max_spread; 90 without
*       it). A setting that is not a number of days stops (198).
*   _dw_fetch_age note, api() key() file() [record() earlier]
*       a copy was read: FETCH_OLD when it is older than the limit; in a run
*       that keeps records the copy is added to fetches.jsonl, once, and
*       FETCH_DATES_MIXED says when the source's copies in that file were
*       fetched far apart. earlier: fetchedat() chose the copy, which is
*       listed and not warned about.
*   _dw_fetch_age behind "<record>"
*       the frozen fetches among the inputs a file's record names: r(named), 1
*       when it names inputs, r(n), and r(api<i>), r(key<i>), r(at<i>),
*       r(age<i>). An input is a frozen fetch when the deposit's _apis/ has a
*       copy of that file name with the same SHA-256.
*   _dw_fetch_age apart "<key>|<time>" [...]
*       r(days) between the two fetched furthest apart and r(text); r(days) is
*       missing with fewer than two known times.
*   _dw_fetch_age summary "<run folder>"
*       r(n) and r(line1)...: the copies a run read, with their dates.

cap program drop _dw_fetch_age
program define   _dw_fetch_age, rclass
    version 16
    gettoken sub 0 : 0, parse(" ,")
    if !inlist("`sub'", "days", "limits", "note", "behind", "apart", "summary") {
        noi di as error "{phang}[cso_toolkit._dw_fetch_age] Unknown subcommand `sub'.{p_end}"
        error 198
    }
    _dwfa_`sub' `0'
    return add
end

cap program drop _dwfa_days
program define   _dwfa_days, rclass
    quietly _dw_utc
    quietly _dw_iso_ms "`r(now)'"
    local now = r(ms)
    local i 0
    while `"`0'"' != "" {
        gettoken at 0 : 0
        local ++i
        quietly _dw_iso_ms `"`at'"'
        local d = max(0, floor((`now' - r(ms)) / 86400000))
        if missing(`now', r(ms)) local d ""
        return local days`i' "`d'"
    }
end

cap program drop _dwfa_limits
program define   _dwfa_limits, rclass
    syntax anything(name=api), FN(string)
    local age `"$dw_fetch_max_age"'
    local n : word count `age'
    local limit ""
    local bad = (`n' > 1 & mod(`n', 2))
    if `n' == 1 local limit `"`age'"'
    forvalues i = 2(2)`n' {
        local days : word `i' of `age'
        if missing(real(`"`days'"')) | real(`"`days'"') < 0 local bad 1
        if `"`: word `=`i' - 1' of `age''"' == `"`api'"' local limit `"`days'"'
    }
    if `"`limit'"' != "" & (missing(real(`"`limit'"')) | real(`"`limit'"') < 0) local bad 1
    if `bad' {
        noi di as error `"{phang}[cso_toolkit.`fn'] The setting dw_fetch_max_age is not a number of days: `age'.{p_end}"'
        noi di as error `"{phang}  Fix: give days for each source by name, such as global dw_fetch_max_age "uis 365 wb 180", or one number for all.{p_end}"'
        error 198
    }
    local spread = strtrim(`"$dw_fetch_max_spread"')
    if `"`spread'"' == "" local spread 90
    if missing(real(`"`spread'"')) | real(`"`spread'"') < 0 {
        noi di as error `"{phang}[cso_toolkit.`fn'] The setting dw_fetch_max_spread is not a number of days: `spread'.{p_end}"'
        noi di as error "{phang}  Fix: give one number of days, such as global dw_fetch_max_spread 90.{p_end}"
        error 198
    }
    return local spread "`spread'"
    return local max_age "`limit'"
end

cap program drop _dwfa_note
program define   _dwfa_note
    syntax , API(string) KEY(string) FILE(string) [ RECORD(string) EARLIER ]
    _dwfa_limits `api', fn(dw_api_fetch)
    local limit "`r(max_age)'"
    local spread "`r(spread)'"
    local dir `"$CSO_RUN_DIR"'
    if `"`dir'"' == "" local dir : env CSO_RUN_DIR
    mata: st_local("in_run", strofreal(st_local("dir") != "" & direxists(st_local("dir"))))
    if "`limit'" == "" & !`in_run' exit

    if `"`record'"' == "" local record `"`file'.provenance.json"'
    local at ""
    local by ""
    local sha ""
    capture quietly _dw_json using `"`record'"', keys(metadata.fetched_at written_at user sha256)
    if !_rc {
        if "`r(t1)'" == "string" local at `"`r(v1)'"'
        else if "`r(t2)'" == "string" local at `"`r(v2)'"'
        if "`r(t3)'" == "string" local by `"`r(v3)'"'
        if "`r(t4)'" == "string" local sha = lower(`"`r(v4)'"')
    }
    _dwfa_days `"`at'"'
    local age "`r(days1)'"
    if "`earlier'" == "" & "`age'" != "" & "`limit'" != "" {
        if `age' > `limit' _dw_warn FETCH_OLD, fn(dw_api_fetch) path(`"`file'"') ///
            message("The frozen copy of `api'/`key' is `age' days old, and the project's limit for `api' is `limit'.") ///
            why("a frozen fetch never expires, so nothing else says that the source may have moved on.") ///
            fix("nothing, if this is the data the result should be made from; or, as the producer, fetch it again with overwrite.")
    }
    if !`in_run' exit
    if "`sha'" == "" {
        capture quietly _dw_sha256 using `"`file'"'
        if !_rc local sha "`r(sha256)'"
    }
    * was and now: the copies of this source before this one, and with it.
    mata: _dwfa_add(st_local("dir") + "/fetches.jsonl")
    if "`listed'" == "1" | "`earlier'" != "" exit
    local was_days .
    if `"`was'"' != "" {
        _dwfa_apart `was'
        local was_days = r(days)
    }
    _dwfa_apart `now'
    local days = r(days)
    if missing(`days') exit
    if `days' > `spread' & (missing(`was_days') | `was_days' <= `spread') _dw_warn FETCH_DATES_MIXED, fn(dw_api_fetch) ///
        message(`"The copies of `api' this run has read were fetched `days' days apart: `r(text)'."') ///
        why("a source changes between two fetches, so the copies may not agree with each other.") ///
        fix("check whether the source had a release in between; if it did, the producer fetches the older ones again with overwrite.")
end

cap program drop _dwfa_apart
program define   _dwfa_apart, rclass
    local n 0
    while `"`0'"' != "" {
        gettoken x 0 : 0
        local cut = strrpos(`"`x'"', "|")
        quietly _dw_iso_ms `"`=substr(`"`x'"', `cut' + 1, .)'"'
        if missing(r(ms)) continue
        local ++n
        local ms = r(ms)
        local k = substr(`"`x'"', 1, `cut' - 1)
        if `n' == 1 | `ms' < 0`lo' {
            local lo = `ms'
            local lo_key `"`k'"'
        }
        if `n' == 1 | `ms' > 0`hi' {
            local hi = `ms'
            local hi_key `"`k'"'
        }
    }
    return scalar days = .
    if `n' < 2 exit
    return scalar days = floor((`hi' - `lo') / 86400000)
    return local text `"`lo_key' on `=string(`lo', "%tcCCYY-NN-DD")', `hi_key' on `=string(`hi', "%tcCCYY-NN-DD")'"'
end

cap program drop _dwfa_behind
program define   _dwfa_behind, rclass
    args rec
    local n 0
    return scalar n = 0
    return scalar named = 0
    capture quietly _dw_json using `"`rec'"', keys(metadata.inputs)
    if _rc | "`r(t1)'" != "array" exit
    local n_inputs = r(v1)
    if `n_inputs' == 0 exit
    return scalar named = 1
    local root = subinstr(`"$teamsRawDataCanonical"', "\", "/", .)
    local root = ustrregexrf(`"`root'"', "/+$", "") + "/_apis"
    mata: st_local("has", strofreal(st_local("root") != "/_apis" & direxists(st_local("root"))))
    if !`has' exit
    local apis : dir `"`root'"' dirs "*", respectcase
    local apis : list sort apis
    local seen ""
    forvalues i = 1/`n_inputs' {
        quietly _dw_json using `"`rec'"', keys(metadata.inputs[`i'].file metadata.inputs[`i'].sha256)
        if "`r(t1)'" != "string" | "`r(t2)'" != "string" continue
        local name = subinstr(`"`r(v1)'"', "\", "/", .)
        local name = substr(`"`name'"', strrpos(`"`name'"', "/") + 1, .)
        local sha = lower("`r(v2)'")
        local stem = substr(`"`name'"', 1, strrpos(`"`name'"', ".") - 1)
        if `"`stem'"' == "" | "`sha'" == "" continue
        foreach a of local apis {
            capture confirm file `"`root'/`a'/`name'"'
            if _rc continue
            quietly _dw_api_versions `"`root'/`a'"', key(`"`stem'"')
            * The same bytes can have been fetched more than once: the last time counts.
            local best ""
            local hit 0
            forvalues j = 1/`r(n)' {
                if "`r(sha256_`j')'" != "`sha'" | (`hit' & "`r(stamp_`j')'" <= "`best'") continue
                local hit 1
                local best "`r(stamp_`j')'"
                local key `"`r(key_`j')'"'
                local at "`r(fetched_at_`j')'"
            }
            if !`hit' continue
            local id `"`a'/`key' `at'"'
            if `: list id in seen' continue
            local seen `"`seen' `"`id'"'"'
            _dwfa_days `"`at'"'
            local ++n
            return local api`n' `"`a'"'
            return local key`n' `"`key'"'
            return local at`n' "`at'"
            return local age`n' "`r(days1)'"
        }
    }
    return scalar n = `n'
end

cap program drop _dwfa_summary
program define   _dwfa_summary, rclass
    args dir
    mata: _dwfa_lines(st_local("dir") + "/fetches.jsonl")
    forvalues i = 1/`n' {
        return local line`i' `"`line`i''"'
    }
    return scalar n = `n'
end

capture mata: mata drop _dwfa_js()
capture mata: mata drop _dwfa_get()
capture mata: mata drop _dwfa_read()
capture mata: mata drop _dwfa_add()
capture mata: mata drop _dwfa_lines()

mata:

/* A string as JSON; an empty one is null. */
string scalar _dwfa_js(string scalar s)
{
    string scalar t
    real scalar i
    if (s == "") return("null")
    t = subinstr(subinstr(s, char(92), 2 * char(92)), char(34), char(92) + char(34))
    for (i = 1; i <= 31; i++) t = subinstr(t, char(i), " ")
    return(char(34) + t + char(34))
}

/* The value of one field in a line of fetches.jsonl, which the toolkit writes
   without spaces in the three languages; null is empty. */
string scalar _dwfa_get(string scalar line, string scalar field)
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

string colvector _dwfa_read(string scalar file)
{
    string colvector L
    if (!fileexists(file)) return(J(0, 1, ""))
    L = cat(file)
    return(rows(L) ? select(L, strtrim(L) :!= "") : J(0, 1, ""))
}

/* Add the caller's copy to the run's list, unless it is there: listed, and
   was and now, the source's copies before this one and with it. */
void _dwfa_add(string scalar file)
{
    string colvector L
    string scalar s, was, one
    real scalar i, fh
    L = _dwfa_read(file)
    was = ""
    for (i = 1; i <= rows(L); i++) {
        if (_dwfa_get(L[i], "api") != st_local("api")) continue
        if (_dwfa_get(L[i], "fetch_key") == st_local("key") & _dwfa_get(L[i], "sha256") == st_local("sha")) {
            st_local("listed", "1")
            return
        }
        if (_dwfa_get(L[i], "chosen") == "true") continue
        was = was + " " + char(96) + char(34) + _dwfa_get(L[i], "fetch_key") + "|" + _dwfa_get(L[i], "fetched_at") + char(34) + char(39)
    }
    one = " " + char(96) + char(34) + st_local("key") + "|" + st_local("at") + char(34) + char(39)
    st_local("was", strtrim(was))
    st_local("now", strtrim(was + one))
    s = "{" + _dwfa_js("api") + ":" + _dwfa_js(st_local("api")) + "," + _dwfa_js("fetch_key") + ":" + _dwfa_js(st_local("key"))
    s = s + "," + _dwfa_js("fetched_at") + ":" + _dwfa_js(st_local("at")) + "," + _dwfa_js("fetched_by") + ":" + _dwfa_js(st_local("by"))
    s = s + "," + _dwfa_js("age_days") + ":" + (st_local("age") == "" ? "null" : st_local("age"))
    s = s + "," + _dwfa_js("sha256") + ":" + _dwfa_js(st_local("sha")) + "," + _dwfa_js("chosen") + ":" + (st_local("earlier") == "" ? "false" : "true")
    s = s + "," + _dwfa_js("language") + ":" + _dwfa_js("Stata") + "}"
    fh = _fopen(file, "a")
    if (fh < 0) return
    fwrite(fh, s + char(10))
    fclose(fh)
}

void _dwfa_lines(string scalar file)
{
    string colvector L, id
    string scalar t
    real colvector o
    real scalar i
    L = _dwfa_read(file)
    st_local("n", strofreal(rows(L)))
    if (!rows(L)) return
    id = J(rows(L), 1, "")
    for (i = 1; i <= rows(L); i++) id[i] = _dwfa_get(L[i], "api") + "/" + _dwfa_get(L[i], "fetch_key")
    o = order((id, strofreal(1::rows(L), "%08.0f")), (1, 2))
    for (i = 1; i <= rows(L); i++) {
        t = _dwfa_get(L[o[i]], "fetched_at")
        t = (t == "" ? "fetch time not known" : "fetched at " + t + ", " + _dwfa_get(L[o[i]], "age_days") + " days old")
        if (_dwfa_get(L[o[i]], "fetched_by") != "") t = t + ", by " + _dwfa_get(L[o[i]], "fetched_by")
        st_local("line" + strofreal(i), id[o[i]] + ": " + t)
    }
}

end
