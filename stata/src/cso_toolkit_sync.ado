*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* cso_toolkit_sync -- update the vendored cso-toolkit in one call.
*
*   cso_toolkit_sync [<tag>] [, dryrun noconfirm toolkitsource(<clone>)]
*
* Stata's cso_toolkit_sync() (r/R/cso_toolkit_sync.R,
* python/src/cso_toolkit_sync.py). See help cso_toolkit_sync.

cap program drop cso_toolkit_sync
program define cso_toolkit_sync, rclass
    version 16
    syntax [anything(name=tag)] [, DRYrun noCONFirm TOOLKITsource(string)]
    local tag `tag'
    _cso_vendor sync, tag(`"`tag'"') toolkitsource(`"`toolkitsource'"') `dryrun' ///
        confirm(`=("`confirm'" == "")')
    return add
end
