*! version 1.1 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_same_record -- do two files with different bytes say the same?
*
*   _dw_same_record "<file>" "<file>"
*
* Internal: .dw_same_record() in R, _same_record() in Python. Two records
* (.provenance.json) do when they differ only by z_copy, the mark of a copy
* that a review adds to Z:, or by places, where the original and the copies
* are: a place that was not connected cannot say so itself. Records that
* differ in anything else, or with neither block and different bytes, are
* different. Two Excel workbooks do when their contents are the same
* (_dw_content_sha256): SharePoint changes the rest on upload (issue 679).
* Returns r(same); 0 for any other kind of file.

cap program drop _dw_same_record
program define _dw_same_record, rclass
    args a b
    return scalar same = 0
    if ustrregexm(`"`a'"', "[.]xls[xm]$", 1) & ustrregexm(`"`b'"', "[.]xls[xm]$", 1) {
        foreach f in a b {
            capture confirm file `"``f''"'
            if _rc exit
            quietly _dw_content_sha256 using `"``f''"'
            local c_`f' "`r(sha256)'"
        }
        return scalar same = "`c_a'" != "" & "`c_a'" == "`c_b'"
        exit
    }
    foreach f in a b {
        if lower(substr(`"``f''"', -16, 16)) != ".provenance.json" exit
        capture confirm file `"``f''"'
        if _rc exit
    }
    _dw_json using `"`a'"', sameas(`"`b'"') without(z_copy places)
    return scalar same = r(same)
end
