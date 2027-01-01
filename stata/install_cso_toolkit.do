*! install_cso_toolkit.do -- installs the cso-toolkit Stata commands, their internal files and their help files.
*
* One line installs a release. Put the same release in the address as you want
* installed; this file installs the release it belongs to:
*     do "https://raw.githubusercontent.com/unicef-drp/cso-toolkit/vX.Y.Z/stata/install_cso_toolkit.do"
* To install from a folder instead, such as the stata/ folder of a clone, name it:
*     do "C:/Github/myados/cso-toolkit/stata/install_cso_toolkit.do" "C:/Github/myados/cso-toolkit/stata"
*
* The toolkit is three packages because Stata takes at most 100 files in one.
* The files go to your PLUS folder and replace an earlier installation there.
* For a project that must run again with the same code, copy the files into the
* project instead: stata/README.md, option B.

version 16
args from
local release "v0.25.1"
if `"`from'"' == "" local from "https://raw.githubusercontent.com/unicef-drp/cso-toolkit/`release'/stata"

foreach p in cso_toolkit cso_toolkit_helpers cso_toolkit_help {
    capture noisily net install `p', from(`"`from'"') replace
    if _rc {
        local rc = _rc
        display as error `"[cso_toolkit.install] the package `p' was not installed from `from'"'
        display as error "  Why: net install stopped with r(`rc'); its message is above. The commands need all three packages."
        display as error "  Fix: check the address and the connection, and run this do-file again. Or copy the files: stata/README.md, option B."
        exit `rc'
    }
}

* Another copy can come first on the adopath, and Stata would then run that one.
local plus = subinstr("`c(sysdir_plus)'", "\", "/", .)
quietly findfile dw_toolkit_version.ado
local found = subinstr("`r(fn)'", "\", "/", .)
if strpos(lower("`found'"), lower("`plus'")) != 1 {
    display as text "note: Stata finds another copy of the toolkit first: `found'"
    display as text "      That copy runs, not the one just installed in `plus'"
}
display as result "cso-toolkit is installed: three packages, in `plus'"
display as text "If you used the toolkit earlier in this session, type {bf:discard}, so that Stata reads the new files."
display as text "To see the release: {bf:dw_toolkit_version}"
