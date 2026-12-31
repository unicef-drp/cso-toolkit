*! version 1.5 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo
*! v1.5: the search starts at $rootFolder when it is set, as in R and Python
*! v1.4: refresh was renamed reload (#615)
*! v1.3: reads a cso_project.yml whose comments hold a backtick (the shipped template)
*! v1.2: the bad-value message points to Stata's dw_set_collaboration
*! v1.1: the session start comes from -_dw_utc- (the OS clock), not Python (#334)

* dw_collaboration -- the project's collaboration model (#168).
*
* Stata sibling of R/Python dw_collaboration(). How many people may
* PRODUCE is a property of the project, committed as cso_project.yml at
* the repository root:
*
*     schema: cso_project/1
*     collaboration: multi-producer      # or single-producer
*     collaboration_since: 2026-11-20
*
* The file is found by walking up from root() (default: the global
* rootFolder, else the working directory) and stopping at the repository root (the first folder that
* holds .git), so a repository without it never picks up a parent
* folder's. No file means single-producer: existing projects are
* unchanged.
*
* The result is resolved once per session and cached in the globals
* $dw_collaboration_model, $dw_project_file and $dw_session_start (the
* ISO-8601 UTC time the session state was set up, from -_dw_utc-; it
* stays empty when -shell- cannot run). root() or
* -reload- resolve again (-refresh-, its name before v0.21.0, stops).
* dw_save calls it; a profile can call it first so the session start is the
* start of the work.
*
* Returns r(model), r(file), r(session_start).

cap program drop dw_collaboration
program define dw_collaboration, rclass

    syntax , [ ROOT(string) RELOAD REFRESH ]
    if "`refresh'" != "" _dw_args renamed dw_collaboration refresh reload

    if `"`root'"' == "" & "`reload'" == "" & ///
        inlist("$dw_collaboration_model", "single-producer", "multi-producer") {
        return local model "$dw_collaboration_model"
        return local file `"$dw_project_file"'
        return local session_start "$dw_session_start"
        exit
    }

    *---------------------------------------------------------------
    * 1. Find cso_project.yml, stopping at the repository root
    *---------------------------------------------------------------
    local d = cond(`"`root'"' != "", `"`root'"', cond(`"$rootFolder"' != "", `"$rootFolder"', `"`c(pwd)'"'))
    local d = subinstr(`"`d'"', "\", "/", .)
    if substr(`"`d'"', -1, 1) == "/" & length(`"`d'"') > 1 local d = substr(`"`d'"', 1, length(`"`d'"') - 1)
    local file ""
    forvalues i = 1/64 {
        capture confirm file `"`d'/cso_project.yml"'
        if !_rc {
            local file `"`d'/cso_project.yml"'
            continue, break
        }
        mata: st_local("isrepo", strofreal(direxists(st_local("d") + "/.git") | fileexists(st_local("d") + "/.git")))
        if `isrepo' continue, break
        local slash = strrpos(`"`d'"', "/")
        if `slash' <= 1 continue, break
        local d = substr(`"`d'"', 1, `slash' - 1)
    }

    *---------------------------------------------------------------
    * 2. Read and validate it (top-level schema: and collaboration:)
    *---------------------------------------------------------------
    local model "single-producer"
    if `"`file'"' != "" {
        local schema ""
        local collab ""
        tempname fh
        file open `fh' using `"`file'"', read text
        file read `fh' line
        while r(eof) == 0 {
            local raw `"`macval(line)'"'
            if substr(`"`macval(raw)'"', 1, 1) != " " & substr(`"`macval(raw)'"', 1, 1) != char(9) {
                local colon = strpos(`"`macval(raw)'"', ":")
                if `colon' > 0 {
                    local key = trim(substr(`"`macval(raw)'"', 1, `colon' - 1))
                    local value = trim(substr(`"`macval(raw)'"', `colon' + 1, .))
                    local hash = strpos(`"`macval(value)'"', "#")
                    if `hash' > 0 local value = trim(substr(`"`macval(value)'"', 1, `hash' - 1))
                    if length(`"`macval(value)'"') >= 2 {
                        * by character code: a quote or backtick held in a macro breaks compound quotes
                        local wrapped = (substr(`"`macval(value)'"', 1, 1) == char(34) & substr(`"`macval(value)'"', -1, 1) == char(34)) | (substr(`"`macval(value)'"', 1, 1) == char(39) & substr(`"`macval(value)'"', -1, 1) == char(39))
                        if `wrapped' {
                            local value = substr(`"`macval(value)'"', 2, length(`"`macval(value)'"') - 2)
                        }
                    }
                    if `"`macval(key)'"' == "schema" local schema `"`macval(value)'"'
                    if `"`macval(key)'"' == "collaboration" local collab `"`macval(value)'"'
                }
            }
            file read `fh' line
        }
        file close `fh'
        if `"`schema'"' != "" & `"`schema'"' != "cso_project/1" {
            noi di as error `"{phang}[cso_toolkit.dw_collaboration] `file' declares schema '`schema''; this toolkit reads 'cso_project/1'.{p_end}"'
            noi di as error "{phang}  Fix: upgrade cso-toolkit, or correct the -schema:- line.{p_end}"
            error 459
        }
        if `"`collab'"' != "" {
            if !inlist(`"`collab'"', "single-producer", "multi-producer") {
                noi di as error `"{phang}[cso_toolkit.dw_collaboration] `file' sets -collaboration: `collab'-; it must be 'single-producer' or 'multi-producer'.{p_end}"'
                noi di as error "{phang}  Fix: correct the value, or set it with dw_set_collaboration.{p_end}"
                error 459
            }
            local model `"`collab'"'
        }
    }

    *---------------------------------------------------------------
    * 3. Cache for the session
    *---------------------------------------------------------------
    global dw_collaboration_model "`model'"
    global dw_project_file `"`file'"'
    if "$dw_session_start" == "" {
        quietly _dw_utc
        if "`r(now)'" != "" global dw_session_start "`r(now)'"
    }
    return local model "`model'"
    return local file `"`file'"'
    return local session_start "$dw_session_start"
end
