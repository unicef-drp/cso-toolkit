*! test_recorded_identity.do -- the name the toolkit records (#261) and written_with (#600).
*
* The identity a user chose (the global CSO_USER_ID, which dw_load_config
* sets from dw_user_id in the user's block of user_config.yml), else the
* login. The parity case recorded_identity checks the sidecar and the
* multi-producer guard across languages; this suite checks the rest: every
* command that records a user, dw_load_config, and the records of a download
* and of a frozen file. Mirror: r/tests/testthat/test-recorded_identity.R.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_recorded_identity.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug CSO_USER_ID USERNAME dw_collaboration_model dw_project_file dw_session_start {
    global `g' ""
}
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso_identity_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
mkdir "`d'"
local id "Data team"
_dw_current_user login, login
assert `"`login'"' != ""

mata:
real scalar _ti_has(string scalar f, string scalar s)
{
    return(strpos(invtokens(cat(f)', char(10)), s) > 0)
}
end

*------------------------------------------------------------------
* DET-01. the login when no identity is set; the identity, trimmed, when one is; blanks count as none
*------------------------------------------------------------------
local envid : env CSO_USER_ID
if `"`envid'"' == "" {
    dw_current_user
    assert `"`r(user)'"' == `"`login'"'
    global CSO_USER_ID "   "
    dw_current_user
    assert `"`r(user)'"' == `"`login'"'
}
global CSO_USER_ID "  `id' "
dw_current_user
assert "`r(user)'" == "`id'"
_dw_current_user me, login
assert `"`me'"' == `"`login'"'

*------------------------------------------------------------------
* DET-02. a run and a download list take the identity, then the profile's $USERNAME
*------------------------------------------------------------------
global USERNAME "from_profile"
_dw_current_user me, session
assert "`me'" == "`id'"
global CSO_USER_ID ""
if `"`envid'"' == "" {
    _dw_current_user me, session
    assert "`me'" == "from_profile"
}
global USERNAME ""
global CSO_USER_ID "`id'"

*------------------------------------------------------------------
* DET-03. what the commands write names the identity, never the login
*------------------------------------------------------------------
clear
set obs 2
gen str3 c = cond(_n == 1, "AFG", "ALB")
gen y = 2019 + _n
gen str1 i = "X"
gen v = _n
quietly dw_save, filename(x.csv) path("`d'") idvars(c y) overwrite
mkdir "`d'/reports"
quietly dw_generate_markdown_report "`d'/x.csv", outputpath("`d'/reports") country(c) year(y) indicator(i) value(v)
quietly dw_profile_create proj-x, outputpath("`d'")
mkdir "`d'/proj"
mkdir "`d'/proj/.git"
quietly dw_set_collaboration multi-producer, root("`d'/proj") nobaseline
global dw_collaboration_model ""
_dw_json using "`d'/x.csv.provenance.json", keys(user written_with.language written_with.version written_with.toolkit)
assert "`r(v1)'" == "`id'" & "`r(v2)'" == "Stata" & "`r(v3)'" == strofreal(c(stata_version))
local tk "`r(v4)'"
quietly dw_toolkit_version
assert "`tk'" == "`r(version)'"
mata: st_local("n", strofreal(_ti_has(st_local("d") + "/x.csv.provenance.json", char(34) + st_local("login") + char(34))))
assert `n' == 0
mata: st_local("n", strofreal(_ti_has(st_local("d") + "/reports/x.md", st_local("id"))))
assert `n' == 1
mata: st_local("n", strofreal(_ti_has(st_local("d") + "/profile_proj-x.do", "* Author : " + st_local("id"))))
assert `n' == 1

*------------------------------------------------------------------
* DET-04. dw_provenance_read returns what wrote the file, and nothing for an older record
*------------------------------------------------------------------
quietly dw_provenance_read "`d'/x.csv"
assert "`r(written_with_language)'" == "Stata" & "`r(written_with_toolkit)'" == "`tk'" & "`r(written_with_version)'" != ""
tempname fo
file open `fo' using "`d'/old.csv.provenance.json", write text replace
file write `fo' `"{"path": "old.csv", "format": "csv", "user": "someone"}"' _n
file close `fo'
quietly dw_provenance_read "`d'/old.csv.provenance.json"
assert "`r(user)'" == "someone" & "`r(written_with_language)'" == "" & "`r(written_with_toolkit)'" == ""

*------------------------------------------------------------------
* DET-05. dw_load_config copies dw_user_id of the user's own block, unless an identity is set
*------------------------------------------------------------------
tempfile cfg
tempname fh
file open `fh' using "`cfg'", write text replace
file write `fh' "other:" _n "  dw_mode: producer" _n "  dw_user_id: Not mine" _n
file write `fh' "tester:" _n "  dw_mode: reviewer" _n `"  dw_user_id: "  `id' ""' _n "dw_user_id: Top level" _n
file close `fh'
global CSO_USER_ID ""
quietly dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert "`r(dw_user_id)'" == "`id'" & "`r(user)'" == "tester" & "$dw_mode" == "reviewer"
if `"`envid'"' == "" assert "$CSO_USER_ID" == "`id'"
global CSO_USER_ID "Set by hand"
quietly dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert "$CSO_USER_ID" == "Set by hand"
* A block without the key sets nothing.
global CSO_USER_ID ""
file open `fh' using "`cfg'", write text replace
file write `fh' "tester:" _n "  dw_mode: reviewer" _n "dw_user_id: Top level" _n
file close `fh'
quietly dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert "$CSO_USER_ID" == "" & "`r(dw_user_id)'" == ""

global dw_mode ""
display as result "PASS: the recorded identity."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
