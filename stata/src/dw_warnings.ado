*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_warnings -- the warnings and notes of this session that carry a code (#602).
*
*   dw_warnings [, clear from(#)]
*
* Lists them and returns them in r(): see help dw_warnings. clear also
* forgets them. from(#) leaves out the first # of the session; the commands
* that raise a warning use it to return their own.
* R and Python: dw_warnings().

cap program drop dw_warnings
program define   dw_warnings, rclass
    version 16
    syntax [, CLEAR FROM(integer 0) ]
    local n = 0$DW_WARN_N
    local fields code level function mode user language toolkit_version at message why fix path sha256 fetched_at fetched_by fetched_with
    local nw 0
    local nn 0
    local ns 0
    forvalues i = `=`from' + 1'/`n' {
        if "${DW_WARN`i'_level}" == "note" {
            local ++nn
            local at "note`nn'"
            local ncodes "`ncodes' ${DW_WARN`i'_code}"
        }
        else if "${DW_WARN`i'_level}" == "stop" {
            local ++ns
            local at "stop`ns'"
            local scodes "`scodes' ${DW_WARN`i'_code}"
        }
        else {
            local ++nw
            local at "warning`nw'"
            local wcodes "`wcodes' ${DW_WARN`i'_code}"
        }
        * In Mata and with macval(): a URL in the text can hold a dollar sign,
        * which another expansion would take for a global.
        foreach k of local fields {
            mata: st_local("field", st_global("DW_WARN`i'_`k'"))
            return local `at'_`k' `"`macval(field)'"'
        }
        mata: st_local("field", st_global("DW_WARN`i'_message"))
        noi di as text `"{phang}${DW_WARN`i'_at}  ${DW_WARN`i'_level}  ${DW_WARN`i'_code}  ${DW_WARN`i'_function}: `macval(field)'{p_end}"'
    }
    if `nw' + `nn' + `ns' == 0 noi di as text "{phang}No warning or note with a code.{p_end}"
    if "`clear'" != "" {
        forvalues i = 1/`n' {
            foreach k of local fields {
                global DW_WARN`i'_`k'
            }
        }
        global DW_WARN_N
    }
    return local stop_codes = strtrim("`scodes'")
    return local note_codes = strtrim("`ncodes'")
    return local warning_codes = strtrim("`wcodes'")
    return scalar n_stops = `ns'
    return scalar n_notes = `nn'
    return scalar n_warnings = `nw'
end
