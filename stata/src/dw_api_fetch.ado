*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_api_fetch -- read an API fetch from the cache, or fetch it once (producer).
*
* Stata sibling of R/Python dw_api_fetch(), with the same cache and the same
* mode contract:
*
*   1. Without overwrite, a cache hit is read with dw_use: the sandbox cache
*      $teamsRawData/_apis/<api>/<fetchkey>.<ext> first, then the canonical
*      $teamsRawDataCanonical/_apis/... . Any api's CSV cache reads here,
*      whichever language wrote it.
*   2. On a miss (or with overwrite) a live fetch needs a producer session:
*      $dw_apis_allowed TRUE, or, when it is not set, $dw_mode producer.
*      Otherwise it stops with the [cso_toolkit.dw_api] envelope (459).
*      overwrite always stops in a reviewer session (459).
*   3. Stata fetches two sources itself, with Stata's copy (no shell):
*        csv         url(): a CSV at a URL (SDMX REST-CSV, Data360 files,
*                    ILOSTAT format=.csv)
*        github_raw  ownerrepo() [ref(main)] path(): a .csv or .tsv file
*                    from raw.githubusercontent.com
*      Every other api the R and Python wrappers know (uis, sdmx,
*      sdmx_codelist, wb, wb_indicators, ilo, unsd_sdg, http, json_get)
*      stops with 198: fetch it with R or Python, then read the cache here.
*   4. The result is written with dw_save to the sandbox cache, with the
*      metadata R and Python record (api, fetch_key, fetched_at,
*      elapsed_secs, refresh_flag, fetch_args; Stata writes them as text).
*      overwrite replaces an existing cache (dw_save, overwrite).
*
*   dw_api_fetch api, fetchkey(string) [ext(string) overwrite
*       url(string) ownerrepo(string) ref(string) path(string)
*       idvars(varlist) metadata(string) takeover]
*
* ext() defaults to csv (github_raw: the extension of path()). idvars()
* names the cache's key for dw_save's isid check; by default every
* variable, so only an exact duplicate row stops the save.
*
* cachekey() and refresh, the names of fetchkey() and overwrite before
* v0.21.0, stop with a message.
*
* Returns r(status) (cache, fetched), r(path) (the file read or written),
* r(api), r(fetch_key), r(N); and the warnings and notes it raised, as
* dw_warnings returns them: r(n_warnings), r(warning_codes), r(warning1_code)...

cap program drop dw_api_fetch
program define   dw_api_fetch, rclass
    version 16
    syntax anything(name=api id="api") , [ FETCHkey(string) EXT(string) OVERWRITE ///
        URL(string) OWNERrepo(string) REF(string) PATH(string) ///
        IDvars(string) METAdata(string asis) TAKEover CACHEkey(string) REFRESH ]
    if `"`cachekey'"' != "" _dw_args renamed dw_api_fetch cachekey() fetchkey()
    if "`refresh'" != "" _dw_args renamed dw_api_fetch refresh overwrite
    if `"`fetchkey'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] Pass the key of the frozen fetch: dw_api_fetch <api>, fetchkey().{p_end}"
        error 198
    }
    if "`overwrite'" != "" _dw_args producer dw_api_fetch "a frozen fetch"
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    local api `api'
    local known "uis sdmx sdmx_codelist wb wb_indicators ilo unsd_sdg github_raw http json_get csv"
    local own "csv github_raw"
    if `: word count `api'' != 1 {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] Pass one api: dw_api_fetch <api>, fetchkey().{p_end}"
        error 198
    }
    if "`ext'" == "" {
        local ext "csv"
        if "`api'" == "github_raw" & ustrregexm(`"`path'"', "\.([A-Za-z0-9]+)$") local ext = ustrregexs(1)
    }

    * Both cache paths up front, as R and Python do: an unset root stops.
    if "$teamsRawData" == "" {
        noi di as error "{phang}[cso_toolkit.dw_api] teamsRawData global is not set.{p_end}"
        noi di as error "{phang}  This means the profile do-file has not run, or it did not set the global.{p_end}"
        noi di as error "{phang}  Fix: run the profile first, OR set the global directly (global teamsRawData /path/to/raw).{p_end}"
        error 198
    }
    local cache_path "$teamsRawData/_apis/`api'/`fetchkey'.`ext'"
    _dw_api_cache_path `"`api'"' `"`fetchkey'"' `"`ext'"'
    local canon_path `"`r(path)'"'
    local cache_path = subinstr(`"`cache_path'"', "\", "/", .)

    if "`overwrite'" == "" {
        local hit ""
        capture confirm file `"`cache_path'"'
        if !_rc local hit `"`cache_path'"'
        else {
            capture confirm file `"`canon_path'"'
            if !_rc local hit `"`canon_path'"'
        }
        if `"`hit'"' != "" {
            if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_api_fetch] `api'/`fetchkey': cache hit{p_end}"'
            if `debug' noi di as txt `"{pstd}dw_api_fetch: cache_path=`hit'{p_end}"'
            * dw_use's own order applies: a reviewer reads the canonical
            * copy first, as in R and Python. r(path) is the file read.
            _dwaf_read `"`hit'"'
            local hit `"`r(resolved)'"'
            local n_before = 0$DW_WARN_N
            capture confirm file `"`hit'.provenance.json"'
            if _rc _dw_warn FETCH_NO_RECORD, fn(dw_api_fetch) path(`"`hit'"') ///
                message("The frozen copy of `api'/`fetchkey' has no provenance record.") ///
                why("nothing says who fetched it, when, or whether it has changed since.") ///
                fix("ask the producer to fetch it again with overwrite, which writes the record.")
            quietly dw_warnings, from(`n_before')
            return add
            return scalar N = _N
            return local fetch_key "`fetchkey'"
            return local api "`api'"
            return local path `"`hit'"'
            return local status "cache"
            exit
        }
    }

    local allowed = inlist(lower("$dw_apis_allowed"), "true", "1", "yes")
    if "$dw_apis_allowed" == "" local allowed = ("$dw_mode" == "producer")
    if !`allowed' {
        local cached 0
        capture confirm file `"`cache_path'"'
        if !_rc local cached 1
        capture confirm file `"`canon_path'"'
        if !_rc local cached 1
        if "`overwrite'" != "" & `cached' local reason "overwrite requested; the cache at `canon_path' is read without it"
        else local reason "cache missing at `canon_path'"
        noi di as error "{phang}[cso_toolkit.dw_api] Reviewer mode forbids live API calls.{p_end}"
        noi di as error `"{phang}  Call:   dw_api_fetch `api', fetchkey(`fetchkey'){p_end}"'
        noi di as error `"{phang}  Reason: `reason'{p_end}"'
        noi di as error "{phang}  Fix:{p_end}"
        noi di as error "{phang2}1. The expected workflow is that a Database Manager has already populated the cache under teamsRawDataCanonical/_apis/. Verify the cache file exists at the path above.{p_end}"
        noi di as error "{phang2}2. If you ARE the producer, switch modes: dw_mode: producer in user_config.yml, then run the profile again.{p_end}"
        error 459
    }

    if !`: list api in own' {
        if `: list api in known' {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] Stata fetches from csv and github_raw only; api `api' is fetched with R or Python.{p_end}"
            noi di as error `"{phang}  Fix: run dw_api_fetch for `api' (cache key `fetchkey') in an R or Python producer session; the cache it writes then reads here with the same call.{p_end}"'
        }
        else {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] Unsupported api '`api''.{p_end}"
            noi di as error "{phang}  Supported: `known' (Stata fetches csv and github_raw).{p_end}"
            noi di as error "{phang}  Fix: pass one of the supported names as the api.{p_end}"
        }
        error 198
    }
    if !inlist("`ext'", "csv", "tsv") {
        noi di as error "{phang}[cso_toolkit.dw_api_fetch] Stata writes a fetched cache as csv or tsv; got ext(`ext').{p_end}"
        noi di as error "{phang}  Fix: drop ext() to take csv, or fetch this cache with R or Python.{p_end}"
        error 198
    }
    if "`api'" == "csv" {
        if `"`url'"' == "" {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] api csv needs url().{p_end}"
            error 198
        }
        local src `"`url'"'
        local fargs `"url=`url'"'
    }
    else {
        if `"`ownerrepo'"' == "" | `"`path'"' == "" {
            noi di as error "{phang}[cso_toolkit.dw_api_fetch] api github_raw needs ownerrepo() and path().{p_end}"
            error 198
        }
        if `"`ref'"' == "" local ref "main"
        local src `"https://raw.githubusercontent.com/`ownerrepo'/`ref'/`path'"'
        local fargs `"owner_repo=`ownerrepo', ref=`ref', path=`path'"'
    }

    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_api_fetch] `api'/`fetchkey': fetching live{p_end}"'
    local t0 = clock("`c(current_date)' `c(current_time)'", "DMYhms")
    tempfile raw
    local tmp `"`raw'.`ext'"'
    capture copy `"`src'"' `"`tmp'"', replace
    if _rc {
        local rc = _rc
        noi di as error `"{phang}[cso_toolkit.dw_api] HTTP GET could not reach: `src' (r(`rc')).{p_end}"'
        noi di as error "{phang}  Fix: check the URL and the network (a proxy may need Stata's set httpproxy).{p_end}"
        error 631
    }
    capture noisily _dwaf_read `"`tmp'"'
    if _rc {
        local rc = _rc
        capture erase `"`tmp'"'
        noi di as error `"{phang}[cso_toolkit.dw_api_fetch] Could not read the response from `src' as `ext'.{p_end}"'
        noi di as error "{phang}  Fix: check that the URL returns `ext' (some endpoints return an HTML error page instead).{p_end}"
        error `rc'
    }
    capture erase `"`tmp'"'
    local elapsed = (clock("`c(current_date)' `c(current_time)'", "DMYhms") - `t0') / 1000

    quietly _dw_utc
    local now "`r(now)'"
    local replacing 0
    if "`overwrite'" != "" {
        capture confirm file `"`cache_path'"'
        if !_rc local replacing 1
    }
    if "`idvars'" == "" local idvars "_all"
    local meta `"api `api'; fetch_key `fetchkey'; fetched_at `now'; elapsed_secs `elapsed'; refresh_flag `=cond("`overwrite'" == "", "false", "true")'; fetch_args `=subinstr(`"`fargs'"', ";", ",", .)'"'
    if `"`metadata'"' != "" local meta `"`meta'; `metadata'"'
    local dir = substr(`"`cache_path'"', 1, strrpos(`"`cache_path'"', "/") - 1)
    quietly _dw_files mkdir `"`dir'"'
    local ow = cond(`replacing', "overwrite force", "")
    quietly dw_save, filename("`fetchkey'.`ext'") path(`"`dir'"') idvars(`idvars') ///
        metadata(`"`meta'"') `ow' `takeover'
    local n_before = 0$DW_WARN_N
    if "`overwrite'" == "" _dw_warn FETCH_NEW, fn(dw_api_fetch) path(`"`cache_path'"') ///
        message("`api'/`fetchkey' had no frozen copy, so the API was called and the answer frozen.") ///
        why("a new source, a new key and a mistyped key all look the same here.") ///
        fix("nothing, if the key is new; if not, correct fetchkey() and delete the new copy.")
    quietly dw_warnings, from(`n_before')
    return add
    return scalar N = _N
    return local fetch_key "`fetchkey'"
    return local api "`api'"
    return local path `"`cache_path'"'
    return local status "fetched"
end

* Read a cache or a fetched file with dw_use, which dispatches on the
* extension.
cap program drop _dwaf_read
program define _dwaf_read, rclass
    args f
    local f = subinstr(`"`f'"', "\", "/", .)
    local dir = substr(`"`f'"', 1, strrpos(`"`f'"', "/") - 1)
    local name = substr(`"`f'"', strrpos(`"`f'"', "/") + 1, .)
    quietly dw_use, filename(`"`name'"') path(`"`dir'"')
    return local resolved `"`r(resolved)'"'
end
