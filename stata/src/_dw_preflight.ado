*! version 1.1 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_preflight -- the multi-producer guards for replacing a file (#168, #178).
*
* Internal (#334). The Stata port of R's .dw_collab_preflight() (and of the
* preflight() that Stata ran in its Python integration before #334),
* for dw_save in a multi-producer project:
*
*   - out_of_band: the file's SHA-256 no longer matches its sidecar's;
*   - concurrent: another user wrote it after this session started
*     (written_at later than start()), and it did not arrive through git
*     (_dw_git settled).
*
* Neither fires in reviewer mode. When neither fires and another user wrote
* the file last (and the sidecar has no "baseline"), a lineage note is
* returned. The lineage fields for the new sidecar come back too.
*
*   _dw_preflight , path(<file>) me(<user>) [start(<ISO time>) reviewer based]
*
* based: the project sets places, so the base knows what this clone has read,
* and the concurrent guard is left out.
*
* Returns r(fired) ("out_of_band", "concurrent", both or empty), r(nwhy) and
* r(why1)..., r(note), r(previous_sha256), r(previous_user),
* r(previous_written_at), r(git_branch), r(git_commit), and r(hashed): 0
* when the file exists but could not be hashed (no hasher, no Java, and
* over 1 MB),
* so the out-of-band guard cannot run.

cap program drop _dw_preflight
program define _dw_preflight, rclass
    version 16
    syntax , Path(string) Me(string) [START(string) REViewer BASED]

    local sidecar `"`path'.provenance.json"'
    local file_sha ""
    local hashed 1
    capture confirm file `"`path'"'
    local exists = (_rc == 0)
    if `exists' {
        quietly _dw_sha256 using `"`path'"'
        local file_sha "`r(sha256)'"
        if "`file_sha'" == "" local hashed 0
    }

    * The previous sidecar: only string values count, as in Python.
    local prev 0
    local prev_sha ""
    local prev_user ""
    local prev_at ""
    local has_baseline 0
    capture confirm file `"`sidecar'"'
    if `exists' & !_rc {
        quietly _dw_json using `"`sidecar'"', keys(sha256 user written_at baseline)
        if r(ok) == 1 & "`r(top)'" == "object" {
            local prev 1
            if "`r(t1)'" == "string" local prev_sha `"`r(v1)'"'
            if "`r(t2)'" == "string" local prev_user `"`r(v2)'"'
            if "`r(t3)'" == "string" local prev_at `"`r(v3)'"'
            local has_baseline = ("`r(t4)'" != "")
        }
    }

    local fired ""
    local nwhy 0
    local note ""
    if "`reviewer'" == "" & `prev' {
        if `"`prev_sha'"' != "" & "`file_sha'" != "" & `"`prev_sha'"' != "`file_sha'" {
            local fired "out_of_band"
            local ++nwhy
            local why`nwhy' `"Why (out-of-band change): the file's SHA-256 (`=substr("`file_sha'", 1, 12)') no longer matches its provenance sidecar (`=substr(`"`prev_sha'"', 1, 12)'): someone changed it without dw_save, so replacing it now would discard a change nobody recorded."'
        }
        _dw_iso_ms `"`prev_at'"'
        local pa = r(ms)
        _dw_iso_ms `"`start'"'
        local sa = r(ms)
        local later = ("`based'" == "" & `"`prev_user'"' != "" & `"`prev_user'"' != `"`me'"' & !missing(`pa') & !missing(`sa') & `pa' > `sa')
        if `later' {
            quietly _dw_git settled using `"`path'"', sidecar(`"`sidecar'"')
            if r(settled) != 1 {
                local fired = strtrim("`fired' concurrent")
                local ++nwhy
                local why`nwhy' `"Why (concurrent write): `prev_user' wrote it at `prev_at', after this session started (`start'); two producers writing the same output in the same window would silently overwrite each other."'
            }
        }
        if "`fired'" == "" & `"`prev_user'"' != "" & `"`prev_user'"' != `"`me'"' & !`has_baseline' {
            local p = subinstr(`"`path'"', "\", "/", .)
            local base = substr(`"`p'"', strrpos(`"`p'"', "/") + 1, .)
            local at = cond(`"`prev_at'"' != "", `" at `prev_at'"', "")
            local note `"`base' was last written by `prev_user'`at'; your write follows theirs in its lineage."'
        }
    }
    quietly _dw_git info using `"`path'"'
    local branch `"`r(branch)'"'
    local commit `"`r(commit)'"'

    return local fired "`fired'"
    return scalar nwhy = `nwhy'
    forvalues i = 1/`nwhy' {
        return local why`i' `"`why`i''"'
    }
    return local note `"`note'"'
    return local previous_sha256 = cond("`file_sha'" != "", "`file_sha'", `"`prev_sha'"')
    return local previous_user `"`prev_user'"'
    return local previous_written_at `"`prev_at'"'
    return local git_branch `"`branch'"'
    return local git_commit `"`commit'"'
    return scalar hashed = `hashed'
end
