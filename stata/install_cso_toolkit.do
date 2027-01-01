*! install_cso_toolkit.do -- installs the cso-toolkit Stata commands, their internal files and their help files.
*
* One line installs a release. Put the same release in the address as you want
* installed; this file installs the release it belongs to:
*     do "https://raw.githubusercontent.com/unicef-drp/cso-toolkit/vX.Y.Z/stata/install_cso_toolkit.do"
* To install from a folder instead, such as the stata/ folder of a clone, name it:
*     do "C:/Github/myados/cso-toolkit/stata/install_cso_toolkit.do" "C:/Github/myados/cso-toolkit/stata"
*
* The toolkit is three packages because Stata takes at most 100 files in one.
* The files go to your PLUS folder, or to the folder set with -net set ado-, and
* replace an earlier installation there.
* For a project that must run again with the same code, copy the files into the
* project instead: stata/README.md, option B.

version 16
args from
local release "v0.25.2"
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

* The folder they went to: PLUS, or the one set with -net set ado-. Only the
* screen output of -net query- names it, so it is read from a log.
tempfile q
tempname fh
local ls = c(linesize)
set linesize 255
quietly log using "`q'", text replace name(_cso_install)
net query
quietly log close _cso_install
set linesize `ls'
local dest ""
local on 0
file open `fh' using "`q'", read text
file read `fh' line
while r(eof) == 0 {
    if substr(`"`macval(line)'"', 1, 4) == "ado " {
        local dest = strtrim(substr(`"`macval(line)'"', 5, .))
        local on 1
    }
    else if `on' & substr(`"`macval(line)'"', 1, 2) == "> " local dest = `"`macval(dest)'"' + substr(`"`macval(line)'"', 3, .)
    else local on 0
    file read `fh' line
}
file close `fh'
local dest = subinstr(`"`macval(dest)'"', "\", "/", .)
if substr(`"`dest'"', 1, 1) == "(" local dest = subinstr(c(pwd), "\", "/", .)
if substr(`"`dest'"', -1, 1) == "/" local dest = substr(`"`dest'"', 1, strlen(`"`dest'"') - 1)
capture confirm file `"`dest'/d/dw_toolkit_version.ado"'
local known = _rc == 0
if `known' display as result `"cso-toolkit is installed: three packages, in `dest'"'
else display as result "cso-toolkit is installed: three packages, in the folder that net query shows"

* Stata may not look in that folder, or may find another copy first.
capture quietly findfile dw_toolkit_version.ado
if _rc {
    display as text "note: Stata does not look for commands in that folder. Add it to the adopath, now and in your profile.do:"
    if `known' display as text `"      adopath ++ "`dest'""'
}
else if `known' {
    local found = subinstr("`r(fn)'", "\", "/", .)
    local same = `"`found'"' == `"`dest'/d/dw_toolkit_version.ado"'
    if c(os) == "Windows" local same = lower(`"`found'"') == lower(`"`dest'/d/dw_toolkit_version.ado"')
    if !`same' {
        display as text `"note: Stata finds another copy of the toolkit first: `found'"'
        display as text "      That copy runs, not the one just installed."
    }
}
display as text "If you used the toolkit earlier in this session, type {bf:discard}, so that Stata reads the new files."
display as text "To see the release: {bf:dw_toolkit_version}"
