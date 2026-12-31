*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_use_fetch -- read a saved fetch, and never call the API.
*
* Stata sibling of R/Python dw_use_fetch() (from v0.23.0), for the step of a
* pipeline that uses a fetch, when another step made it. It finds the copy,
* checks it and reads it as dw_api_fetch does, with the same warnings. When
* there is no copy it stops (601, FILE_NOT_FOUND), in a producer's session too,
* and names the do-file that fetches.
*
*   dw_use_fetch api, fetchkey(string) [script(string) ext(string)
*       url(string) ownerrepo(string) ref(string) path(string)
*       request(name=value ...) ignoreargs(string) fetchedat(string)]
*
* The arguments of the fetch, when they are given, are compared with the
* record of the copy, as in dw_api_fetch; without them nothing is compared.
*
* In a run that keeps records the read is listed in fetches.jsonl. Returns what
* dw_api_fetch returns: r(status) (cache), r(path), r(api), r(fetch_key), r(N),
* and the warnings and notes. Parity case places_fetch.

cap program drop dw_use_fetch
program define   dw_use_fetch, rclass
    version 16
    syntax anything(name=api id="api") , [ FETCHkey(string) SCRIPT(string) EXT(string) URL(string) ///
        OWNERrepo(string) REF(string) PATH(string) REQuest(string asis) IGNOREargs(string) FETCHEDat(string) ///
        OVERWRITE REFRESH FETCH(string asis) METAdata(string asis) TAKEover ]
    local live = cond("`overwrite'`refresh'" != "", "`overwrite'`refresh'", cond(`"`macval(fetch)'"' != "", "fetch()", ///
        cond(`"`macval(metadata)'"' != "", "metadata()", "`takeover'")))
    if "`live'" != "" {
        noi di as error "{phang}[cso_toolkit.dw_use_fetch] `live' is not an option of dw_use_fetch.{p_end}"
        noi di as error "{phang}  Why: it only reads a saved fetch; it never calls the API and replaces nothing.{p_end}"
        noi di as error "{phang}  Fix: leave it out here; use it in the call of dw_api_fetch that makes the copy.{p_end}"
        exit 198
    }
    if `"`fetchkey'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_use_fetch] Pass the key of the saved fetch: dw_use_fetch <api>, fetchkey().{p_end}"
        exit 198
    }
    if `"`fetchedat'"' == "" & ustrregexm(lower(`"`macval(0)'"'), "fetched(a|at)?[ ]*\([ ]*\)") {
        noi di as error "{phang}[cso_toolkit.dw_use_fetch] fetchedat() is empty.{p_end}"
        noi di as error "{phang}  Why: read without a time, the call would give the current copy; a macro that is not set gives an empty option.{p_end}"
        noi di as error "{phang}  Fix: pass the fetch time, or leave fetchedat() out.{p_end}"
        exit 198
    }
    * Taken out of the call as the user wrote it, so that a URL or a request
    * reaches dw_api_fetch unchanged.
    local more ""
    foreach k in ext url ownerrepo ref path ignoreargs fetchedat {
        if `"`macval(`k')'"' != "" local more `"`macval(more)' `k'(`"`macval(`k')'"')"'
    }
    if `"`macval(request)'"' != "" local more `"`macval(more)' request(`macval(request)')"'
    global CSO_SAVED_FETCH `"1|`script'"'
    dw_api_fetch `api', fetchkey(`"`fetchkey'"') `macval(more)'
    return add
end
