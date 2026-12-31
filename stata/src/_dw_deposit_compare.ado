*! version 1.1 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* Internal (E2): dw_check_deposit, dw_fetch_inputs.
*
* A deposited copy against a file: match, differs, missing. A record
* (.provenance.json) is compared without the mark of a copy to Z:
* (_dw_same_record).
cap program drop _dw_deposit_compare
program define _dw_deposit_compare, rclass
    args copy path size sha
    capture confirm file `"`copy'"'
    if _rc {
        return local status "missing"
        exit
    }
    quietly _dw_files size `"`copy'"'
    if r(size) == `size' {
        quietly _dw_sha256 using `"`copy'"'
        if "`r(sha256)'" == "`sha'" & "`sha'" != "" {
            return local status "match"
            exit
        }
    }
    _dw_same_record `"`copy'"' `"`path'"'
    return local status = cond(r(same), "match", "differs")
end
