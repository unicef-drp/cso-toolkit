*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_default_unicef_allowlist -- the default remote-URL freeze allowlist.
*
* Stata sibling of R/Python dw_default_unicef_allowlist(): the two patterns
* matching unicef-drp GitHub raw and repository URLs over https. dw_use
* reads a URL only when it matches a pattern in $dw_url_allowlist (a list
* of quoted patterns; empty means no URL is read).
*
*   dw_default_unicef_allowlist [, set]
*
* set puts the two patterns in $dw_url_allowlist (replacing it); extend it
* with more quoted patterns after. Returns r(patterns) (the quoted list),
* r(pattern1), r(pattern2) and r(n).

cap program drop dw_default_unicef_allowlist
program define   dw_default_unicef_allowlist, rclass
    version 16
    syntax [, SET ]
    local p1 "^https://raw\.githubusercontent\.com/unicef-drp/"
    local p2 "^https://github\.com/unicef-drp/"
    if "`set'" != "" global dw_url_allowlist `""`p1'" "`p2'""'
    return scalar n = 2
    return local pattern2 "`p2'"
    return local pattern1 "`p1'"
    return local patterns `""`p1'" "`p2'""'
end
