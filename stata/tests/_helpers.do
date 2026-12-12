*! _helpers.do -- the programs the Stata suites share, and the fixture folder.
*
* A suite runs it after -clear all- (which drops programs) and after setting
* the adopath:
*     run "`repo'/stata/tests/_helpers.do"
* It is not a suite: tools/certify runs stata/tests/test_*.do only.
* Mirror: r/tests/testthat/helper-git.R, helper-fixtures.R and
* python/tests/cso_test_helpers.py.
*
* $cso_fixtures   the shared synthetic fixtures, conformance/fixtures/
*                 (conformance/fixtures/manifest.json says what each is for)
* _run            run a command under a text log; r(rc)
* _log_has        whether a log holds a text, line wraps read as spaces
* _fixture        the path of one fixture; stops when it is missing

global cso_fixtures = subinstr(c(pwd), "\", "/", .) + "/conformance/fixtures"

capture program drop _run
program define _run, rclass
    * _run <logfile> <command>: run <command> under a text log; r(rc).
    gettoken lf 0 : 0
    quietly log using "`lf'", text replace name(_cso_tlog)
    capture noisily `0'
    local rc = _rc
    quietly log close _cso_tlog
    return scalar rc = `rc'
end

capture program drop _log_has
program define _log_has, rclass
    * _log_has <logfile> <text>: r(found) = 1 if the log holds <text>, with
    * the log's line wraps and runs of spaces read as one space.
    args lf text
    python: import sfi; t = " ".join(open(sfi.Macro.getLocal("lf"), encoding="utf-8", errors="replace").read().replace("> ", " ").split()); sfi.Macro.setLocal("found", "1" if " ".join(sfi.Macro.getLocal("text").split()) in t else "0")
    return local found "`found'"
end

capture program drop _fixture
program define _fixture, rclass
    * _fixture <relative path>: r(path) = the fixture's full path. A missing
    * fixture is an error, never a skip.
    args rel
    local p "$cso_fixtures/`rel'"
    capture confirm file "`p'"
    if _rc {
        display as error "fixture not found: `rel' (looked in $cso_fixtures)"
        exit 601
    }
    return local path "`p'"
end
