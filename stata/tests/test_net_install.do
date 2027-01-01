*! test_net_install.do -- does net install copy every command, helper and help file, and do the copies work?
*
* The other suites run stata/src/ from this checkout. This one installs the
* packages of stata/ into an empty folder and uses only what arrived there.
* Up to v0.25.1 the one package listed 171 files, more than the 100 that Stata
* takes, and net install stopped with "package file too long", r(640).
* tools/check_names.py checks the lists; this suite checks the installation.
* Your own PLUS folder is not touched.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_net_install.do

version 16

* The checks change the adopath, PLUS, the folder of net install and the line
* size. So the file calls itself for the checks, and then puts the four back as
* this session had them, also when a check fails. Only the screen output of
* -net query- names the folder of net install, so it is read from a log.
* The data and the toolkit's globals are cleared, as in every suite.
if "`1'" != "checks" {
    local plus "`c(sysdir_plus)'"
    local ado `"$S_ADO"'
    local ls = c(linesize)
    foreach when in before after {
        set linesize 255
        tempfile q
        quietly log using "`q'", text replace name(_cso_tnet)
        net query
        quietly log close _cso_tnet
        set linesize `ls'
        * A long path goes on in lines that start with "> ".
        mata: q = cat("`q'"); i = selectindex(substr(q, 1, 4) :== "ado ")[1]; at = strtrim(substr(q[i], 5, .))
        mata: while (substr(q[++i], 1, 2) == "> ") at = at + substr(q[i], 3, .)
        mata: st_local("`when'", subinstr(at, "\", "/"))
        mata: mata drop q i at
        if "`when'" == "before" {
            capture noisily do "stata/tests/test_net_install.do" checks
            local rc = _rc
            set linesize `ls'
            sysdir set PLUS "`plus'"
            global S_ADO `"`ado'"'
            if "`before'" == subinstr("`plus'", "\", "/", .) net set ado PLUS
            else net set ado "`=regexr("`before'", "/$", "")'"
        }
    }
    if !`rc' assert "`after'" == "`before'"
    exit `rc'
}

clear all
local repo = subinstr(c(pwd), "\", "/", .)
local src "`repo'/stata/src"
local d = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_net_`stamp'"
mkdir "`d'"
mkdir "`d'/plus"
mkdir "`d'/out"
sysdir set PLUS "`d'/plus"
* Stata's own folder and the new one only: another suite leaves stata/src first on the adopath.
global S_ADO "BASE;PLUS"
* Also when the session has sent net install elsewhere with -net set ado-.
net set ado PLUS
foreach g in dw_mode dw_verbose dw_debug teamsWrkData teamsRawData dwMetaData ///
    teamsWrkDataCanonical teamsRawDataCanonical teamsFolderCanonical dwZDrive dw_z_available {
    global `g' ""
}
local PKGS cso_toolkit cso_toolkit_helpers cso_toolkit_help

* SMOKE-01. Does install_cso_toolkit.do install the packages, and a second time over the first?
do "stata/install_cso_toolkit.do" "`repo'/stata"
do "stata/install_cso_toolkit.do" "`repo'/stata"

* META-01. Does stata.toc offer these three packages and no other?
mata:
toc = cat("stata/stata.toc")
toc = select(toc, substr(toc, 1, 2) :== "p ")
st_local("offered", invtokens(sort(substr(toc, 3, strpos(substr(toc, 3, .), " ") :- 1), 1)'))
end
local want : list sort PKGS
assert "`offered'" == "`want'"

* DATA-01. Is every .ado and .sthlp file of stata/src installed, with the same lines?
local n 0
foreach ext in ado sthlp {
    local files : dir "`src'" files "*.`ext'", respectcase
    foreach f of local files {
        local to "`d'/plus/`=lower(substr("`f'", 1, 1))'/`f'"
        confirm file "`to'"
        mata: st_local("same", strofreal(cat(st_local("src") + "/" + st_local("f")) == cat(st_local("to"))))
        if !`same' {
            display as error "the installed copy differs: `f'"
            exit 9
        }
        local ++n
    }
}
assert `n' > 100

* INT-01. Do the installed commands run, with no other copy of the toolkit on the adopath?
foreach c in dw_toolkit_version dw_save dw_use _dw_homes {
    quietly findfile `c'.ado
    local at = subinstr("`r(fn)'", "\", "/", .)
    assert strpos("`at'", "`d'/plus/") == 1
}
quietly findfile dw_save.sthlp
quietly dw_toolkit_version
local v "`r(version)'"
foreach p of local PKGS {
    mata: st_local("ok", strofreal(anyof(cat("stata/" + st_local("p") + ".pkg"), "d Version: " + st_local("v"))))
    assert `ok'
}
quietly set obs 3
quietly generate id = _n
quietly generate x = id / 4
dw_save, filename(installed) path("`d'/out") idvars(id)
clear
dw_use, filename(installed) path("`d'/out")
assert _N == 3 & x == id / 4

* The log of a do-file repeats its lines, so each text looked for below holds a
* value that only the message has: a folder in place of the macro's name.
run "`repo'/stata/tests/_helpers.do"
set linesize 255

* ERR-01. Does the do-file stop, and name the package, when the folder has no packages?
_run "`d'/empty.log" do "stata/install_cso_toolkit.do" "`d'/out"
assert r(rc) != 0
_log_has "`d'/empty.log" "the package cso_toolkit was not installed from `d'/out"
assert "`r(found)'" == "1"

* ERR-02. Does it say so when another copy comes first on the adopath, and only then?
local says "another copy of the toolkit first: `d'/other/dw_toolkit_version.ado"
_run "`d'/alone.log" do "stata/install_cso_toolkit.do" "`repo'/stata"
assert r(rc) == 0
_log_has "`d'/alone.log" "another copy of the toolkit first: `d'"
assert "`r(found)'" == "0"
mkdir "`d'/other"
copy "`src'/dw_toolkit_version.ado" "`d'/other/dw_toolkit_version.ado"
adopath ++ "`d'/other"
_run "`d'/other.log" do "stata/install_cso_toolkit.do" "`repo'/stata"
assert r(rc) == 0
_log_has "`d'/other.log" "`says'"
assert "`r(found)'" == "1"
adopath - "`d'/other"

* ERR-03. After net set ado, does it name that folder, and say so when Stata does not look there?
mkdir "`d'/my ado"
net set ado "`d'/my ado"
sysdir set PLUS "`d'/out"
_run "`d'/away.log" do "stata/install_cso_toolkit.do" "`repo'/stata"
assert r(rc) == 0
confirm file "`d'/my ado/d/dw_save.ado"
_log_has "`d'/away.log" "three packages, in `d'/my ado"
assert "`r(found)'" == "1"
_log_has "`d'/away.log" `"adopath ++ "`d'/my ado"'
assert "`r(found)'" == "1"
adopath ++ "`d'/my ado"
_run "`d'/there.log" do "stata/install_cso_toolkit.do" "`repo'/stata"
assert r(rc) == 0
_log_has "`d'/there.log" "three packages, in `d'/my ado"
assert "`r(found)'" == "1"
_log_has "`d'/there.log" `"adopath ++ "`d'"'
assert "`r(found)'" == "0"
_log_has "`d'/there.log" "another copy of the toolkit first: `d'"
assert "`r(found)'" == "0"

display as result "PASS: net install."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
