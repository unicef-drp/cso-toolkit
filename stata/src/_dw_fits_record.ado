*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_fits_record -- is a file the one its record describes?
*
*   _dw_fits_record "<file>", sha(<SHA-256 of the file>) record(<record>)
*
* Internal: .dw_fits_record() in R, _fits_record() in Python (issue 679).
* r(fits): yes; same content, an Excel file whose packaging changed, as
* SharePoint does on upload; no; or not known, when one side has no checksum.
* r(judged): 0 for an Office file whose record has no checksum of the
* content: another SHA-256 then says nothing about its data.

cap program drop _dw_fits_record
program define _dw_fits_record, rclass
    version 16
    syntax anything(name=file id="file"), RECORD(string) [SHA(string)]
    local file `file'
    local said ""
    local content ""
    capture quietly _dw_json using `"`record'"', keys(sha256 content_sha256) any
    if !_rc {
        if "`r(t1)'" == "string" local said = lower(`"`r(v1)'"')
        if "`r(t2)'" == "string" local content = lower(`"`r(v2)'"')
    }
    local workbook = ustrregexm(`"`file'"', "[.]xls[xm]$", 1)
    local office = ustrregexm(`"`file'"', "[.](xls[xmb]?|doc[xm]?|ppt[xm]?)$", 1)
    if !`workbook' local content ""
    return scalar judged = !`office' | "`content'" != ""
    if `"`said'"' == "" | "`sha'" == "" {
        return local fits "not known"
        exit
    }
    if `"`said'"' == lower("`sha'") {
        return local fits "yes"
        exit
    }
    if `"`content'"' != "" {
        quietly _dw_content_sha256 using `"`file'"'
        if "`r(sha256)'" == `"`content'"' {
            return local fits "same content"
            exit
        }
    }
    return local fits "no"
end
