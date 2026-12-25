*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_api_cache_path -- the canonical cache file of an API fetch.
*
* Internal (dw_api_cached, dw_pop). R's .dw_api_canonical_cache_path():
*
*   _dw_api_cache_path <api> <cache_key> <ext>
*       r(path): $teamsRawDataCanonical/_apis/<api>/<cache_key>.<ext>
*
* Stops with the [cso_toolkit.dw_api] envelope (198) when
* $teamsRawDataCanonical is not set.

cap program drop _dw_api_cache_path
program define   _dw_api_cache_path, rclass
    args api key ext
    local root = subinstr(`"$teamsRawDataCanonical"', "\", "/", .)
    if `"`root'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_api] teamsRawDataCanonical global is not set.{p_end}"
        noi di as error "{phang}  Reviewer-mode reads fall back to this canonical root when the sandbox cache is missing.{p_end}"
        noi di as error "{phang}  Fix: set \$teamsRawDataCanonical to the read-only Teams root that holds the deposit's _apis/ folder.{p_end}"
        error 198
    }
    while length(`"`root'"') > 1 & substr(`"`root'"', -1, 1) == "/" {
        local root = substr(`"`root'"', 1, length(`"`root'"') - 1)
    }
    return local path `"`root'/_apis/`api'/`key'.`ext'"'
end
