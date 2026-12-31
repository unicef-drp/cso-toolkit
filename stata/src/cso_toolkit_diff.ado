*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* cso_toolkit_diff -- compare the vendored files with a cso-toolkit release.
*
*   cso_toolkit_diff [<tag>] [, toolkitsource(<clone>)]
*
* Stata's cso_toolkit_diff() (r/R/cso_toolkit_sync.R,
* python/src/cso_toolkit_sync.py). See help cso_toolkit_diff.

cap program drop cso_toolkit_diff
program define cso_toolkit_diff, rclass
    version 16
    syntax [anything(name=tag)] [, TOOLKITsource(string)]
    local tag `tag'
    _cso_vendor diff, tag(`"`tag'"') toolkitsource(`"`toolkitsource'"')
    return add
end
