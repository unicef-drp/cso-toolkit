*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* cso_toolkit_check -- is the vendored cso-toolkit behind a target or upstream?
*
*   cso_toolkit_check [<tag>] [, noquiet]
*
* Stata's cso_toolkit_check() (r/R/cso_toolkit_sync.R,
* python/src/cso_toolkit_sync.py). See help cso_toolkit_check.

cap program drop cso_toolkit_check
program define cso_toolkit_check, rclass
    version 16
    syntax [anything(name=tag)] [, noQUIet]
    local tag `tag'
    _cso_vendor check, tag(`"`tag'"') quiet(`=("`quiet'" == "")')
    return add
end
