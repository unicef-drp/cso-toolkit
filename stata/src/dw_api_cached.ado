*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_api_cached -- read a cached API fetch; never touches the network.
*
* Stata sibling of R/Python dw_api_cached(). Reads
* $teamsRawDataCanonical/_apis/<api>/<cache_key>.<ext> with dw_use, in any
* mode: the cache is the deposit a Database Manager wrote with
* dw_api_fetch in a producer session, and a reviewer reads it as is.
*
*   dw_api_cached <api> <cache_key> [, ext(csv)]
*
* ext() is the cache file's extension (csv by default, also tsv, dta,
* csv.gz, tsv.gz, xlsx: what dw_use reads). The data replace the data in
* memory, as dw_use does.
*
* Stops with the envelope when $teamsRawDataCanonical is not set (198) and
* when there is no cache file (601; a wrong ext() is a common cause).
* Returns r(path), r(api), r(cache_key), r(N).

cap program drop dw_api_cached
program define   dw_api_cached, rclass
    version 16
    syntax anything(name=args id="api and cache_key") [, EXT(string) ]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    gettoken api args : args
    gettoken key args : args
    if `"`key'"' == "" | `"`args'"' != "" {
        noi di as error "{phang}[cso_toolkit.dw_api_cached] Pass the api and the cache key: dw_api_cached <api> <cache_key> [, ext()].{p_end}"
        error 198
    }
    if "`ext'" == "" local ext "csv"
    _dw_api_cache_path `"`api'"' `"`key'"' `"`ext'"'
    local path `"`r(path)'"'
    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_api_cached] reading cache `api'/`key'{p_end}"'
    if `debug' noi di as txt `"{pstd}dw_api_cached: cache_path=`path'{p_end}"'
    capture confirm file `"`path'"'
    if _rc {
        noi di as error `"{phang}[cso_toolkit.dw_api_cached] No cache at `path'{p_end}"'
        noi di as error "{phang}  Reason: the cached fetch has not been produced yet (or the wrong api / cache_key / ext was passed).{p_end}"
        noi di as error `"{phang}  Fix: 1. Ask the Database Manager to run dw_api_fetch for api `api', cache key `key', in producer mode, OR 2. check the api, cache key and ext() spelling: an ext() mismatch is a common cause.{p_end}"'
        error 601
    }
    local slash = strrpos(`"`path'"', "/")
    local fname = substr(`"`path'"', `slash' + 1, .)
    local fdir = substr(`"`path'"', 1, `slash' - 1)
    quietly dw_use, filename(`"`fname'"') path(`"`fdir'"')
    if `verbose' noi di as txt "{phang}[cso_toolkit.dw_api_cached] loaded `=_N' rows{p_end}"
    return local path `"`path'"'
    return local api `"`api'"'
    return local cache_key `"`key'"'
    return scalar N = _N
end
