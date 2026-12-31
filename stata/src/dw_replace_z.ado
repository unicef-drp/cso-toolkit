*! version 1.0 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_replace_z -- replace an old copy on Z: with the deposit's file (#680).
*
* For a reviewer. The sibling of dw_replace_z() in R (r/R/dw_review.R) and
* Python (python/src/dw_review.py): the same questions in the same order;
* parity case replace_z. See the help file.

cap program drop dw_replace_z
program define dw_replace_z, rclass
    version 16
    syntax anything(name=path id="path") [, NO_record DRYrun VERBOSE NOVERBOSE DEBUG]
    local path `path'
    local verbose = "`noverbose'" == "" & ("$dw_verbose" != "0" | "$dw_debug" == "1" | "`verbose'`debug'" != "")
    local fn "dw_replace_z"
    _dw_mode, fn(`fn')
    local other "this one is a $dw_mode's"
    if "$dw_mode" == "" local other "this session has no dw_mode"
    if "$dw_mode" != "reviewer" _dw_warn WRITE_NOT_ALLOWED, fn(`fn') rc(459) ///
        message(`"Only a reviewer's session does this, and `other'."') ///
        why("a producer's save writes both places, and a publisher writes no data.") ///
        fix("as the producer, save the file again with overwrite; else run this in a reviewer's session.")

    _dw_publish_check places `"`path'"'
    local teams `"`r(teams)'"'
    local z `"`r(z)'"'
    local z_state "`r(z_state)'"
    local deposit = r(deposit)
    if `"`teams'"' == "" _dwrz_plain `"`path' has no place in the deposit."' "the copy on Z: is replaced with the deposit's file." ///
        "give a file of the raw or the working data, by its path in the sandbox, on Teams or on Z:."
    if "`z_state'" == "none" _dwrz_plain "The profile names no Z:." "there is no copy to replace." "set \$dwZDrive in the profile, and load it again."
    mata: st_local("folder", strofreal(direxists(st_local("teams")) | direxists(st_local("path"))))
    if `folder' _dwrz_plain `"`path' is a folder."' "a copy on Z: is replaced for one file at a time, so that each is looked at." "name the file."
    if !`deposit' | "`z_state'" != "here" | `"`z'"' == "" {
        local what = cond(`deposit', "Z:", "The Teams folder")
        local fix = cond(`deposit', "connect Z:", "check that the Teams folder is synchronised on this computer")
        _dw_warn SAVE_PLACE_NOT_REACHED, fn(`fn') path(`"`path'"') ///
            message("`what' cannot be reached, so nothing was replaced.") ///
            why("the file on Teams and the copy on Z: are compared first.") ///
            fix("`fix', and load the profile again.")
    }
    _dw_swap_root `"`teams'"' `"$teamsFolderCanonical"'
    local name `"`r(rel)'"'
    local ext ".provenance.json"
    foreach s in teams z {
        mata: st_local("`s'_file", strofreal(fileexists(st_local("`s'"))))
        mata: st_local("`s'_side", strofreal(fileexists(st_local("`s'") + st_local("ext"))))
    }
    if !`teams_file' _dw_warn FILE_NOT_FOUND, fn(`fn') rc(601) path(`"`path'"') ///
        message(`"The deposit does not have `name'. Looked in: `teams'."') ///
        fix("check the name, and that the Teams folder is synchronised on this computer.")
    * What Z: lacks is added, not replaced.
    local adds "read the file with dw_use, fillz(all), which adds it to Z: with its record."
    if !`z_file' & `z_side' _dwrz_lacks `"`path'"' `"`z'"' `"has a record of `name' but not the file"' ///
        "ask the producer to save the file again with overwrite, which writes both places."
    if !`z_file' _dwrz_lacks `"`path'"' `"`z'"' `"does not have `name'"' "`adds'"

    foreach s in teams z {
        quietly _dw_sha256 using `"``s''"'
        local `s'_sha = lower("`r(sha256)'")
        _dwrz_record `s' `"``s''"' "``s'_sha'"
    }
    return local file `"`name'"'
    return local deposit_at "`teams_at'"
    local same = "`teams_sha'" == "`z_sha'"
    if !`same' {
        _dw_same_record `"`teams'"' `"`z'"'
        local same = r(same)
    }
    if `same' & `teams_side' & !`z_side' _dwrz_lacks `"`path'"' `"`z'"' `"has the same `name' and lacks only its record"' "`adds'"
    if `same' & `teams_side' == `z_side' {
        local also = !`teams_side'
        if !`also' {
            quietly _dw_sha256 using `"`teams'`ext'"'
            local one "`r(sha256)'"
            quietly _dw_sha256 using `"`z'`ext'"'
            local also = "`one'" == "`r(sha256)'"
        }
        if !`also' {
            capture _dw_same_record `"`teams'`ext'"' `"`z'`ext'"'
            if !_rc local also = r(same)
        }
        if `also' {
            if `verbose' noi di as txt `"{pstd}`fn': Z: already has the deposit's `name' and its record.{p_end}"'
            return local status "same"
            exit
        }
    }

    * The deposit's file: the producer's, the one its record describes, dated.
    local ask "ask the producer to save the file again with overwrite, which writes both places."
    if !`teams_rec' _dwrz_no `"`name'"' `"`z'"' "the deposit has no record of who saved the file there" ///
        "without the producer's record nothing says that the deposit's file is the right one." "`ask'"
    if "`teams_home'" == "" {
        _dw_where `"`teams'"', fn(`fn')
        if r(set) local teams_home "`r(home)'"
    }
    if "`teams_home'" == "z" _dwrz_no `"`name'"' `"`z'"' "the project keeps the original of this file on Z:" ///
        "the deposit has the copy, so the file on Z: is the one that counts." "`ask'"
    if !`teams_fits' _dwrz_no `"`name'"' `"`z'"' "the deposit's file is not the one its record describes" ///
        "somebody changed it after it was saved, or it was saved without a checksum." "`ask'"
    _dw_iso_ms "`teams_at'"
    local t = r(ms)
    if missing(`t') _dwrz_no `"`name'"' `"`z'"' "the deposit's record does not say when the file was saved" ///
        "nothing shows that the deposit's file is the newer one." "`ask'"

    * How old the copy on Z: is.
    local at = cond(`z_fits', "`z_at'", "")
    local reason "older than the deposit's file"
    _dw_iso_ms "`at'"
    if missing(r(ms)) {
        local at = cond("`z_mark_sha'" == "`z_sha'", "`z_mark_at'", "")
        local reason "a reviewer's copy, older than the deposit's file"
        _dw_iso_ms "`at'"
    }
    if missing(r(ms)) {
        local at ""
        local reason "no record to compare with; the reviewer compared the files"
        if "`no_record'" == "" {
            foreach s in teams z {
                quietly _dw_files size `"``s''"'
                local says = strofreal(r(size), "%20.0f") + " bytes"
                quietly _dw_files mtime `"``s''"'
                if "`r(mtime)'" != "" local says "`says', changed `r(mtime)'"
                local `s'_says "`says', SHA-256 ``s'_sha'"
            }
            _dw_warn REVIEW_Z_NO_DATE, fn(`fn') path(`"`z'"') ///
                message(`"The copy of `name' on Z: has no record that says how old it is, so it was not replaced. Teams: `teams_says', saved `teams_at'. Z: `z_says'."') ///
                why("the copy on Z: may be the newer one, and copying can change the time of a file.") ///
                fix("compare the two files; if the deposit has the right one, call again with the option no_record.")
        }
    }
    else if `t' <= r(ms) _dwrz_no `"`name'"' `"`z'"' "it is not older than the deposit's file (Z: `at', Teams `teams_at')" ///
        "only an old copy is replaced; the deposit may be the one that is behind." ///
        "ask the producer which one is right; saving the file again with overwrite writes both places."

    return local status "replaced"
    return local reason "`reason'"
    return local z_at "`at'"
    if "`dryrun'" != "" {
        if `verbose' noi di as txt `"{pstd}`fn': the copy of `name' on Z: would be replaced (`reason'). Nothing was written (dryrun).{p_end}"'
        exit
    }
    local why ""
    quietly _dw_download keep `"`z'"' "`z_sha'"
    local kept_as `"`r(kept_as)'"'
    if `"`r(kept)'"' == "" {
        local why `"`r(why)'"'
        if c(stata_version) < 17 local why "the earlier file could not be kept, which needs Stata 17 or later"
    }
    else {
        tempfile new
        _dw_z_check mark `"`teams'`ext'"' `"`new'"', fn(`fn') file(`"`name'"') sha(`teams_sha') reason("`reason'") ///
            review("not reproduced") was(`z_sha') wasat(`at') kept(`"`kept_as'"')
        if !r(ok) local why "the deposit's record of the file could not be read"
        else {
            _dw_save_places put `"`teams'"' `"`z'"' "`teams_sha'" 1 `"`new'"'
            if !r(done) local why "the copy could not be made"
        }
    }
    if `"`why'"' != "" _dwrz_no `"`name'"' `"`z'"' `"`why'"' "Z: is as it was; a copy that was kept stays in _superseded." ///
        "check that Z: can be written to and that no program has the file open, then call again."
    _dw_warn REVIEW_Z_REPLACED, fn(`fn') path(`"`z'"') ///
        message(`"The copy of `name' on Z: was replaced with the deposit's file and record."') ///
        why("`reason'.") ///
        fix(`"nothing; the old copy is kept as `kept_as', and the record on Z: says who replaced it."')
    return local kept_as `"`kept_as'"'
end

* What the record of a file says, into the caller's locals <s>_rec (0 or 1: a
* record that a person or a save made), <s>_at (its time), <s>_fits (whether
* it describes the file), <s>_home (where it says the original is), and
* <s>_mark_at and <s>_mark_sha of a reviewer's copy.
cap program drop _dwrz_record
program define _dwrz_record
    version 16
    args s file sha
    local side `"`file'.provenance.json"'
    foreach k in at home mark_at mark_sha {
        c_local `s'_`k' ""
    }
    c_local `s'_rec 0
    c_local `s'_fits 0
    capture quietly _dw_json using `"`side'"', keys(z_copy.copied_at z_copy.sha256) any
    if _rc exit
    if "`r(t1)'" == "string" c_local `s'_mark_at `"`r(v1)'"'
    if "`r(t2)'" == "string" c_local `s'_mark_sha = lower(`"`r(v2)'"')
    quietly _dw_json using `"`side'"', keys(metadata.fetched_at written_at places.repo places.teams places.z)
    if r(ok) != 1 | "`r(top)'" != "object" | r(nvalues) == 0 exit
    c_local `s'_rec 1
    local at ""
    if "`r(t2)'" == "string" local at `"`r(v2)'"'
    if "`r(t1)'" == "string" & `"`r(v1)'"' != "" local at `"`r(v1)'"'
    c_local `s'_at `"`at'"'
    local home ""
    local i 2
    foreach k in repo teams z {
        local ++i
        if "`r(v`i')'" == "original" local home "`home'`k'"
    }
    c_local `s'_home "`home'"
    _dw_fits_record `"`file'"', sha(`sha') record(`"`side'"')
    c_local `s'_fits = inlist("`r(fits)'", "yes", "same content")
end

* A stop without a code: what, why, fix.
cap program drop _dwrz_plain
program define _dwrz_plain
    version 16
    args what why fix
    noi di as error `"{phang}[cso_toolkit.dw_replace_z] `what'{p_end}"'
    noi di as error `"{phang}  Why: `why'{p_end}"'
    noi di as error `"{phang}  Fix: `fix'{p_end}"'
    exit 459
end

cap program drop _dwrz_lacks
program define _dwrz_lacks
    version 16
    args path z what fix
    _dw_warn FILE_NOT_FOUND, fn(dw_replace_z) rc(601) path(`"`path'"') ///
        message(`"Z: `what', so there is no old copy to replace. Looked in: `z'."') fix("`fix'")
end

cap program drop _dwrz_no
program define _dwrz_no
    version 16
    args name z what why fix
    _dw_warn REVIEW_Z_NOT_REPLACED, fn(dw_replace_z) path(`"`z'"') ///
        message(`"The copy of `name' on Z: was not replaced: `what'."') why("`why'") fix("`fix'")
end
