*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_provenance_read -- read the provenance sidecar of an output.
*
* Stata sibling of R's dw_provenance_read() (r/R/dw_provenance.R) and
* Python's (python/src/dw_provenance.py). dw_save writes a
* <file>.provenance.json sidecar beside every output; this command reads it
* with the toolkit's JSON reader (-_dw_json-, Mata), so it needs neither
* Python nor a plugin.
*
* Stata has no list to return, so the sidecar comes back in r(): its
* top-level fields, the schema, the id variables and the input record
* (metadata.inputs by default, as dw_save -inputs()- and R/Python's
* metadata = list(inputs = ...) write it). -saving()- keeps a copy of the
* sidecar, to pass to dw_provenance_diff as previous() after the next run
* has replaced the output.
*
* Mode contract: read-only; behaves identically in producer and reviewer
* sessions. Progress lines follow dw_verbosity.
*
* Parity case: conformance/cases/provenance_diff_status.json.

cap program drop dw_provenance_read
program define   dw_provenance_read, rclass
    version 16
    syntax anything(name=path id="path") [, INPutskey(string) SAVing(string) REPLACE]
    local path `path'
    if "`inputskey'" == "" local inputskey "inputs"
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")

    * The output itself or its sidecar.
    if ustrregexm(`"`path'"', "\.provenance\.json$") local sidecar `"`path'"'
    else local sidecar `"`path'.provenance.json"'
    if `debug' noi di as txt `"{pstd}dw_provenance_read: sidecar=`sidecar'{p_end}"'

    return local sidecar `"`sidecar'"'
    capture confirm file `"`sidecar'"'
    if _rc {
        mata: st_local("base", pathbasename(st_local("path")))
        if `verbose' noi di as txt `"{pstd}dw_provenance_read: no provenance sidecar for `base'{p_end}"'
        return scalar found = 0
        return scalar has_inputs = 0
        return scalar n_inputs = 0
        exit
    }

    local top format path written_at user dw_mode sha256 datasignature vintage collaboration
    local meta title producer sources contact vintage
    local keys "`top' schema.rows schema.cols isid"
    foreach k of local meta {
        local keys "`keys' metadata.`k'"
    }
    local keys "`keys' metadata.`inputskey' written_with.language written_with.version written_with.toolkit"
    quietly _dw_json using `"`sidecar'"', keys(`keys')
    if r(ok) != 1 {
        noi di as error `"{phang}[cso_toolkit.dw_provenance_read] The provenance sidecar is not valid JSON: `sidecar'{p_end}"'
        noi di as error "{phang}  Fix: rewrite the output with dw_save to regenerate its sidecar, or restore the sidecar from version control.{p_end}"
        error 610
    }
    local i 0
    foreach k of local top {
        local ++i
        local r_`k' `"`r(v`i')'"'
    }
    local ++i
    local rows "`r(v`i')'"
    local ++i
    local cols "`r(v`i')'"
    local ++i
    local n_isid = cond("`r(t`i')'" == "array", real("`r(v`i')'"), 0)
    foreach k of local meta {
        local ++i
        local m_`k' `"`r(v`i')'"'
    }
    local ++i
    local t_in "`r(t`i')'"
    local n_in = cond("`t_in'" == "array", real("`r(v`i')'"), 0)
    foreach k in language version toolkit {
        local ++i
        local w_`k' `"`r(v`i')'"'
    }

    * The id variables and the input records, in one more read.
    local keys ""
    forvalues k = 1/`n_isid' {
        local keys "`keys' isid[`k']"
    }
    forvalues k = 1/`n_in' {
        local keys "`keys' metadata.`inputskey'[`k'].file metadata.`inputskey'[`k'].sha256"
    }
    local isid ""
    local files ""
    local shas ""
    * A record is usable when every element has a "file" and a "sha256"
    * string, as R and Python need both columns; an empty one is not.
    local has_in = `n_in' > 0
    if "`keys'" != "" {
        quietly _dw_json using `"`sidecar'"', keys(`keys')
        local i 0
        forvalues k = 1/`n_isid' {
            local ++i
            local isid `"`isid' `r(v`i')'"'
        }
        forvalues k = 1/`n_in' {
            local ++i
            local tf "`r(t`i')'"
            local f `"`r(v`i')'"'
            local ++i
            local th "`r(t`i')'"
            local h `"`r(v`i')'"'
            if "`tf'" != "string" | "`th'" != "string" local has_in 0
            if strpos(`"`f'"', " ") local f `""`f'""'
            local files `"`files' `f'"'
            local shas `"`shas' `h'"'
        }
    }
    if !`has_in' {
        local files ""
        local shas ""
        local n_in 0
    }
    if `debug' noi di as txt `"{pstd}dw_provenance_read: sha256=`r_sha256' | `inputskey' records=`n_in'{p_end}"'

    if `"`saving'"' != "" {
        if !ustrregexm(`"`saving'"', "\.provenance\.json$") local saving `"`saving'.provenance.json"'
        if "`replace'" != "" copy `"`sidecar'"' `"`saving'"', replace
        else copy `"`sidecar'"' `"`saving'"'
        if `verbose' noi di as txt `"{pstd}dw_provenance_read: kept a copy of the sidecar -> `saving'{p_end}"'
        return local saved `"`saving'"'
    }

    local isid : list retokenize isid
    local files : list retokenize files
    local shas : list retokenize shas
    return scalar found = 1
    foreach k of local top {
        return local `k' `"`r_`k''"'
    }
    foreach k in language version toolkit {
        return local written_with_`k' `"`w_`k''"'
    }
    if "`rows'" != "" return scalar rows = real("`rows'")
    if "`cols'" != "" return scalar cols = real("`cols'")
    return local isid `"`isid'"'
    foreach k of local meta {
        if `"`m_`k''"' != "" return local meta_`k' `"`m_`k''"'
    }
    return scalar has_inputs = `has_in'
    return scalar n_inputs = `n_in'
    return local inputs_files `"`files'"'
    return local inputs_sha256 `"`shas'"'
end
