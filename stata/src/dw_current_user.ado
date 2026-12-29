*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_current_user -- the name the toolkit records for you.
*
*   dw_current_user
*
* Returns r(user). See help dw_current_user, and _dw_current_user for the
* order. R and Python: dw_current_user().

cap program drop dw_current_user
program define   dw_current_user, rclass
    version 16
    syntax
    _dw_current_user me
    if ("$dw_verbose" != "0" | "$dw_debug" == "1") noi di as txt `"{pstd}cso-toolkit records you as: `me'{p_end}"'
    return local user `"`me'"'
end
