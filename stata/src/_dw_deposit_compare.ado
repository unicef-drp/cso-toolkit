*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* Internal (E2): dw_check_deposit, dw_fetch_inputs.
*
* A deposited copy against a local file: match, differs, missing.
cap program drop _dw_deposit_compare
program define _dw_deposit_compare, rclass
    args copy size sha
    capture confirm file `"`copy'"'
    if _rc {
        return local status "missing"
        exit
    }
    quietly _dw_files size `"`copy'"'
    if r(size) != `size' {
        return local status "differs"
        exit
    }
    quietly _dw_sha256 using `"`copy'"'
    return local status = cond("`r(sha256)'" == "`sha'", "match", "differs")
end
