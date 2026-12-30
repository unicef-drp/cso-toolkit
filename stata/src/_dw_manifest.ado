*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_manifest -- the records of the data files that the repository keeps.
*
* Internal (from v0.23.0), for a project that sets places:
* .dw_manifests_changed(), .dw_manifest_state() and .dw_manifest_look() in R,
* _changed(), _manifest_state() and _manifest_look() in Python.
*
*   _dw_manifest changed, fn(<command>)
*       the records that are new or changed and that Git would take: r(root),
*       r(branch), r(n) and, for each, r(file#) (from the root), r(name#) (its
*       project name) and r(ready#) (0: its copies are not finished).
*   _dw_manifest waiting
*       r(text): a sentence on how many wait for a commit, or nothing.
*   _dw_manifest state "<path>" [, nogit]
*       what this branch's manifest says of a file of the deposit. r(status)
*       is empty in a project without places, or for a file of none of its
*       data folders; else same, differs, missing, not committed, or kept out
*       of Git, when .gitignore leaves it out and the repository does not have
*       it. Also r(name), r(branch) and r(commit). nogit does not ask git.
*   _dw_manifest look "<path>", fn(<command>)
*       in a reviewer's or a publisher's session, warns when the deposit has
*       another version than this branch's manifest.
*   _dw_manifest same "<record>" "<record>"
*       r(same): whether two records say the same apart from places, path and
*       z_copy.

cap program drop _dw_manifest
program define _dw_manifest, rclass
    version 16
    gettoken what 0 : 0, parse(" ,")
    local ext ".provenance.json"

    if "`what'" == "same" {
        gettoken a 0 : 0
        gettoken b 0 : 0
        return scalar same = 0
        capture confirm file `"`a'"'
        if _rc exit
        capture confirm file `"`b'"'
        if _rc exit
        quietly _dw_json using `"`a'"', sameas(`"`b'"') without(places path z_copy) any
        return scalar same = r(same) == 1
        exit
    }

    if "`what'" == "look" {
        syntax anything(name=path), FN(string)
        local path `path'
        if !inlist("$dw_mode", "reviewer", "publisher") | `"`path'"' == "" exit
        _dw_manifest state `"`path'"', nogit
        if "`r(status)'" != "differs" exit
        _dw_warn REVIEW_MANIFEST_DIFFERS, fn(`fn') path(`"`path'"') ///
            message(`"The deposit has another version of `r(name)' than the manifest of this branch describes."') ///
            why("the branch is older or newer than the deposit, or the producer has not committed the manifest.") ///
            fix("pull the branch; if it is up to date, ask the producer to run dw_commit_manifests and push.")
        exit
    }

    if "`what'" == "state" {
        syntax anything(name=path) [, NOGIT]
        local path `path'
        if strtrim(`"$rootFolder"') == "" exit
        _dw_where `"`path'"', fn(dw_publish)
        if !r(set) exit
        foreach k in name root repo teams z {
            local `k' `"`r(`k')'"'
        }
        local mine `"`repo'`ext'"'
        local ours 0
        if "`nogit'" == "" {
            quietly _dw_git info using `"`root'/cso_project.yml"'
            return local branch `"`r(branch)'"'
            return local commit "`r(commit)'"
            quietly _dw_git tracks using `"`mine'"', root(`"`root'"')
            local ours = r(tracks)
        }
        return local name `"`name'"'
        capture confirm file `"`mine'"'
        if _rc {
            return local status = cond("`nogit'" == "" & !`ours', "kept out of Git", "missing")
            exit
        }
        local shared `"`teams'"'
        mata: st_local("on_teams", strofreal(st_local("teams") != "" & fileexists(st_local("teams"))))
        if !`on_teams' & `"`z'"' != "" local shared `"`z'"'
        _dw_manifest same `"`mine'"' `"`shared'`ext'"'
        if !r(same) {
            return local status "differs"
            exit
        }
        if "`nogit'" != "" {
            return local status "same"
            exit
        }
        if !`ours' {
            return local status "kept out of Git"
            exit
        }
        quietly _dw_git settled using `"`mine'"', sidecar(`"`mine'"')
        return local status = cond(r(settled) == 1, "same", "not committed")
        exit
    }

    if "`what'" == "waiting" {
        if "$dw_mode" != "producer" exit
        capture quietly _dw_manifest changed, fn(dw_run)
        if _rc exit
        if r(n) == 0 exit
        return local text "`r(n)' manifest(s) of data files are not committed: dw_commit_manifests commits them, and nothing else."
        exit
    }

    if "`what'" == "changed" {
        syntax, FN(string)
        mata: _dwmf_find(st_global("rootFolder") != "" ? st_global("rootFolder") : c("pwd"))
        local set 0
        if `"`file'"' != "" {
            _dw_homes using `"`file'"'
            local set = r(set)
            local rraw `"`r(repo_raw)'"'
            local rwrk `"`r(repo_wrk)'"'
        }
        if !`set' {
            noi di as error "{phang}[cso_toolkit.`fn'] This project does not set -places-.{p_end}"
            noi di as error "{phang}  Why: the block -places- in cso_project.yml says where the original of each data file is kept, and this is for those files.{p_end}"
            noi di as error "{phang}  Fix: templates/cso_project.yml has an example of the block.{p_end}"
            exit 459
        }
        local root = substr(`"`file'"', 1, strrpos(`"`file'"', "/") - 1)
        return local root `"`root'"'
        return scalar n = 0
        quietly _dw_git info using `"`file'"'
        return local branch `"`r(branch)'"'
        local here ""
        foreach k in rraw rwrk {
            mata: st_local("there", strofreal(direxists(st_local("root") + "/" + st_local("`k'"))))
            if `there' local here `"`here' "``k''""'
        }
        if `"`here'"' == "" exit
        local g `"git -C "`root'" -c core.quotePath=false"'
        mata: _dwmf_L = J(0, 1, "")
        quietly _dw_shell, cmd(`g' ls-files -m -o --exclude-standard -- `here')
        if r(ok) != 1 {
            local said `"`macval(r(out1))'"'
            _dw_warn MANIFEST_NOT_COMMITTED, fn(`fn') rc(459) ///
                message(`"Nothing was committed: git does not answer in `root': `said'"') ///
                why("the records are kept in the project's Git repository.") ///
                fix("check that git is installed and that the folder is a repository.")
        }
        mata: _dwmf_L = _dwmf_lines()
        quietly _dw_shell, cmd(`g' diff --cached --name-only --relative --diff-filter=AMR -- `here')
        if r(ok) == 1 mata: _dwmf_L = _dwmf_L \ _dwmf_lines()
        mata: _dwmf_pick(_dwmf_L)
        mata: mata drop _dwmf_L
        forvalues i = 1/`n' {
            capture quietly _dw_json using `"`root'/`f`i''"', keys(places.teams) any
            local ready = !_rc
            if `ready' local ready = r(ok) == 1 & !inlist("`r(v1)'", "pending", "failed")
            return scalar ready`i' = `ready'
            return local name`i' `"`n`i''"'
            return local file`i' `"`f`i''"'
        }
        return scalar n = `n'
        exit
    }
    di as error "_dw_manifest: unknown subcommand `what'"
    exit 198
end

capture mata: mata drop _dwmf_find()
capture mata: mata drop _dwmf_lines()
capture mata: mata drop _dwmf_pick()
mata:
/* The project file from a folder up, into the caller's local file. */
void _dwmf_find(string scalar start)
{
    string scalar d, up
    d = subinstr(start, "\", "/", .)
    while (strlen(d) > 1 & substr(d, -1, 1) == "/") d = substr(d, 1, strlen(d) - 1)
    st_local("file", "")
    while (1) {
        if (fileexists(d + "/cso_project.yml")) {
            st_local("file", d + "/cso_project.yml")
            return
        }
        if (!strrpos(d, "/")) return
        up = substr(d, 1, strrpos(d, "/") - 1)
        if (up == d | up == "") return
        d = up
    }
}

/* The lines that _dw_shell has just returned. */
string colvector _dwmf_lines()
{
    string colvector L
    real scalar i, n
    n = st_numscalar("r(n)")
    L = J(n, 1, "")
    for (i = 1; i <= n; i++) L[i] = st_global("r(out" + strofreal(i) + ")")
    return(L)
}

/* The records among them, each once, in byte order: the caller's f<i>, n<i>
   and n. */
void _dwmf_pick(string colvector L)
{
    string scalar k, d
    real scalar i, n
    L = (rows(L) ? uniqrows(L) : L)
    n = 0
    for (i = 1; i <= rows(L); i++) {
        if (substr(L[i], -16, 16) != ".provenance.json" | ustrregexm(L[i], "(^|/)_superseded/")) continue
        if (!fileexists(st_local("root") + "/" + L[i])) continue
        n++
        st_local("f" + strofreal(n), L[i])
        k = L[i]
        if (substr(k, 1, strlen(d = st_local("rraw") + "/")) == d) k = "raw/" + substr(k, strlen(d) + 1, .)
        else if (substr(k, 1, strlen(d = st_local("rwrk") + "/")) == d) k = "wrk/" + substr(k, strlen(d) + 1, .)
        st_local("n" + strofreal(n), k)
    }
    st_local("n", strofreal(n))
}
end
