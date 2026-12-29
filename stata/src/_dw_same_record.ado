*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_same_record -- do two records say the same, apart from the mark of a
* copy to Z:?
*
*   _dw_same_record "<file>" "<file>"
*
* Internal: .dw_same_record() in R, _same_record() in Python. A copy that a
* review adds to Z: has one more block in its record (.provenance.json),
* z_copy, that says who copied it and why. The two records are still the
* same record. Only that block is left out: records that differ in anything
* else, or with no such block and different bytes, are different.
* Returns r(same); 0 for files that are not records.

cap program drop _dw_same_record
program define _dw_same_record, rclass
    args a b
    return scalar same = 0
    foreach f in a b {
        if lower(substr(`"``f''"', -16, 16)) != ".provenance.json" exit
        capture confirm file `"``f''"'
        if _rc exit
    }
    _dw_json using `"`a'"', sameas(`"`b'"') without(z_copy)
    return scalar same = r(same)
end
