*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_places -- where a file's copies are in the shared stores.
*
*   _dw_places "<path>"
*
* Internal: .dw_remote_mirrors() in R, _dw_remote_mirrors() in Python.
* r(teams) is the file's place in the deposit: the same path from
* $teamsWrkDataCanonical or $teamsRawDataCanonical as the file has from
* $teamsWrkData or $teamsRawData. It is empty when the file is in the
* deposit already, or under neither root. r(z) is the place on Z: of the
* deposit's file, empty when $dw_z_available is not set. The files do not
* have to exist.

cap program drop _dw_places
program define _dw_places, rclass
    args path
    local teams ""
    local z ""
    quietly dw_is_canonical `"`path'"'
    local deposited ""
    if r(canonical) local deposited `"`path'"'
    else {
        foreach k in Wrk Raw {
            if `"`teams'"' != "" continue
            _dw_swap_root `"`path'"' `"${teams`k'Data}"' `"${teams`k'DataCanonical}"'
            if !r(same_root) local teams `"`r(path)'"'
        }
        local deposited `"`teams'"'
    }
    local za = lower(strtrim("$dw_z_available"))
    if `"`deposited'"' != "" & inlist("`za'", "1", "true", "yes", "on", "t") {
        _dw_swap_root `"`deposited'"' `"$teamsFolderCanonical"' `"$dwZDrive"'
        if `"`r(rel)'"' != "" local z `"`r(path)'"'
    }
    return local teams `"`teams'"'
    return local z `"`z'"'
end
