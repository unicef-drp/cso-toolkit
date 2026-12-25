*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_toolkit_version -- the cso-toolkit release these commands come from.
*
*   dw_toolkit_version
*
* Stata's dw_toolkit_version() (r/R/dw_io.R, python/src/dw_io.py). The
* release is stamped here by hand, as in R and Python, and
* tools/check_versions.py keeps it equal to r/DESCRIPTION and to
* stata/cso_toolkit.pkg. It is recorded, so a result can be traced to the
* toolkit that made it.
*
* Returns r(version), e.g. "0.15.0".

cap program drop dw_toolkit_version
program define   dw_toolkit_version, rclass
    syntax
    local v "0.19.4"
    if ("$dw_verbose" != "0" | "$dw_debug" == "1") noi di as txt "{pstd}cso-toolkit `v'{p_end}"
    return local version "`v'"
end
