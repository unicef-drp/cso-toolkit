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

program define _run, rclass
    * _run <logfile> <command>: run <command> under a text log; r(rc).
    gettoken lf 0 : 0
    quietly log using "`lf'", text replace name(_ag)
    capture noisily `0'
    local rc = _rc
    quietly log close _ag
    return scalar rc = `rc'
end

program define _log_has, rclass
    * _log_has <logfile> <text>: r(found) = 1 if the log holds <text>, with
    * the log's line wraps and runs of spaces read as one space.
    args lf text
    python: import sfi; t = " ".join(open(sfi.Macro.getLocal("lf"), encoding="utf-8", errors="replace").read().replace("> ", " ").split()); sfi.Macro.setLocal("found", "1" if " ".join(sfi.Macro.getLocal("text").split()) in t else "0")
    return local found "`found'"
end

tempfile base
local lf = subinstr("`base'_api.log", "\", "/", .)

* 1. reviewer mode: stops, with the envelope, Why and Fix, and the context
global dw_mode "reviewer"
_run "`lf'" dw_require_no_api, context("ed/06_pull_uis")
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_require_no_api] Reviewer mode forbids live API calls (context: ed/06_pull_uis)."
assert "`r(found)'" == "1"
_log_has "`lf'" "Why: reviewer sessions must read frozen producer caches"
assert "`r(found)'" == "1"
_log_has "`lf'" "Fix: switch the call to dw_use() against the frozen cache"
assert "`r(found)'" == "1"

* 1b. without context(), no context clause
_run "`lf'" dw_require_no_api
assert r(rc) == 459
_log_has "`lf'" "Reviewer mode forbids live API calls."
assert "`r(found)'" == "1"
_log_has "`lf'" "(context:"
assert "`r(found)'" == "0"

* 2. producer mode: passes silently and says so in r()
global dw_mode "producer"
_run "`lf'" dw_require_no_api, context("ed/06_pull_uis")
assert r(rc) == 0
_log_has "`lf'" "forbids"
assert "`r(found)'" == "0"
dw_require_no_api, context("ed/06_pull_uis")
assert "`r(dw_mode)'" == "producer"
assert "`r(context)'" == "ed/06_pull_uis"

* 3. no mode set: passes too
global dw_mode ""
dw_require_no_api
assert "`r(dw_mode)'" == ""
assert "`r(context)'" == ""

display as result "PASS: dw_require_no_api stops reviewers with the envelope and lets producers through."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
