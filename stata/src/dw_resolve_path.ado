*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_resolve_path -- build a warehouse path from a kind's root.
*
*   dw_resolve_path , [kind(wrk|raw|meta)] path(<subpath>)
*   dw_resolve_path , [kind(wrk|raw|meta)] name(<file>) [sector(<s>) vintage(<v>)]
*
* Stata's dw_resolve_path() (r/R/dw_io.R, python/src/dw_io.py). The root is
* dw_root's for the kind (default wrk). With name(), the subpath is
* <sector>/<vintage>/<name>, leaving out what is not given; with path(),
* it is path() as given. Repeated slashes in the subpath become one and a
* leading slash is dropped, so the result is <root>/<subpath>. name() wins
* when both are given, as in R and Python.
*
* Stops, with the [cso_toolkit.dw_resolve_path] envelope, when the root's
* global is not set or neither name() nor path() is given.
*
* Returns r(path).

cap program drop dw_resolve_path
program define   dw_resolve_path, rclass
    syntax , [KINd(string) Path(string) Name(string) SECtor(string) VIntage(string)]
    if `"`kind'"' == "" local kind "wrk"
    if !inlist(`"`kind'"', "wrk", "raw", "meta") {
        noi di as error `"{phang}[cso_toolkit.dw_resolve_path] Unknown kind "`kind'".{p_end}"'
        noi di as error "{phang}  Fix: pass kind(wrk), kind(raw) or kind(meta).{p_end}"
        error 198
    }
    quietly dw_root `kind'
    local root `"`r(root)'"'
    local g = cond("`kind'" == "wrk", "teamsWrkData", cond("`kind'" == "raw", "teamsRawData", "dwMetaData"))
    if `"`root'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_resolve_path] The global `g' is not set.{p_end}"
        noi di as error "{phang}  Why: this usually means the profile has not run yet in this session.{p_end}"
        noi di as error `"{phang}  Fix: run the profile before dw_resolve_path, or set it yourself: global `g' "/path/to/`kind'".{p_end}"'
        error 198
    }
    if `"`name'"' != "" local sub `"`sector'/`vintage'/`name'"'
    else if `"`path'"' != "" local sub `"`path'"'
    else {
        noi di as error "{phang}[cso_toolkit.dw_resolve_path] Neither path() nor name() was given.{p_end}"
        noi di as error "{phang}  Why: one of them is needed to build a path under the root.{p_end}"
        noi di as error "{phang}  Fix: pass path(sector/file.csv), or name(file.csv) with sector().{p_end}"
        error 198
    }
    while strpos(`"`sub'"', "//") {
        local sub = subinstr(`"`sub'"', "//", "/", .)
    }
    if substr(`"`sub'"', 1, 1) == "/" local sub = substr(`"`sub'"', 2, .)
    local out `"`root'/`sub'"'
    if "$dw_debug" == "1" noi di as txt `"{pstd}dw_resolve_path: kind=`kind' root=`root' -> `out'{p_end}"'
    return local path `"`out'"'
end
