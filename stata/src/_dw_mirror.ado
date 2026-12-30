*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_mirror -- copy a producer's file and its record to the deposit and to Z:.
*
*   _dw_mirror "<file>" [allowed]
*
* Internal: what R's and Python's dw_save do after a producer's write. The
* places are those of _dw_places: the deposit, when the file is in the
* sandbox, and Z:, when $dw_z_available is set. A copy that is there is
* replaced: the caller decides before if it may be. Outside producer mode
* nothing is copied, so a reviewer's file never reaches the shared stores,
* unless the word allowed says that the file was written into the deposit
* with -allow_canonical_write-.
* A copy that fails warns (SAVE_MIRROR_FAILED) and stops nothing. Returns
* r(teams) and r(z), the copies made.

cap program drop _dw_mirror
program define _dw_mirror, rclass
    args file allowed
    if "$dw_mode" != "producer" & "`allowed'" != "allowed" exit
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    _dw_places `"`file'"'
    local teams `"`r(teams)'"'
    local z `"`r(z)'"'
    foreach side in teams z {
        if `"``side''"' == "" continue
        local label = cond("`side'" == "teams", "Teams", "Z:")
        local store = cond("`side'" == "teams", "the deposit", "Z:")
        local dir = substr(`"``side''"', 1, strrpos(`"``side''"', "/") - 1)
        capture quietly _dw_files mkdir `"`dir'"'
        local rc 0
        foreach x in "" ".provenance.json" {
            if `rc' continue
            capture confirm file `"`file'`x'"'
            if _rc continue
            capture copy `"`file'`x'"' `"``side''`x'"', replace
            local rc = _rc
            if `rc' _dw_warn SAVE_MIRROR_FAILED, fn(dw_save) path(`"`file'"') ///
                message(`"`label' mirror FAILED for: ``side''`x'. The file itself was written."') ///
                why("`store' now has an earlier version of the file, or none: the folder cannot be written to`=cond("`side'" == "teams", ", or Teams is not in sync", ", or the drive is not mapped")'.") ///
                fix("check that `=cond("`side'" == "teams", "the Teams folder", "Z:")' can be reached, then save again with overwrite.")
        }
        if `rc' continue
        if `verbose' noi di as txt `"{pstd}dw_save: `label' mirror -> ``side''{p_end}"'
        return local `side' `"``side''"'
    }
end
