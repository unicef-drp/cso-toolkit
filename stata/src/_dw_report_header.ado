*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_report_header -- the header of a Markdown report: who produced the
* data, who reviewed it.
*
* Internal (#615), for dw_compare and dw_generate_markdown_report. Same
* lines as R's .dw_report_header() and Python's _report_header(). The
* producer comes from the record of the file the report is about, the
* reviewer from the session. The lines go in a quote below the title, so
* that they stay apart from the list that may follow, and so that a check
* can take them out: the rest of the report is the same for the same data.
*
*   _dw_report_header ["<file>"]
*
* Returns r(produced), r(reviewed) (empty in a producer's session) and
* r(mode), one line each.

cap program drop _dw_report_header
program define   _dw_report_header, rclass
    version 16
    args path
    local produced ""
    if `"`path'"' != "" {
        local path = subinstr(`"`path'"', "\", "/", .)
        local was_off "$DW_WARN_OFF"
        global DW_WARN_OFF 1
        capture quietly dw_provenance_read `"`path'"'
        local rc = _rc
        global DW_WARN_OFF "`was_off'"
        if !`rc' & r(found) == 1 {
            local who `"`r(user)'"'
            local at `"`r(written_at)'"'
            local lang = strtrim(`"`r(written_with_language)' `r(written_with_version)'"')
            if `"`r(written_with_language)'"' == "" local lang ""
            local kit `"`r(written_with_toolkit)'"'
            local sha `"`r(sha256)'"'
            quietly _dw_iso_ms `"`at'"'
            if !missing(r(ms)) local at = string(r(ms), "%tcCCYY-NN-DD!THH:MM:SS") + "Z"
            if `"`kit'"' != "" local kit `"cso-toolkit `kit'"'
            foreach k in who at lang kit {
                if `"``k''"' == "" continue
                local produced = cond(`"`produced'"' == "", `"``k''"', `"`produced', ``k''"')
            }
            if `"`produced'"' != "" & `"`sha'"' != "" {
                capture quietly _dw_sha256 using `"`path'"'
                if !_rc & "`r(sha256)'" != "" & lower("`r(sha256)'") != lower(`"`sha'"') {
                    local produced `"`produced' (the file has changed since this record)"'
                }
            }
        }
    }
    if `"`produced'"' == "" local produced "not recorded"
    return local produced `"> - **Produced by:** `produced'"'
    if "$dw_mode" == "reviewer" {
        _dw_current_user user
        quietly _dw_utc
        return local reviewed `"> - **Reviewed by:** `user', `r(now)'"'
    }
    if "$dw_mode" == "publisher" {
        _dw_current_user user
        quietly _dw_utc
        return local reviewed `"> - **Checked by:** `user', `r(now)'"'
    }
    return local mode `"> - **Mode:** `=cond("$dw_mode" == "", "not set", "$dw_mode")'"'
end
