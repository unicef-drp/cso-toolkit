*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_where -- where a file's original and its copies are, in a project that sets places.
*
* Internal (from v0.23.0): .dw_where() in R, _where() in Python. A path given
* to dw_save or dw_use is a name: the same file by its path in the
* repository, on Teams or on Z:. The name comes from the *Canonical roots and
* from repo_raw and repo_wrk, never from $teamsWrkData: a conductor may point
* that at a run's own folder.
*
*   _dw_where "<path>" [, original(teams|z) fn(<command>)]
*
* original() is for this call only; a path on Z: means z.
* Returns r(set): 0 when the project has no places, or the file is in none of
* its data folders, and nothing changes for it. Else r(name) (wrk/ed/a.csv),
* r(home) (repo, teams or z), r(root), and the paths r(repo), r(teams) and
* r(z) (empty: not set or not connected).

cap program drop _dw_where
program define _dw_where, rclass
    version 16
    syntax anything(name=path) [, ORIGinal(string) FN(string)]
    local path `path'
    if "`fn'" == "" local fn "dw_save"
    return scalar set = 0
    mata: st_local("file", _dwwh_find(st_global("rootFolder") != "" ? st_global("rootFolder") : c("pwd")))
    local set 0
    if `"`file'"' != "" {
        _dw_homes using `"`file'"'
        local set = r(set)
        local rraw `"`r(repo_raw)'"'
        local rwrk `"`r(repo_wrk)'"'
    }
    if !`set' {
        if "`original'" == "" exit
        noi di as error `"{phang}[cso_toolkit.`fn'] -original(`original')- needs the block -places- in cso_project.yml, and this project has none.{p_end}"'
        noi di as error "{phang}  Fix: add the block (templates/cso_project.yml has an example), or drop -original()-.{p_end}"
        exit 459
    }
    if `"$rootFolder"' == "" {
        noi di as error `"{phang}[cso_toolkit.places] `file' sets -places-, and the global rootFolder is not set.{p_end}"'
        noi di as error "{phang}  Why: files are saved in the repository, and the working folder is no safe guide to where that is.{p_end}"
        noi di as error "{phang}  Fix: run the project's profile first, which sets rootFolder.{p_end}"
        exit 459
    }
    local root = substr(`"`file'"', 1, strlen(`"`file'"') - strlen("/cso_project.yml"))
    local canon_raw `"$teamsRawDataCanonical"'
    local canon_wrk `"$teamsWrkDataCanonical"'
    local kind ""
    local on_z 0
    foreach from in repo canon z {
        local p `"`path'"'
        if "`from'" == "z" {
            if `"$dwZDrive"' == "" | `"$teamsFolderCanonical"' == "" continue
            _dw_swap_root `"`path'"' `"$dwZDrive"' `"$teamsFolderCanonical"'
            local p `"`r(path)'"'
        }
        foreach k in raw wrk {
            local to = cond("`from'" == "repo", `"`root'/`r`k''"', `"`canon_`k''"')
            _dw_swap_root `"`p'"' `"`to'"'
            if `"`r(rel)'"' == "" continue
            local kind "`k'"
            local rel `"`r(rel)'"'
            local on_z = "`from'" == "z"
            continue, break
        }
        if "`kind'" != "" continue, break
    }
    if "`kind'" == "" exit
    local name `"`kind'/`rel'"'
    _dw_homes using `"`file'"', name(`"`name'"')
    local home "`r(home)'"
    if `on_z' local home "z"
    if "`original'" != "" local home "`original'"
    local repo `"`root'/`r`kind''/`rel'"'
    local teams ""
    local z ""
    if `"`canon_`kind''"' != "" {
        _dw_swap_root `"`repo'"' `"`root'/`r`kind''"' `"`canon_`kind''"'
        local teams `"`r(path)'"'
        local za = lower(strtrim("$dw_z_available"))
        if inlist("`za'", "1", "true", "yes", "on", "t") & `"$teamsFolderCanonical"' != "" & `"$dwZDrive"' != "" {
            _dw_swap_root `"`teams'"' `"$teamsFolderCanonical"' `"$dwZDrive"'
            local z `"`r(path)'"'
        }
    }
    return scalar set = 1
    return local z `"`z'"'
    return local teams `"`teams'"'
    return local repo `"`repo'"'
    return local root `"`root'"'
    return local home "`home'"
    return local name `"`name'"'
end

mata:
mata set matastrict on
// The first cso_project.yml from a folder up, no further than the repository's root.
string scalar _dwwh_find(string scalar from)
{
    string scalar d
    real scalar p
    d = subinstr(from, "\", "/")
    while (strlen(d) > 1 & substr(d, -1, 1) == "/") d = substr(d, 1, strlen(d) - 1)
    while (d != "") {
        if (fileexists(d + "/cso_project.yml")) return(d + "/cso_project.yml")
        if (direxists(d + "/.git") | fileexists(d + "/.git")) return("")
        p = strrpos(d, "/")
        if (p <= 1) return("")
        d = substr(d, 1, p - 1)
    }
    return("")
}
end
