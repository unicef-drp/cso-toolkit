*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* cso_toolkit_pull -- refresh the vendored files to a cso-toolkit release.
*
*   cso_toolkit_pull <tag> [, dryrun noconfirm allowdowngrade toolkitsource(<clone>)]
*
* Stata's cso_toolkit_pull() (r/R/cso_toolkit_sync.R,
* python/src/cso_toolkit_sync.py). See help cso_toolkit_pull.

cap program drop cso_toolkit_pull
program define cso_toolkit_pull, rclass
    version 16
    syntax [anything(name=tag)] [, DRYrun noCONFirm ALLOWdowngrade TOOLKITsource(string)]
    local tag `tag'
    _cso_vendor pull, tag(`"`tag'"') toolkitsource(`"`toolkitsource'"') `dryrun' ///
        confirm(`=("`confirm'" == "")') `allowdowngrade'
    return add
end
