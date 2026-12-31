*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_use_places -- which file a producer's read takes in a project that sets places.
*
* Internal (from v0.23.0), for dw_use: .dw_use_at() in R, _use_at() in Python.
* The deposit's file, when it changed since this clone last read or saved it,
* is brought into the repository first, and the one it replaces is kept in
* _superseded. Parity case places_use.
*
*   _dw_use_places "<path>"
*       r(set) is 0 when the read goes on as without places: another mode, no
*       places, or not one of the data files. Else r(path) (the file to read),
*       r(resolution) (repository, teams_canonical or z_mirror), r(shared) (the
*       deposit's file, when it is the same; empty otherwise) and r(warned) (1:
*       it said already that the file is not the recorded one).
*
* The caller leaves this out for nofallback_canonical and for the toolkit's own
* reads (the reference of a comparison), which take the path as given.

cap program drop _dw_use_places
program define _dw_use_places, rclass
    version 16
    syntax anything(name=path id="path")
    local path `path'
    local ext ".provenance.json"
    return scalar set = 0
    return scalar warned = 0
    if "$dw_mode" != "producer" exit
    _dw_where `"`path'"', fn(dw_use)
    if !r(set) exit
    foreach k in name home root repo teams z {
        local `k' `"`r(`k')'"'
    }
    * The file's own record says where its original is; else its folder does.
    capture quietly _dw_json using `"`repo'`ext'"', keys(places.repo places.teams places.z)
    if !_rc {
        if r(ok) == 1 {
            local own ""
            local i 0
            foreach k in repo teams z {
                local ++i
                if "`r(v`i')'" == "original" local own "`own' `k'"
            }
            if `: word count `own'' == 1 local home = strtrim("`own'")
        }
    }
    local canon = cond(substr(`"`name'"', 1, 4) == "raw/", `"$teamsRawDataCanonical"', `"$teamsWrkDataCanonical"')
    mata: st_local("on_teams", strofreal(st_local("teams") != "" & direxists(st_local("canon"))))
    mata: st_local("on_z", strofreal(st_local("z") != "" & direxists(st_global("dwZDrive"))))
    foreach k in repo teams z {
        local has_`k' 0
        if `"``k''"' != "" mata: st_local("has_`k'", strofreal(fileexists(st_local("`k'"))))
    }
    local file = substr(`"`name'"', strrpos(`"`name'"', "/") + 1, .)
    _dw_base get, root(`"`root'"') name(`"`name'"')
    local base "`r(key)'"
    return scalar set = 1

    if "`home'" != "repo" {
        if `on_`home'' {
            if !`has_`home'' _dwup_not_found `"`path'"' `"`name'"' `"`teams'"' `"`z'"' `on_teams' 1
            _dw_base key using `"``home''"', once
            if "`r(key)'" != "`base'" _dw_base set, root(`"`root'"') name(`"`name'"') key(`r(key)')
            return local path `"``home''"'
            return local resolution = cond("`home'" == "teams", "teams_canonical", "z_mirror")
            if "`home'" == "teams" return local shared `"`teams'"'
            exit
        }
        * The other shared place, whose copy nothing here can compare.
        if "`home'" == "z" & `on_teams' & `has_teams' {
            _dw_warn USE_LOCAL_COPY, fn(dw_use) path(`"`teams'"') ///
                message(`"Z: is not connected, and the original of `file' is kept there: its copy on Teams was read."') ///
                why("nothing here can tell whether the original has changed since the copy was made.") ///
                fix("connect Z:, load the profile again, and read the file again.")
            return local path `"`teams'"'
            return local resolution "teams_canonical"
            exit
        }
        if "`home'" == "teams" & `on_z' & `has_z' {
            _dw_warn USE_Z_COPY, fn(dw_use) path(`"`z'"') ///
                message(`"The deposit does not have `file', or cannot be reached: its copy on Z: was read, `z'."') ///
                why("the two shared stores should hold the same file, and only one has it.") ///
                fix("check that Teams is in sync; if the file is not in the deposit, ask the producer to save it again.")
            return local path `"`z'"'
            return local resolution "z_mirror"
            exit
        }
        _dwup_not_found `"`path'"' `"`name'"' `"`teams'"' `"`z'"' `on_teams' `=("`home'" != "z") | `on_z''
    }

    local theirs ""
    if `on_teams' {
        _dw_base key using `"`teams'"', once
        local theirs "`r(key)'"
    }
    _dw_base key using `"`repo'"', once
    _dw_base decide, base(`base') local(`r(key)') deposit(`theirs') `=cond(`on_teams', "", "cutoff")'
    local do "`r(read)'"
    if "`do'" == "none" & `on_z' & `has_z' {
        _dw_warn USE_Z_COPY, fn(dw_use) path(`"`z'"') ///
            message(`"Neither the repository nor the deposit has `file': its copy on Z: was read, `z'."') ///
            why("the two shared stores should hold the same file, and only one has it.") ///
            fix("check that Teams is in sync; if the file is not in the deposit, save it again.")
        return local path `"`z'"'
        return local resolution "z_mirror"
        exit
    }
    if "`do'" == "none" _dwup_not_found `"`path'"' `"`name'"' `"`repo'"' `"`teams'"' `on_teams' 1
    return local path `"`repo'"'
    return local resolution "repository"
    if "`do'" == "local" {
        if "`theirs'" != "`base'" _dw_base set, root(`"`root'"') name(`"`name'"') key(`theirs')
        return local shared `"`teams'"'
        exit
    }
    if "`do'" == "local_warn" {
        local why "it was never saved with dw_save, so nobody else has it."
        if "`base'" != "" local why "somebody has deleted the deposit's file since it was last read or saved here."
        if !`on_teams' _dw_warn USE_LOCAL_COPY, fn(dw_use) path(`"`repo'"') ///
            message(`"The Teams folder cannot be reached: the copy of `file' in the repository was read."') ///
            why("nobody can tell whether a colleague has changed the file there.") ///
            fix("check that the Teams folder is synchronised on this computer, and read the file again.")
        else if "`theirs'" == "" _dw_warn USE_LOCAL_COPY, fn(dw_use) path(`"`repo'"') ///
            message(`"The deposit does not have `file': the file in the repository was read."') ///
            why("`why'") ///
            fix("save it with dw_save, if others need it.")
        else {
            _dw_warn USE_LOCAL_CHANGED, fn(dw_use) path(`"`repo'"') ///
                message(`"`file' was changed in the repository since it was last read or saved: the changed file was read, and the deposit has the earlier one."') ///
                why("a program other than dw_save wrote it, so colleagues and reviewers do not have what this result is made from.") ///
                fix(`"save it with dw_save; or, to read the deposit's file, delete the one here (`repo') and read again."')
            return scalar warned = 1
        }
        exit
    }
    local who ""
    capture quietly _dw_json using `"`teams'`ext'"', keys(user written_at)
    if !_rc {
        if r(ok) == 1 & "`r(t1)'" == "string" ///
            local who `" The deposit's file was saved by `r(v1)'`=cond("`r(t2)'" == "string", " at `r(v2)'", "")'."'
    }
    if inlist("`do'", "stop_unread", "stop_both") {
        local why = cond("`do'" == "stop_both", "both have changed since they were last the same", "the deposit's file was never read or saved from here")
        _dw_warn FILE_DIFFERS, fn(dw_use) path(`"`repo'"') ///
            message(`"`name' was not read: the file in the repository and the deposit's file are different, and nothing says which one is right."') ///
            why(`"`why'.`who'"') ///
            fix(`"to read the deposit's file, rename or delete the one here (`repo') and read again; to keep the one here, save it with dw_save and the option takeover, which the record keeps."')
    }

    * copy, copy_keep
    quietly _dw_git tracks using `"`repo'"', root(`"`root'"')
    if r(tracks) _dw_warn SAVE_FILE_IN_GIT, fn(dw_use) path(`"`repo'"') ///
        message(`"Git would track `repo', so the deposit's file was not copied there and not read."') ///
        why("the project keeps this folder's data out of Git; only the record of each file is committed.") ///
        fix("add the folder to .gitignore (templates/gitignore has the lines), and take the file out of Git if it is there already: git rm --cached.")
    local kept ""
    if "`do'" == "copy_keep" {
        quietly _dw_sha256 using `"`repo'"'
        quietly _dw_download keep `"`repo'"' `"`=lower("`r(sha256)'")'"'
        local kept `"`r(kept)'"'
        if `"`kept'"' == "" {
            local why `"`r(why)'"'
            if c(stata_version) < 17 local why "the earlier file could not be kept, which needs Stata 17 or later"
            _dwup_failed `"`repo'"' `"`file'"' `"`why'"'
        }
    }
    mata: st_local("has_rec", strofreal(fileexists(st_local("teams") + st_local("ext"))))
    quietly _dw_sha256 using `"`teams'"'
    _dw_save_places put `"`teams'"' `"`repo'"' "`=lower("`r(sha256)'")'" `has_rec'
    if !r(done) _dwup_failed `"`repo'"' `"`file'"' "the copy could not be made, or is not the same"
    if !`has_rec' capture erase `"`repo'`ext'"'
    _dw_base key using `"`repo'"'
    _dw_base set, root(`"`root'"') name(`"`name'"') key(`r(key)')
    if "`base'" != "" & "`base'" != "`theirs'" {
        local why = cond(`"`kept'"' == "", "the file was no longer in the repository.", `"the earlier one is kept: `kept'"')
        _dw_warn USE_COPY_UPDATED, fn(dw_use) path(`"`repo'"') ///
            message(`"The deposit has a newer `file' than the one last read or saved here: it was copied into the repository and read.`who'"') ///
            why(`"`why'"') ///
            fix("nothing, if the new file is what you mean to use; results made from the earlier one may change.")
    }
    else if "$dw_verbose" != "0" | "$dw_debug" == "1" noi di as txt `"{pstd}dw_use: copied from Teams -> `repo'{p_end}"'
    return local shared `"`teams'"'
end

cap program drop _dwup_not_found
program define _dwup_not_found
    args path name look1 look2 teams_ok z_ok
    local looked `"`look1'"'
    if `"`look2'"' != "" local looked `"`looked'`=cond(`"`looked'"' == "", "", "; ")'`look2'"'
    local more = cond(!`teams_ok', ", and that the Teams folder is synchronised on this computer", cond(!`z_ok', ", and that Z: is connected", ""))
    _dw_warn FILE_NOT_FOUND, fn(dw_use) rc(601) path(`"`path'"') ///
        message(`"`name' was not found. Looked in: `looked'."') ///
        fix("check the name`more'; if a colleague makes the file, ask for it to be saved again.")
end

cap program drop _dwup_failed
program define _dwup_failed
    args repo file why
    _dw_warn COPY_DAMAGED, fn(dw_use) path(`"`repo'"') ///
        message(`"The deposit's `file' could not be brought into the repository: `why'."') ///
        why("a read never uses a copy that is not the same as the deposit's file, and never drops the file it replaces.") ///
        fix(`"check the space on the disk, and that `repo' is not open in another program, then read again."')
end
