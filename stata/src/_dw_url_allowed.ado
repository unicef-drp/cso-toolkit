*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_url_allowed -- does a URL match a pattern in $dw_url_allowlist?
*
* Internal; the Stata sibling of R's .is_allowlisted_url() and Python's
* _is_allowlisted_url(). $dw_url_allowlist is a list of quoted regular
* expressions (Stata's Unicode regex, which reads these patterns as PCRE
* does); an empty allowlist matches nothing. Returns r(allowed) 0/1 and
* r(pattern), the first pattern that matched.
*
*   _dw_url_allowed "url"

cap program drop _dw_url_allowed
program define   _dw_url_allowed, rclass
    version 16
    args url
    local allowed 0
    local hit ""
    local allow `"$dw_url_allowlist"'
    foreach p of local allow {
        if `allowed' continue
        if ustrregexm(`"`url'"', `"`p'"') {
            local allowed 1
            local hit `"`p'"'
        }
    }
    return local pattern `"`hit'"'
    return scalar allowed = `allowed'
end
