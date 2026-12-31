*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_api_versions -- the frozen copies in one source's folder, current and
* earlier (#601).
*
* Internal (dw_api_fetch, dw_api_inventory). R's .dw_fetch_versions():
*
*   _dw_api_versions <folder> [, key(<fetch_key>)]
*       r(n), and for each copy i, the current ones first:
*       r(path_i)        where the file is or, for a fetch that brought the
*                        same bytes as another, where it would be
*       r(there_i)       0 when only the record was kept
*       r(current_i)     1 for a current copy, 0 for one in _superseded/
*       r(key_i), r(ext_i)
*       r(stamp_i)       the fetch time as 20261229T053100Z: from the record,
*                        and without one, from the time of the file
*       r(fetched_at_i), r(user_i), r(sha256_i): from the record
*       r(record_i)      1 with a record that can be read
*       r(origin_i)      the SHA-256 of the old file a converted copy came from

cap program drop _dw_api_versions
program define   _dw_api_versions, rclass
    version 16
    syntax anything(name=folder id="folder") [, KEY(string)]
    local folder `folder'
    local n 0
    foreach current in 1 0 {
        local sub = cond(`current', `"`folder'"', `"`folder'/_superseded"')
        mata: st_local("has", strofreal(direxists(st_local("sub"))))
        if !`has' continue
        local files : dir `"`sub'"' files "*", respectcase
        local names ""
        foreach f of local files {
            if substr(`"`f'"', 1, 1) == "." | ustrregexm(`"`f'"', "\.tmp$") continue
            local f = ustrregexrf(`"`f'"', "\.provenance\.json$", "")
            local names `"`names' `"`f'"'"'
        }
        local names : list uniq names
        local names : list sort names
        foreach f of local names {
            local p `"`sub'/`f'"'
            capture confirm file `"`p'"'
            local there = (_rc == 0)
            local stamp ""
            if `current' {
                if !`there' continue
                local k `"`f'"'
                local e ""
                if ustrregexm(`"`f'"', "^(.+)\.([A-Za-z0-9]+)$") {
                    local k = ustrregexs(1)
                    local e = ustrregexs(2)
                }
            }
            else {
                if !ustrregexm(`"`f'"', "^(.+)__([0-9]{8}T[0-9]{6}Z)__([0-9a-f]{8})\.([A-Za-z0-9]+)$") continue
                local k = ustrregexs(1)
                local stamp = ustrregexs(2)
                local e = ustrregexs(4)
            }
            * Windows does not look at the letter case of a name.
            if `"`key'"' != "" & `"`k'"' != `"`key'"' & !(c(os) == "Windows" & lower(`"`k'"') == lower(`"`key'"')) continue
            _dw_api_record `"`p'"'
            local ++n
            return local path_`n' `"`p'"'
            return local there_`n' `there'
            return local current_`n' `current'
            return local key_`n' `"`k'"'
            return local ext_`n' "`e'"
            return local stamp_`n' = cond("`stamp'" == "", "`r(stamp)'", "`stamp'")
            return local fetched_at_`n' "`r(fetched_at)'"
            return local user_`n' `"`r(user)'"'
            return local sha256_`n' "`r(sha256)'"
            return local origin_`n' "`r(origin)'"
            return local record_`n' "`r(record)'"
        }
    }
    return scalar n = `n'
end

* What the record beside a copy says: r(record), r(fetched_at), r(user),
* r(sha256), r(origin), and
* r(stamp), the fetch time as in the name of a kept copy.
cap program drop _dw_api_record
program define _dw_api_record, rclass
    args file
    local at ""
    return local record 0
    capture confirm file `"`file'.provenance.json"'
    if !_rc {
        capture _dw_json using `"`file'.provenance.json"', keys(metadata.fetched_at written_at user sha256 metadata.converted_from.sha256)
        if !_rc {
            if r(ok) == 1 & "`r(top)'" == "object" return local record 1
            if "`r(t5)'" == "string" return local origin = lower(`"`r(v5)'"')
            if "`r(t1)'" == "string" local at `"`r(v1)'"'
            else if "`r(t2)'" == "string" local at `"`r(v2)'"'
            if "`r(t3)'" == "string" return local user `"`r(v3)'"'
            if "`r(t4)'" == "string" return local sha256 = lower(`"`r(v4)'"')
        }
    }
    return local fetched_at `"`at'"'
    local digits = ustrregexra(`"`at'"', "[^0-9]", "")
    if length("`digits'") < 14 {
        quietly _dw_files mtime `"`file'"'
        local digits = ustrregexra("`r(mtime)'", "[^0-9]", "")
    }
    if length("`digits'") < 14 {
        * Stata 16 cannot tell the time of a file.
        quietly _dw_utc
        local digits = ustrregexra("`r(now)'", "[^0-9]", "")
    }
    return local stamp = substr("`digits'", 1, 8) + "T" + substr("`digits'", 9, 6) + "Z"
end
