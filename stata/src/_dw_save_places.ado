*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_save_places -- a producer's save in a project that sets places.
*
* Internal (from v0.23.0), for dw_save: .dw_save_at(), .dw_record_stands(),
* .dw_record_places() and .dw_save_copies() in R, _save_at() and the others
* in Python.
*
*   _dw_save_places at "<path>" [, original(teams|z) takeover nocompare]
*       where the save goes, and whether it may: compares what this clone
*       last had with the deposit, so that a colleague's file is never
*       replaced without takeover. Nothing is written. r(set) is 0 when the
*       project has no places, or the file is not one of its data files. Else
*       what _dw_where returns, and r(path) (the original), r(deposit) (the
*       shared file it was compared with; nocompare, for the downloads, which
*       compare the content of every place themselves), r(teams_copy) and r(z_copy) (empty:
*       none), r(p_repo), r(p_teams) and r(p_z) (the block places while the
*       copies are being made) and r(overrode) (what a takeover passed).
*   _dw_save_places record "<record>" [, before(<file>) overrode(<words>)]
*       gives the new record LF line ends, since Git keeps it, and puts the
*       earlier one back when it already said the same.
*   _dw_save_places copies "<original>", name() home() root() repo() teams()
*       p_repo() p_teams() p_z() [teams_copy() z_copy()]
*       makes the copies, checks each by SHA-256, finishes the records and
*       sets the base. A failed copy on Teams stops, with the original kept
*       and the base as it was; one on Z: warns.

*   _dw_save_places put "<from>" "<to>" <sha256> <1|0> ["<record>"]
*       one copy, for dw_use; 1 when the record goes with it: <record>, or the
*       one beside the file.
*       r(done): 1, or 0 with everything as it was.
*   _dw_save_places places "<record>", p_repo() p_teams() p_z()
*       the block places of a record, and every other byte as it was.
*   _dw_save_places git "<file>", root()
*       stops when Git would track a file that is saved in the repository.
*   _dw_save_places say "<what>", fn() path() teams() p_teams() p_z()
*       what a download says about its copies: it stops without the one on
*       Teams, and warns when Z: is not connected.

cap program drop _dw_save_places
program define _dw_save_places, rclass
    version 16
    gettoken what 0 : 0
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local ext ".provenance.json"

    if "`what'" == "at" {
        syntax anything(name=path) [, ORIGinal(string) TAKEover NOCOMPare]
        local path `path'
        return scalar set = 0
        if !inlist(`"`original'"', "", "teams", "z") & !("`original'" == "repo" & "`nocompare'" != "") {
            noi di as error "{phang}[cso_toolkit.dw_save] original() must be teams or z.{p_end}"
            noi di as error "{phang}  Fix: leave it out to use the folder's home in cso_project.yml.{p_end}"
            exit 198
        }
        _dw_where `"`path'"', original(`original')
        if !r(set) {
            if "`original'" == "" exit
            noi di as error `"{phang}[cso_toolkit.dw_save] original() is for a file of the raw or the working data, and `path' is neither.{p_end}"'
            noi di as error "{phang}  Fix: drop original(), or save under teamsRawData or teamsWrkData.{p_end}"
            exit 198
        }
        foreach k in name home root repo teams z {
            local `k' `"`r(`k')'"'
        }
        local canon = cond(substr(`"`name'"', 1, 4) == "raw/", `"$teamsRawDataCanonical"', `"$teamsWrkDataCanonical"')
        mata: st_local("teams_here", strofreal(st_local("teams") != "" & direxists(st_local("canon"))))
        mata: st_local("z_here", strofreal(st_local("z") != "" & direxists(st_global("dwZDrive"))))
        local on_z = "`home'" == "z"
        local orig `"``home''"'
        local deposit = cond(`on_z', `"`z'"', `"`teams'"')
        if !`teams_here' | (`on_z' & !`z_here') {
            if `teams_here' _dw_warn SAVE_PLACE_NOT_REACHED, fn(dw_save) path(`"`orig'"') ///
                message(`"Z: cannot be reached, so `name' was not saved."') ///
                why("the original of this file is kept on Z:.") ///
                fix("connect Z:, load the profile again, and save again.")
            else _dw_warn SAVE_PLACE_NOT_REACHED, fn(dw_save) path(`"`orig'"') ///
                message(`"The Teams folder cannot be reached, so `name' was not saved."') ///
                why("nobody can tell whether a colleague has changed the file there, and it would have no copy.") ///
                fix("check that the Teams folder is synchronised on this computer and that the profile points to it, load the profile again, and save again.")
        }
        if "`home'" == "repo" _dwsp_not_in_git `"`repo'"' `"`root'"'
        local do "save"
        if "`nocompare'" == "" {
            _dw_base get, root(`"`root'"') name(`"`name'"')
            local base "`r(key)'"
            local here ""
            if "`home'" == "repo" {
                _dw_base key using `"`repo'"'
                local here "`r(key)'"
            }
            _dw_base key using `"`deposit'"'
            _dw_base decide, base(`base') local(`here') deposit(`r(key)')
            local do "`r(save)'"
        }
        local overrode ""
        if "`do'" != "save" {
            if "`do'" == "stop_unread" local why "the deposit has a file with this name, and it was never read or saved from here."
            if "`do'" == "stop_both" local why "the file here and the deposit's file have both changed since they were last the same."
            if "`do'" == "stop_theirs" local why "the deposit's file has changed since it was last read or saved here."
            capture confirm file `"`deposit'"'
            if _rc & "`do'" == "stop_theirs" local why "somebody has deleted the deposit's file since it was last read or saved here."
            capture confirm file `"`deposit'`ext'"'
            if !_rc {
                quietly _dw_json using `"`deposit'`ext'"', keys(user written_at)
                if r(ok) == 1 & "`r(t1)'" == "string" {
                    local why `"`why' The deposit's file was saved by `r(v1)'`=cond("`r(t2)'" == "string", " at `r(v2)'", "")'."'
                }
            }
            if "`takeover'" == "" _dw_warn FILE_DIFFERS, fn(dw_save) path(`"`deposit'"') ///
                message(`"`name' was not saved: it would replace a file that this copy of the repository has not read."') ///
                why(`"`why'"') ///
                fix("read it first with dw_use, which brings the deposit's file here, and run the step again; or, if you have checked it and mean to replace it, pass -takeover-, which the record keeps.")
            if "`do'" == "stop_unread" local overrode "never_read"
            if "`do'" == "stop_theirs" local overrode "deposit_changed"
            if "`do'" == "stop_both" local overrode "deposit_changed local_changed"
        }
        return scalar set = 1
        foreach k in name home root repo teams z deposit overrode {
            return local `k' `"``k''"'
        }
        return local path `"`orig'"'
        return local teams_copy = cond("`home'" == "teams", "", `"`teams'"')
        return local z_copy = cond(`on_z' | !`z_here', "", `"`z'"')
        return local p_repo = cond("`home'" == "repo", "original", "manifest only")
        return local p_teams = cond("`home'" == "teams", "original", "pending")
        return local p_z = cond(`on_z', "original", cond(`z_here', "pending", cond(`"$dwZDrive"' != "", "not connected", "not used")))
        exit
    }

    if "`what'" == "record" {
        syntax anything(name=rec) [, BEFORE(string) OVERRODE(string)]
        local rec `rec'
        mata: _dwsp_put(st_local("rec"), subinstr(_dwsp_get(st_local("rec")), char(13) + char(10), char(10)))
        if `"`before'"' == "" | "`overrode'" != "" exit
        quietly _dw_json using `"`before'"', keys(sha256 places.repo places.teams places.z)
        if r(ok) != 1 | "`r(t1)'" != "string" exit
        forvalues i = 2/4 {
            local had`i' "`r(v`i')'"
        }
        quietly _dw_json using `"`rec'"', keys(sha256 places.repo places.teams places.z)
        forvalues i = 2/4 {
            if "`had`i''" != "`r(v`i')'" & !(inlist("`r(v`i')'", "pending", "not connected") & "`had`i''" == "copy") exit
        }
        quietly _dw_json using `"`rec'"', sameas(`"`before'"') without(written_at user dw_mode written_with places ///
            collaboration previous_sha256 previous_user previous_written_at git_branch git_commit takeover)
        if r(same) quietly copy `"`before'"' `"`rec'"', replace
        exit
    }

    if "`what'" == "copies" {
        syntax anything(name=orig), NAME(string) HOME(string) ROOT(string) REPO(string) TEAMS(string) ///
            P_repo(string) P_teams(string) P_z(string) [ TEAMS_copy(string) Z_copy(string) ]
        local orig `orig'
        local rec `"`orig'`ext'"'
        local was "`p_z'"
        if "`p_z'" == "not connected" {
            quietly _dw_json using `"`rec'"', keys(places.z)
            if "`r(v1)'" == "copy" local p_z "copy"
        }
        quietly _dw_sha256 using `"`orig'"'
        local sha "`r(sha256)'"
        foreach side in teams z {
            if `"``side'_copy'"' == "" continue
            _dwsp_copy `"`orig'"' `"``side'_copy'"' "`sha'"
            local p_`side' = cond(`done', "copy", "failed")
            if `done' & `verbose' noi di as txt `"{pstd}dw_save: `=cond("`side'" == "teams", "Teams", "Z:")' copy -> ``side'_copy'{p_end}"'
            if `done' continue
            if "`side'" == "teams" {
                _dwsp_finish `"`rec'"' "`p_repo'" "failed" "`p_z'" `"`=cond("`home'" == "repo", "", `"`repo'`ext'"')'"'
                _dw_warn SAVE_COPY_FAILED, fn(dw_save) path(`"`orig'"') ///
                    message(`"`orig' was saved, but its copy on Teams could not be made or is not the same: `teams_copy'."') ///
                    why("colleagues and reviewers read the file there, and would get the earlier one or none.") ///
                    fix("check that the Teams folder can be written to and that the file is not open, then save again with overwrite.")
            }
            _dw_warn SAVE_MIRROR_FAILED, fn(dw_save) path(`"`orig'"') ///
                message(`"The copy on Z: could not be made, or is not the same: `z_copy'. The file itself was saved."') ///
                why("Z: now has an earlier version of the file, or none: the drive is not mapped, or the folder cannot be written to.") ///
                fix("check that Z: can be reached, then save again with overwrite.")
        }
        if "`was'" == "not connected" _dw_warn SAVE_NO_Z_COPY, fn(dw_save) path(`"`orig'"') ///
            message(`"Z: is not connected, so `=substr(`"`orig'"', strrpos(`"`orig'"', "/") + 1, .)' was saved without its copy there."') ///
            why("Z: now has an earlier version of the file, or none, and dw_publish does not accept a file that Z: lacks.") ///
            fix("connect Z: and load the profile again, then save the file again with overwrite (and force in a do-file).")
        _dwsp_finish `"`rec'"' "`p_repo'" "`p_teams'" "`p_z'" ///
            `"`=cond("`home'" == "repo", "", `"`repo'`ext'"')'"' ///
            `"`=cond("`p_teams'" == "copy", `"`teams'`ext'"', "")'"' ///
            `"`=cond("`p_z'" == "copy" & `"`z_copy'"' != "", `"`z_copy'`ext'"', "")'"'
        _dw_base key using `"`orig'"'
        _dw_base set, root(`"`root'"') name(`"`name'"') key(`r(key)')
        exit
    }
    if "`what'" == "put" {
        gettoken from 0 : 0
        gettoken to 0 : 0
        gettoken sha 0 : 0
        gettoken has_rec rec : 0
        _dwsp_copy `"`from'"' `"`to'"' "`sha'" `has_rec' `rec'
        return scalar done = `done'
        exit
    }
    if "`what'" == "places" {
        syntax anything(name=rec), P_repo(string) P_teams(string) P_z(string)
        local rec `rec'
        mata: _dwsp_places(st_local("rec"), st_local("p_repo"), st_local("p_teams"), st_local("p_z"))
        exit
    }
    if "`what'" == "git" {
        syntax anything(name=file), ROOT(string)
        local file `file'
        _dwsp_not_in_git `"`file'"' `"`root'"'
        exit
    }
    if "`what'" == "say" {
        syntax anything(name=thing), FN(string) PATH(string) TEAMS(string) P_teams(string) P_z(string)
        local thing `thing'
        if "`p_teams'" == "failed" _dw_warn SAVE_COPY_FAILED, fn(`fn') path(`"`path'"') ///
            message(`"`thing' was saved, but its copy on Teams could not be made: `teams'."') ///
            why("colleagues and reviewers read the file there, and would get the earlier one or none.") ///
            fix("check that the Teams folder can be written to and that the file is not open, then call again.")
        if "`p_z'" == "not connected" _dw_warn SAVE_NO_Z_COPY, fn(`fn') path(`"`path'"') ///
            message(`"Z: is not connected, so `thing' was saved without its copy there."') ///
            why("Z: now has an earlier version of the file, or none, and dw_publish does not accept a file that Z: lacks.") ///
            fix("connect Z: and load the profile again, then call again; with overwrite, if Z: has an earlier version.")
        exit
    }
    di as error "_dw_save_places: unknown subcommand `what'"
    exit 198
end

* Stop when Git would track a file that a producer saves in the repository.
cap program drop _dwsp_not_in_git
program define _dwsp_not_in_git
    args repo root
    quietly _dw_git tracks using `"`repo'"', root(`"`root'"')
    if r(tracks) _dw_warn SAVE_FILE_IN_GIT, fn(dw_save) path(`"`repo'"') ///
        message(`"Git would track `repo', so it was not saved."') ///
        why("the project keeps this folder's data out of Git; only the record of each file is committed.") ///
        fix("add the folder to .gitignore (templates/gitignore has the lines), and take the file out of Git if it is there already: git rm --cached.")
end

* The copy is made and checked under another name; then the record, then the
* file's own name. If that fails, the record that was there is put back. The
* caller's local done is 1 or 0. has_rec 0: the file has no record.
cap program drop _dwsp_copy
program define _dwsp_copy
    args from to sha has_rec rec
    local ext ".provenance.json"
    if `"`rec'"' == "" local rec `"`from'`ext'"'
    c_local done 0
    local dir = substr(`"`to'"', 1, strrpos(`"`to'"', "/") - 1)
    capture quietly _dw_files mkdir `"`dir'"'
    tempfile before
    capture quietly copy `"`to'`ext'"' `"`before'"', replace
    local had = !_rc
    local wrote 0
    local ok 0
    capture quietly copy `"`from'"' `"`to'.tmp"', replace
    if !_rc {
        capture quietly _dw_sha256 using `"`to'.tmp"'
        if !_rc & "`sha'" != "" & "`r(sha256)'" == "`sha'" {
            local wrote = "`has_rec'" != "0"
            if `wrote' capture quietly copy `"`rec'"' `"`to'`ext'"', replace
            if !_rc {
                capture quietly copy `"`to'.tmp"' `"`to'"', replace
                if !_rc {
                    capture quietly _dw_sha256 using `"`to'"'
                    local ok = !_rc & "`r(sha256)'" == "`sha'"
                }
            }
        }
    }
    capture erase `"`to'.tmp"'
    if !`ok' & `wrote' {
        if `had' capture quietly copy `"`before'"' `"`to'`ext'"', replace
        else capture erase `"`to'`ext'"'
    }
    c_local done `ok'
end

* What became of the copies, in the record and in its copies.
cap program drop _dwsp_finish
program define _dwsp_finish
    args rec p_repo p_teams p_z to1 to2 to3
    mata: _dwsp_places(st_local("rec"), st_local("p_repo"), st_local("p_teams"), st_local("p_z"))
    forvalues i = 1/3 {
        if `"`to`i''"' == "" continue
        local dir = substr(`"`to`i''"', 1, strrpos(`"`to`i''"', "/") - 1)
        capture quietly _dw_files mkdir `"`dir'"'
        capture quietly copy `"`rec'"' `"`to`i''"', replace
        if _rc _dw_warn SAVE_RECORD_INCOMPLETE, fn(dw_save) path(`"`=subinstr(`"`rec'"', ".provenance.json", "", 1)'"') ///
            message(`"The record could not be written: `to`i''. The file itself was saved."') ///
            why("the folder cannot be written to, or the record is open in another program.") ///
            fix("check the folder, then save again with overwrite.")
    }
end

mata:
mata set matastrict on
string scalar _dwsp_get(string scalar f)
{
    real scalar fh
    string scalar s
    string matrix b
    fh = fopen(f, "r")
    s = ""
    while ((b = fread(fh, 65536)) != J(0, 0, "")) s = s + b
    fclose(fh)
    return(s)
}

void _dwsp_put(string scalar f, string scalar s)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, s)
    fclose(fh)
}

// The block places of a record, and every other byte as it was.
void _dwsp_places(string scalar f, string scalar repo, string scalar teams, string scalar z)
{
    string scalar s, q, nl, t
    real scalar p, e
    s = _dwsp_get(f)
    q = char(34)
    nl = char(10)
    p = strpos(s, q + "places" + q + ": {")
    if (p == 0) return
    e = strpos(substr(s, p, .), "}")
    t = substr(s, 1, p - 1) + q + "places" + q + ": {" + nl + "    " + q + "repo" + q + ": " + q + repo + q + "," + nl +
          "    " + q + "teams" + q + ": " + q + teams + q + "," + nl + "    " + q + "z" + q + ": " + q + z + q + nl + "  }" + substr(s, p + e, .)
    if (t != s) _dwsp_put(f, t)
}
end
