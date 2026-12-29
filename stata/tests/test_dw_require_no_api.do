*! test_dw_require_no_api.do -- the reviewer-mode gate before a live API call.
*
* Mirrors the reviewer lockout tests of r/tests/testthat/test-dw_api.R and
* python/tests/test_dw_api_cache.py: in reviewer mode dw_require_no_api stops
* (r(459)) with the envelope, naming the context() when one is given; in
* producer mode, or with no mode, it passes silently and returns r(dw_mode)
* and r(context). A gate that wrongly blocked producers would stop every
* pipeline that fetches.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_require_no_api.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"

tempfile base
local lf = subinstr("`base'_api.log", "\", "/", .)

* ERR-01. reviewer mode: stops, with the envelope, Why and Fix, and the context
global dw_mode "reviewer"
_run "`lf'" dw_require_no_api, context("ed/06_pull_uis")
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_require_no_api] NETWORK_NOT_ALLOWED: Reviewer mode forbids live API calls (context: ed/06_pull_uis)."
assert "`r(found)'" == "1"
_log_has "`lf'" "Why: reviewer sessions must read frozen producer caches"
assert "`r(found)'" == "1"
_log_has "`lf'" "Fix: switch the call to dw_use() against the frozen cache"
assert "`r(found)'" == "1"

* ERR-01b. without context(), no context clause
_run "`lf'" dw_require_no_api
assert r(rc) == 459
_log_has "`lf'" "Reviewer mode forbids live API calls."
assert "`r(found)'" == "1"
_log_has "`lf'" "(context:"
assert "`r(found)'" == "0"

* DET-01. producer mode: passes silently and says so in r()
global dw_mode "producer"
global dw_apis_allowed "true"
_run "`lf'" dw_require_no_api, context("ed/06_pull_uis")
assert r(rc) == 0
_log_has "`lf'" "forbids"
assert "`r(found)'" == "0"
dw_require_no_api, context("ed/06_pull_uis")
assert "`r(dw_mode)'" == "producer"
assert "`r(context)'" == "ed/06_pull_uis"

* ERR-02. no mode set, or live calls switched off: stops (#607)
global dw_mode ""
_run "`lf'" dw_require_no_api
assert r(rc) == 459
_log_has "`lf'" "A session without dw_mode forbids live API calls."
assert "`r(found)'" == "1"
global dw_mode "producer"
global dw_apis_allowed "false"
_run "`lf'" dw_require_no_api
assert r(rc) == 459
_log_has "`lf'" "Why: a live call needs a producer's session"
assert "`r(found)'" == "1"

* ERR-03. a publisher's session stops as a reviewer's does (#604), an unknown mode with 198
global dw_mode "publisher"
global dw_apis_allowed "true"
_run "`lf'" dw_require_no_api
assert r(rc) == 459
_log_has "`lf'" "Publisher mode forbids live API calls"
assert "`r(found)'" == "1"
global dw_mode "editor"
_run "`lf'" dw_require_no_api
assert r(rc) == 198

display as result "PASS: dw_require_no_api lets a producer's session through and stops every other."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
