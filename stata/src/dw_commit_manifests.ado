*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_commit_manifests -- commit the manifests of the data files, and nothing else.
*
* For a project whose cso_project.yml sets places (from v0.23.0). The sibling
* of dw_commit_manifests() in R (r/R/dw_places.R) and Python
* (python/src/dw_places.py); parity case places_commit. See the help file.

cap program drop dw_commit_manifests
program define dw_commit_manifests, rclass
    version 16
    syntax [, Message(string asis) DRYrun VERBOSE NOVERBOSE DEBUG]
    local verbose = "`noverbose'" == "" & ("$dw_verbose" != "0" | "$dw_debug" == "1" | "`verbose'`debug'" != "")
    local fn "dw_commit_manifests"
    if `"`message'"' != "" {
        local message `message'
        if strtrim(`"`message'"') == "" {
            noi di as error "{phang}[cso_toolkit.`fn'] message() must be a text.{p_end}"
            noi di as error "{phang}  Fix: pass one, or leave it out.{p_end}"
            exit 198
        }
    }
    _dw_mode, fn(`fn')
    local other "this one is a $dw_mode's"
    if "$dw_mode" == "" local other "this session has no dw_mode"
    if "$dw_mode" != "producer" _dw_warn WRITE_NOT_ALLOWED, fn(`fn') rc(459) ///
        message(`"Only a producer's session does this, and `other'."') ///
        why("it writes in the places that keep a project's data, or commits their records.") ///
        fix("ask the producer, or run it in a producer session.")
    _dw_manifest changed, fn(`fn')
    local root `"`r(root)'"'
    local branch `"`r(branch)'"'
    local all = r(n)
    local odd `"`r(odd)'"'
    local n 0
    local n_left 0
    forvalues i = 1/`all' {
        if r(ready`i') {
            local ++n
            local file`n' `"`r(file`i')'"'
            local name`n' `"`r(name`i')'"'
        }
        else {
            local ++n_left
            local left`n_left' `"`r(file`i')'"'
        }
    }
    if `n_left' {
        local some `"`left1'"'
        forvalues i = 2/`=min(5, `n_left')' {
            local some `"`some', `left`i''"'
        }
        _dw_warn MANIFEST_NOT_FINISHED, fn(`fn') path(`"`left1'"') ///
            message(`"`n_left' record(s) were left out: `some'."') ///
            why("their copies are not finished: Teams does not have the file, so nobody else could find what the record describes.") ///
            fix("run dw_sync_places on the folder, then call again.")
    }
    if `"`odd'"' != "" _dw_warn MANIFEST_NOT_FINISHED, fn(`fn') ///
        message(`"These record(s) were left out: `odd'."') ///
        why("their names have a dollar sign or a backquote (shown as ?), which Stata reads as its own.") ///
        fix("rename the file, or commit them with dw_commit_manifests() in R or Python.")
    forvalues i = 1/`n' {
        return local file`i' `"`file`i''"'
    }
    forvalues i = 1/`n_left' {
        return local left`i' `"`left`i''"'
    }
    return scalar n = `n'
    return scalar n_left = `n_left'
    return local branch `"`branch'"'
    return local commit ""
    if !`n' {
        if `verbose' noi di as txt "{pstd}`fn': no record is new or changed.{p_end}"
        exit
    }
    if "`dryrun'" != "" {
        if `verbose' {
            noi di as txt `"{pstd}`fn': `n' record(s) would be committed on `branch':{p_end}"'
            forvalues i = 1/`n' {
                noi di as txt `"{phang2}`file`i''{p_end}"'
            }
        }
        exit
    }
    local what "a commit here has the records of the data and nothing else, on a branch that keeps it."
    if inlist(`"`branch'"', "", "HEAD") _dw_warn MANIFEST_NOT_COMMITTED, fn(`fn') rc(459) ///
        message("Nothing was committed: the repository is not on a branch, or has no commit yet.") why("`what'") ///
        fix("switch to the branch of your work, or make the first commit, and call again.")
    local g `"git -C "`root'""'
    local head "rev-parse -q --verify"
    quietly _dw_shell, cmd(`g' `head' MERGE_HEAD || `g' `head' CHERRY_PICK_HEAD || `g' `head' REVERT_HEAD)
    local merging = r(ok) == 1
    quietly _dw_shell, cmd(`g' ls-files -u)
    if `merging' | `"`r(out1)'"' != "" _dw_warn MANIFEST_NOT_COMMITTED, fn(`fn') rc(459) ///
        message("Nothing was committed: a merge is not finished in this repository.") why("`what'") ///
        fix("finish it or abort it, and call again.")

    tempfile list said added
    mata: _dwcm_files(st_local("list"), st_local("n"), "", J(0, 1, ""))
    mata: _dwcm_message(st_local("said"))
    quietly _dw_shell, cmd(`g' -c core.quotePath=false ls-files)
    mata: _dwcm_tracked = _dwcm_lines()
    * Only what Git does not track goes into the index first: the commit takes
    * the others from the folder, and the index stays as it was if it fails.
    mata: _dwcm_files(st_local("added"), st_local("n"), "new", _dwcm_tracked)
    foreach f in list said added {
        local `f' = subinstr(`"``f''"', "\", "/", .)
    }
    local ok 1
    if `new' {
        quietly _dw_shell, cmd(`g' --literal-pathspecs add --pathspec-from-file="`added'")
        local ok = r(ok) == 1
        mata: _dwcm_last()
    }
    if `ok' {
        quietly _dw_shell, cmd(`g' --literal-pathspecs commit --quiet --only --pathspec-from-file="`list'" -F "`said'")
        local ok = r(ok) == 1
        mata: _dwcm_last()
    }
    if !`ok' & `new' quietly _dw_shell, cmd(`g' --literal-pathspecs reset --quiet --pathspec-from-file="`added'")
    mata: mata drop _dwcm_tracked
    if !`ok' _dw_warn MANIFEST_NOT_COMMITTED, fn(`fn') rc(459) ///
        message(`"Nothing was committed: git says: `macval(last)'"') why("`what'") ///
        fix("settle what git says, and call again.")
    quietly _dw_git info using `"`root'/cso_project.yml"'
    return local commit "`r(commit)'"
    if `verbose' noi di as txt `"{pstd}`fn': committed `n' record(s) on `branch' (`=substr("`r(commit)'", 1, 8)'). Nothing was pushed.{p_end}"'
end

capture mata: mata drop _dwcm_put()
capture mata: mata drop _dwcm_files()
capture mata: mata drop _dwcm_message()
capture mata: mata drop _dwcm_lines()
capture mata: mata drop _dwcm_last()
mata:
void _dwcm_put(string scalar f, string scalar s)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, s)
    fclose(fh)
}

/* The caller's file1, file2 ... on the lines of a file; those of T left out,
   and their number in the caller's local count. */
void _dwcm_files(string scalar f, string scalar n, string scalar count, string colvector T)
{
    string scalar s, x
    real scalar i, k
    s = ""
    k = 0
    for (i = 1; i <= strtoreal(n); i++) {
        x = st_local("file" + strofreal(i))
        if (rows(T)) if (anyof(T, x)) continue
        s = s + x + char(10)
        k++
    }
    _dwcm_put(f, s)
    if (count != "") st_local(count, strofreal(k))
}

void _dwcm_message(string scalar f)
{
    string scalar s
    string colvector D
    string rowvector p
    real scalar i, n
    s = st_local("message")
    if (s == "") {
        n = strtoreal(st_local("n"))
        D = J(n, 1, "")
        for (i = 1; i <= n; i++) {
            p = tokens(st_local("name" + strofreal(i)), "/")
            p = select(p, p :!= "/")
            p = p[|1 \ cols(p) - 1|]
            D[i] = p[1] + (cols(p) > 1 ? "/" + p[2] : "")
        }
        s = "Provenance manifests: " + st_local("n") + " file(s) in " + invtokens(uniqrows(D)', ", ")
    }
    _dwcm_put(f, s + char(10))
}

string colvector _dwcm_lines()
{
    string colvector L
    real scalar i, n
    n = st_numscalar("r(n)")
    L = J(n, 1, "")
    for (i = 1; i <= n; i++) L[i] = st_global("r(out" + strofreal(i) + ")")
    return(L)
}

/* The last lines git gave, into the caller's local last. */
void _dwcm_last()
{
    string colvector L
    L = _dwcm_lines()
    if (rows(L)) L = select(L, L :!= "")
    if (rows(L) > 5) L = L[|rows(L) - 4 \ rows(L)|]
    st_local("last", rows(L) ? invtokens(L') : "")
}
end
