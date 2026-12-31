*! version 1.1 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_git -- what git says about a file, for dw_save's multi-producer guards.
*
* Internal (#334). One -shell- call per question, through -_dw_shell-, run in
* the folder that holds the file:
*
*   _dw_git info using <file>
*       r(branch) and r(commit) of that folder's repository (git rev-parse
*       --abbrev-ref HEAD, git rev-parse HEAD); each is empty unless its
*       call succeeded with exactly one line of output.
*
*   _dw_git settled using <file> , sidecar(<file>)
*       r(settled) = 1 when both files are tracked and identical to HEAD
*       (git ls-files --error-unmatch, then git diff --quiet HEAD): the
*       write arrived through git (#178). 0 otherwise, also when git or
*       -shell- cannot run (fail closed).
*
*   _dw_git tracks using <file> , root(<folder of the repository>)
*       r(tracks) = 1 when Git would track the file: it does already, or no
*       rule ignores it. 0 also outside a repository, and when git or -shell-
*       cannot run. r(ignored) tells these apart: 1, 0, or . when git does not
*       answer.
*   _dw_git ignores using <list> , root(<folder of the repository>) n(<files>)
*       r(ignores) = 1 when a rule ignores every file of a list, one path on
*       each line: one question for all the files of a zip.
*
* Every call sets GIT_TERMINAL_PROMPT=0 and passes --no-optional-locks, so
* git cannot wait on a prompt or a lock. Unlike R and Python, there is no
* time limit: -shell- waits for the command, and Windows has no timeout
* wrapper. CSO_GIT_TIMEOUT applies to R and Python only. The calls are local
* (no network), so they cannot wait on a remote.

cap program drop _dw_git
program define _dw_git, rclass
    version 16
    gettoken what 0 : 0
    syntax using/ [, SIDECAR(string) ROOT(string) N(integer 0)]

    local p = subinstr(`"`using'"', "\", "/", .)
    local slash = strrpos(`"`p'"', "/")
    if `slash' == 0 {
        local folder "."
        local base `"`p'"'
    }
    else {
        local folder = substr(`"`p'"', 1, `slash' - 1)
        if `"`folder'"' == "" | substr(`"`folder'"', -1, 1) == ":" local folder `"`folder'/"'
        local base = substr(`"`p'"', `slash' + 1, .)
    }
    local win = c(os) == "Windows"
    local null = cond(`win', "NUL", "/dev/null")
    local env = cond(`win', "set GIT_TERMINAL_PROMPT=0&& ", "GIT_TERMINAL_PROMPT=0; export GIT_TERMINAL_PROMPT; ")
    local and = cond(`win', " & ", " ; ")
    local g `"git -C "`folder'" --no-optional-locks"'

    if "`what'" == "info" {
        local c `"`env'(`g' rev-parse --abbrev-ref HEAD 2>`null' && echo __DW_A__)`and'echo __DW_SEP__`and'(`g' rev-parse HEAD 2>`null' && echo __DW_B__)"'
        quietly _dw_shell, cmd(`c')
        local n = r(n)
        local sec 1
        local k1 0
        local k2 0
        local ok1 0
        local ok2 0
        forvalues i = 1/`n' {
            local l `"`r(out`i')'"'
            if `"`l'"' == "__DW_SEP__" local sec 2
            else if `"`l'"' == "__DW_A__" local ok1 1
            else if `"`l'"' == "__DW_B__" local ok2 1
            else if `"`l'"' != "" {
                local ++k`sec'
                local v`sec' `"`l'"'
            }
        }
        return local branch = cond(`ok1' & `k1' == 1, `"`v1'"', "")
        return local commit = cond(`ok2' & `k2' == 1, `"`v2'"', "")
        exit
    }
    if "`what'" == "tracks" {
        local g `"git -C "`root'" --no-optional-locks"'
        local c `"`env'(`g' check-ignore "`p'" 2>`null')`and'echo __DW_SEP__`and'(`g' rev-parse --is-inside-work-tree 2>`null')"'
        quietly _dw_shell, cmd(`c')
        local n = r(n)
        local sec 1
        local ignored 0
        local inside 0
        forvalues i = 1/`n' {
            local l = strtrim(`"`r(out`i')'"')
            if `"`l'"' == "__DW_SEP__" local sec 2
            else if `"`l'"' != "" & `sec' == 1 local ignored 1
            else if `"`l'"' == "true" local inside 1
        }
        return scalar tracks = `inside' & !`ignored'
        return scalar ignored = cond(`inside', `ignored', .)
        exit
    }
    if "`what'" == "ignores" {
        quietly _dw_shell, cmd(`env'git -C "`root'" --no-optional-locks check-ignore --stdin 2>`null' < "`p'")
        local k 0
        forvalues i = 1/`r(n)' {
            if `"`r(out`i')'"' != "" local ++k
        }
        return scalar ignores = `k' == `n'
        exit
    }
    if "`what'" == "settled" {
        if `"`sidecar'"' == "" {
            di as error "{phang}[cso_toolkit._dw_git] settled needs -sidecar()-.{p_end}"
            error 198
        }
        local s = subinstr(`"`sidecar'"', "\", "/", .)
        local s = substr(`"`s'"', strrpos(`"`s'"', "/") + 1, .)
        local files `""`base'" "`s'""'
        local c `"`env'`g' --literal-pathspecs ls-files --error-unmatch -- `files' >`null' 2>&1 && `g' --literal-pathspecs diff --quiet HEAD -- `files'"'
        quietly _dw_shell, cmd(`c')
        return scalar settled = (r(ok) == 1)
        exit
    }
    di as error `"{phang}[cso_toolkit._dw_git] Unknown question "`what'": use info, settled, tracks or ignores.{p_end}"'
    error 198
end
