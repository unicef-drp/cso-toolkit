*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _cso_version_behind -- whether a vendored toolkit version is older than another.
*
* Internal (parity phase E6): the comparison behind cso_toolkit_check,
* cso_toolkit_diff, cso_toolkit_pull and cso_toolkit_sync (R
* .cso_version_behind(), Python _cso_version_behind()).
*
*   _cso_version_behind <pinned> <target>
*
* r(behind): 1 when <pinned> is older than <target>, 0 when the same or
* newer, . when either is not a version (e.g. inrepo). Versions compare
* numerically (0.10.0 is newer than 0.9.1); a leading v and a pre-release
* or build suffix (-rc1, +meta) are ignored, so v0.2.0-rc1 is v0.2.0.

cap program drop _cso_version_behind
program define _cso_version_behind, rclass
    version 16
    gettoken p 0 : 0
    gettoken t 0 : 0
    _cso_vendor behind `"`p'"' `"`t'"'
    return scalar behind = r(behind)
end
