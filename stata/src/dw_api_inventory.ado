*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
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
*
* Provenance sidecars (*.provenance.json) and dotfiles (.gitkeep) are not
* frozen copies. Sorted by api and fetch_key.
*
*   dw_api_inventory [<api>]
*
* With <api>, only that folder. An unset $teamsRawDataCanonical, a missing
* _apis/ folder or an unknown api give no rows (no error), as in R and
* Python. Returns r(N).

cap program drop dw_api_inventory
program define   dw_api_inventory, rclass
    version 16
    syntax [anything(name=only id="api")]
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
            local files : dir `"`root'/`a'"' files "*", respectcase
            local files : list sort files
            foreach f of local files {
                if substr(`"`f'"', 1, 1) == "." continue
                if ustrregexm(`"`f'"', "\.provenance\.json$") continue
                local ++n
                local api`n' `"`a'"'
                if ustrregexm(`"`f'"', "^(.+)\.([A-Za-z0-9]+)$") {
                    local key`n' = ustrregexs(1)
                    local ext`n' = ustrregexs(2)
                }
                else {
                    local key`n' `"`f'"'
                    local ext`n' ""
                }
                local p `"`root'/`a'/`f'"'
                quietly _dw_files size `"`p'"'
                local size`n' = r(size)
                quietly _dw_files mtime `"`p'"'
                local mt = substr("`r(mtime)'", 1, 19)
                local mtime`n' = subinstr("`mt'", "T", " ", 1)
                local fa ""
                capture confirm file `"`p'.provenance.json"'
                if !_rc {
                    quietly _dw_json using `"`p'.provenance.json"', keys(metadata.fetched_at written_at)
                    if "`r(t1)'" == "string" local fa `"`r(v1)'"'
                    else if "`r(t2)'" == "string" local fa `"`r(v2)'"'
                }
                local fetched`n' `"`fa'"'
            }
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
        forvalues i = 1/`n' {
            replace api = `"`api`i''"' in `i'
            replace fetch_key = `"`key`i''"' in `i'
            replace ext = `"`ext`i''"' in `i'
            replace size_bytes = `size`i'' in `i'
            replace mtime = `"`mtime`i''"' in `i'
            replace fetched_at = `"`fetched`i''"' in `i'
        }
        compress
    }
    if `n' sort api fetch_key, stable
    if `verbose' noi di as txt "{phang}[cso_toolkit.dw_api_inventory] found `n' frozen file(s){p_end}"
    return scalar N = `n'
end
