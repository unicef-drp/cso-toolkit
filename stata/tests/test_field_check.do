*! test_field_check.do -- the field check (stata/field_check) passes here.
*
* A colleague runs that check once on another computer (#334). When the toolkit
* changes and the check does not, it fails for everybody: in v0.21.0 the times
* in records changed, and nobody saw it. Needs git; leaves no file.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_field_check.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
local d = regexr(subinstr(c(tmpdir), "\", "/", .), "/$", "")
local d "`d'/cso fc_`=string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")'"
_dw_files mkdir "`d'"

*------------------------------------------------------------------
* SMOKE-01. every item passes, and the log says so
*------------------------------------------------------------------
quietly cd "`d'"
capture noisily do "`repo'/stata/field_check/field_check.do" "`repo'/stata/src"
local rc = _rc
quietly cd "`repo'"
assert `rc' == 0
local logs : dir "`d'" files "cso_field_check_*.log"
assert `: word count `logs'' == 1
local log : word 1 of `logs'
mata: st_local("pass", strofreal(any(cat("`d'/`log'") :== "FIELD CHECK: PASS")))
mata: st_local("fail", strofreal(any(regexm(cat("`d'/`log'"), "^(FAIL|WARN) "))))
assert `pass' == 1 & `fail' == 0
erase "`d'/`log'"
rmdir "`d'"
di as result "FCHECK-01 PASS"

di as result "test_field_check.do: all checks passed"
* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
