*! version 1.1 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_api_inventory -- list the frozen API fetches under the canonical root.
*
* Stata sibling of R/Python dw_api_inventory(). Walks
* $teamsRawDataCanonical/_apis/<api>/ and replaces the data in memory with
* one row per frozen copy:
*
*     api         the folder under _apis/
*     fetch_key   the file name without its last extension
*     ext         that extension
*     size_bytes  the size in bytes
*     mtime       the modification time, YYYY-MM-DD HH:MM:SS, local time
*     fetched_at  the sidecar's metadata.fetched_at, else its written_at,
*                 else empty
*     age_days    the whole days since then; missing when it is not known
*     path        the file, for dw_use; empty when only the record was kept
*
* Provenance sidecars (*.provenance.json) and dotfiles (.gitkeep) are not
* frozen copies. Sorted by api and fetch_key.
*
*   dw_api_inventory [<api>] [, history]
*
* history also lists the earlier copies, which an overwrite replaced and
* _superseded/ keeps (#601), with fetched_by, sha256 (from the record) and
* current (1, 0), sorted by the fetch time too. A fetch that brought the same
* data as the one after it has size 0: only its record is kept. Without
* history, a message says how many earlier copies there are.
*
* With <api>, only that folder. An unset $teamsRawDataCanonical, a missing
* _apis/ folder or an unknown api give no rows (no error), as in R and
* Python. Returns r(N), and r(n_earlier) and r(bytes_earlier), the number and
* the size of the earlier copies.

cap program drop dw_api_inventory
program define   dw_api_inventory, rclass
    version 16
    syntax [anything(name=only id="api")] [, HISTory]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    local only `only'
    local root = subinstr(`"$teamsRawDataCanonical"', "\", "/", .)
    while length(`"`root'"') > 1 & substr(`"`root'"', -1, 1) == "/" {
        local root = substr(`"`root'"', 1, length(`"`root'"') - 1)
    }
    local root `"`root'/_apis"'
    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_api_inventory] scanning `=cond(`"`only'"' == "", "all APIs", `"`only'"')'{p_end}"'
    if `debug' noi di as txt `"{pstd}dw_api_inventory: root=`root'{p_end}"'

    local n 0
    local n_kept 0
    local kept_bytes 0
    mata: st_local("has", strofreal(st_local("root") != "/_apis" & direxists(st_local("root"))))
    if `has' {
        if `"`only'"' != "" local apis `"`only'"'
        else {
            local apis : dir `"`root'"' dirs "*", respectcase
            local apis : list sort apis
        }
        foreach a of local apis {
            if substr(`"`a'"', 1, 1) == "." & `"`only'"' == "" continue
            mata: st_local("isdir", strofreal(direxists(st_local("root") + "/" + st_local("a"))))
            if !`isdir' continue
            quietly _dw_api_versions `"`root'/`a'"'
            local n_here = r(n)
            forvalues i = 1/`n_here' {
                foreach k in path there current key ext stamp fetched_at user sha256 {
                    local v_`i'_`k' `"`r(`k'_`i')'"'
                }
            }
            forvalues i = 1/`n_here' {
                local size 0
                if `v_`i'_there' {
                    quietly _dw_files size `"`v_`i'_path'"'
                    local size = r(size)
                }
                if !`v_`i'_current' {
                    local ++n_kept
                    local kept_bytes = `kept_bytes' + `size'
                    if "`history'" == "" continue
                }
                local ++n
                local api`n' `"`a'"'
                foreach k in current key ext stamp fetched_at user sha256 {
                    local `k'`n' `"`v_`i'_`k''"'
                }
                local path`n' = cond(`v_`i'_there', subinstr(`"`v_`i'_path'"', "\", "/", .), "")
                local size`n' `size'
                quietly _dw_files mtime `"`v_`i'_path'`=cond(`v_`i'_there', "", ".provenance.json")'"'
                local mtime`n' = subinstr(substr("`r(mtime)'", 1, 19), "T", " ", 1)
            }
        }
    }

    forvalues i = 1/`n' {
        local times `"`times' `"`fetched_at`i''"'"'
    }
    if `n' {
        _dw_fetch_age days `times'
        forvalues i = 1/`n' {
            local age`i' "`r(days`i')'"
        }
    }

    clear
    quietly set obs `n'
    quietly {
        gen strL api = ""
        gen strL fetch_key = ""
        gen strL ext = ""
        gen double size_bytes = .
        gen strL mtime = ""
        gen strL fetched_at = ""
        gen long age_days = .
        gen strL path = ""
        gen strL fetched_by = ""
        gen strL sha256 = ""
        gen byte current = .
        gen str16 stamp = ""
        forvalues i = 1/`n' {
            replace api = `"`api`i''"' in `i'
            replace fetch_key = `"`key`i''"' in `i'
            replace ext = `"`ext`i''"' in `i'
            replace size_bytes = `size`i'' in `i'
            replace mtime = `"`mtime`i''"' in `i'
            replace fetched_at = `"`fetched_at`i''"' in `i'
            replace age_days = real("`age`i''") in `i'
            replace path = `"`path`i''"' in `i'
            replace fetched_by = `"`user`i''"' in `i'
            replace sha256 = "`sha256`i''" in `i'
            replace current = `current`i'' in `i'
            replace stamp = "`stamp`i''" in `i'
        }
        compress
    }
    if `n' & "`history'" == "" sort api fetch_key, stable
    if `n' & "`history'" != "" sort api fetch_key stamp current, stable
    drop stamp
    if "`history'" == "" drop fetched_by sha256 current
    if `n_kept' & `verbose' noi di as txt "{phang}[cso_toolkit.dw_api_inventory] `n_kept' earlier cop`=cond(`n_kept' == 1, "y", "ies")', `=strtrim(string(`kept_bytes' / 1e6, "%12.1f"))' MB`=cond("`history'" == "", "; the option history lists them", "")'{p_end}"
    if `verbose' noi di as txt "{phang}[cso_toolkit.dw_api_inventory] found `n' frozen file(s){p_end}"
    return scalar N = `n'
    return scalar n_earlier = `n_kept'
    return scalar bytes_earlier = `kept_bytes'
end
