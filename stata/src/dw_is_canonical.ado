*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo
*! v1.0: public command; the test dw_save ran since v1.4 as _dwsave_canon

* dw_is_canonical -- is a path in the canonical deposit?
*
*   dw_is_canonical "<path>"
*
* Stata's dw_is_canonical() (r/R/dw_io.R, python/src/dw_io.py). A path is
* canonical when it is a root, or under one, among $teamsWrkDataCanonical,
* $teamsRawDataCanonical, $teamsFolderCanonical and the Z: copy
* ($dwZDrive), or when it is in the OneDrive-synced Teams library
* (.../UNICEF/<team> - Documents/060.DW-MASTER/...). The path and every
* root go through _dw_normpath, so slashes, a trailing slash, "." and
* "..", a relative path or root, and (on Windows) letter case do not
* matter. A root must match whole folder names, so .../wrk-canary is not
* under .../wrk. The path need not exist.
*
* Returns r(canonical) 1/0 and, when 1, r(where) (the deposit or the Z:
* drive) and r(root) (the root as given, or the library's name).

cap program drop dw_is_canonical
program define   dw_is_canonical, rclass
    syntax [anything(name=p everything)]
    local p `p'
    if `"`p'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_is_canonical] No path given.{p_end}"
        noi di as error `"{phang}  Fix: dw_is_canonical "<path>".{p_end}"'
        error 198
    }
    local given `"`p'"'
    local win = "`c(os)'" == "Windows"
    _dw_normpath `"`p'"'
    local p `"`r(path)'"'
    local canonical 0
    local where ""
    local root ""
    if ustrregexm(`"`p'/"', "/UNICEF/[^/]+ - Documents/060\.DW-MASTER/", `win') {
        local canonical 1
        local where "canonical (Teams) deposit"
        local root "OneDrive-synced Teams library"
    }
    else {
        foreach g in teamsWrkDataCanonical teamsRawDataCanonical teamsFolderCanonical dwZDrive {
            local r `"${`g'}"'
            if strtrim(`"`r'"') == "" continue
            _dw_normpath `"`r'"'
            * A drive root (Z:/) already ends in a slash; any other root gets
            * one, so only whole folder names match.
            local stem `"`r(path)'"'
            if substr(`"`stem'"', -1, 1) != "/" local stem `"`stem'/"'
            if strpos(`"`p'/"', `"`stem'"') == 1 {
                local canonical 1
                local where = cond("`g'" == "dwZDrive", "Z: drive", "canonical (Teams) deposit")
                local root `"`r'"'
                continue, break
            }
        }
    }
    if ("$dw_verbose" != "0" | "$dw_debug" == "1") {
        if `canonical' noi di as txt `"{pstd}dw_is_canonical: yes, in the `where' [`root']: `given'{p_end}"'
        else noi di as txt `"{pstd}dw_is_canonical: no: `given'{p_end}"'
    }
    return scalar canonical = `canonical'
    return local where `"`where'"'
    return local root `"`root'"'
end
