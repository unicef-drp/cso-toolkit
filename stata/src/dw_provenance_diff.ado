*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_provenance_diff -- compare the provenance of two runs of one output.
*
* Stata sibling of R's dw_provenance_diff() (r/R/dw_provenance.R) and
* Python's (python/src/dw_provenance.py). Answers, from the dw_save
* sidecars alone, whether a new run reproduced the previous one: the inputs
* are compared through each sidecar's input record (metadata.inputs, one
* "file" and "sha256" per input, as dw_save -inputs()- writes it), the
* outputs through the sidecars' "sha256".
*
* r(status) is one of
*   reproduced       same inputs and a byte-identical output
*   output_changed   same inputs, a different output: the code or the
*                    environment changed (a warning unless -nowarn-)
*   inputs_changed   inputs were added, removed or changed (listed)
*   first_run        there is no previous sidecar
*   no_input_record  a sidecar has no usable input record, so only the
*                    output hashes are compared (r(same_output))
*
* previous() is read before the new run replaces the output: keep a copy
* with dw_provenance_read ..., saving(). Then dw_compare shows which
* records changed.
*
* Mode contract: read-only; behaves identically in producer and reviewer
* sessions. Progress lines follow dw_verbosity.
*
* Parity case: conformance/cases/provenance_diff_status.json.

cap program drop dw_provenance_diff
program define   dw_provenance_diff, rclass
    version 16
    local n_before = 0$DW_WARN_N
    syntax , CURrent(string) [ PREVious(string) INPutskey(string) noWARN ]
    if "`inputskey'" == "" local inputskey "inputs"
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")

    * The current run must have a sidecar.
    quietly dw_provenance_read `"`current'"', inputskey(`inputskey')
    if r(found) != 1 {
        noi di as error `"{phang}[cso_toolkit.dw_provenance_diff] The current output has no provenance sidecar: `r(sidecar)'{p_end}"'
        noi di as error "{phang}  Fix: write the output with dw_save (without -nosidecar-) before comparing runs.{p_end}"
        error 601
    }
    local c_sha "`r(sha256)'"
    local c_has = r(has_inputs)
    local c_files `"`r(inputs_files)'"'
    local c_shas "`r(inputs_sha256)'"

    local p_found 0
    if `"`previous'"' != "" {
        quietly dw_provenance_read `"`previous'"', inputskey(`inputskey')
        local p_found = r(found)
        local p_sha "`r(sha256)'"
        local p_has = r(has_inputs)
        local p_files `"`r(inputs_files)'"'
        local p_shas "`r(inputs_sha256)'"
    }

    local added ""
    local removed ""
    local changed ""
    local same_inputs = .
    local same_output = .
    return local current_sha256 "`c_sha'"

    if !`p_found' {
        local status "first_run"
        if `verbose' noi di as txt "{pstd}dw_provenance_diff: first run: no previous provenance to compare with{p_end}"
    }
    else {
        return local previous_sha256 "`p_sha'"
        local same_output = ("`p_sha'" == "`c_sha'" & "`c_sha'" != "")
        if `debug' noi di as txt `"{pstd}dw_provenance_diff: previous sha=`p_sha' | current sha=`c_sha' | `inputskey' prev/curr=`: word count `p_files''/`: word count `c_files''{p_end}"'
        if !`p_has' | !`c_has' {
            local status "no_input_record"
            local how = cond(`same_output', "byte-identical", "different")
            if `verbose' noi di as txt `"{pstd}dw_provenance_diff: a sidecar has no '`inputskey'' record, so only the outputs were compared: `how'{p_end}"'
        }
        else {
            * Added and removed by name; changed: in both, another SHA-256.
            * The lists keep the current run's order, as R and Python do.
            local added : list c_files - p_files
            local removed : list p_files - c_files
            local common : list c_files & p_files
            foreach f of local common {
                local ic : list posof `"`f'"' in c_files
                local ip : list posof `"`f'"' in p_files
                if "`: word `ic' of `c_shas''" != "`: word `ip' of `p_shas''" {
                    if strpos(`"`f'"', " ") local changed `"`changed' "`f'""'
                    else local changed `"`changed' `f'"'
                }
            }
            local changed : list retokenize changed
            local same_inputs = (`"`added'`removed'`changed'"' == "")
            if `same_inputs' & `same_output' {
                local status "reproduced"
                if `verbose' noi di as txt "{pstd}dw_provenance_diff: reproduced: same inputs (SHA-256) and a byte-identical output{p_end}"
            }
            else if `same_inputs' {
                local status "output_changed"
                if "`warn'" == "" {
                    local a = substr("`p_sha'", 1, 12)
                    local b = substr("`c_sha'", 1, 12)
                    _dw_warn PROVENANCE_OUTPUT_CHANGED, fn(dw_provenance_diff) ///
                        message("Same inputs as the previous run but a different output (SHA-256 `a' -> `b').") ///
                        why("the code or the environment changed between the two runs.") ///
                        fix("if the change is intended, record it (commit, NEWS); otherwise run dw_compare on the two outputs to find the records that moved.")
                }
            }
            else {
                local status "inputs_changed"
                if `verbose' {
                    noi di as txt "{pstd}dw_provenance_diff: inputs changed since the previous run:{p_end}"
                    if `"`added'"' != "" noi di as txt `"{pstd}  added:   `added'{p_end}"'
                    if `"`removed'"' != "" noi di as txt `"{pstd}  removed: `removed'{p_end}"'
                    if `"`changed'"' != "" noi di as txt `"{pstd}  changed: `changed'{p_end}"'
                }
            }
        }
    }

    return local status "`status'"
    return scalar same_inputs = `same_inputs'
    return scalar same_output = `same_output'
    return local inputs_added `"`added'"'
    return local inputs_removed `"`removed'"'
    return local inputs_changed `"`changed'"'
    quietly dw_warnings, from(`n_before')
    return add
end
