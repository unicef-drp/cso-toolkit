*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_root -- the folder a kind of data lives in, for this session's mode.
*
*   dw_root [wrk|raw|meta]
*
* Stata's dw_root() (r/R/dw_io.R, python/src/dw_io.py). It reads the
* globals the profile sets for this session's mode: wrk is $teamsWrkData,
* raw $teamsRawData and meta $dwMetaData (the canonical deposit for a
* producer, the sandbox for a reviewer). The kind defaults to wrk.
*
* Returns r(root), empty when the global is not set, and r(kind).

cap program drop dw_root
program define   dw_root, rclass
    syntax [anything(name=kind)]
    local kind `kind'
    if `"`kind'"' == "" local kind "wrk"
    if !inlist(`"`kind'"', "wrk", "raw", "meta") {
        noi di as error `"{phang}[cso_toolkit.dw_root] Unknown kind "`kind'".{p_end}"'
        noi di as error "{phang}  Fix: pass wrk, raw or meta.{p_end}"
        error 198
    }
    local g = cond("`kind'" == "wrk", "teamsWrkData", cond("`kind'" == "raw", "teamsRawData", "dwMetaData"))
    local r `"${`g'}"'
    if "$dw_debug" == "1" noi di as txt `"{pstd}dw_root: kind=`kind' -> `r'{p_end}"'
    return local root `"`r'"'
    return local kind "`kind'"
end
