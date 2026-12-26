*! test_config_user_block.do -- dw_load_config reads the user's block (#180).
*
* user_config.yml nests each person's settings under their user name
* (DW-Production's template). dw_load_config reads that block first and
* top-level keys as a fallback, resolves dw_mode as
* dw_mode_by_project[<project>], then dw_mode, with no default, and skips
* any other block. Mirror of r/tests/testthat/test-create-profile-user-block.R
* and python/tests/test_profile_user_block.py.
*
* The toolkit has no Stata CI runner; this is a documented local gate
* (and the parity certificate's Stata driver runs on the same machine).
* Run from the repository root:
*     do stata/tests/test_config_user_block.do

version 14
clear all
run "stata/src/dw_load_config.ado"

program define _write_cfg
    * _write_cfg <file> <line> [<line> ...]: one argument per YAML line.
    gettoken f 0 : 0
    tempname fh
    file open `fh' using `"`f'"', write text replace
    while `"`0'"' != "" {
        gettoken ln 0 : 0
        file write `fh' `"`ln'"' _n
    }
    file close `fh'
end

program define _reset
    macro drop dw_mode teamsWrkData teamsRawData sandboxRoot dwZDrive root
end

tempfile cfg

* DET-01. The user block wins; top-level keys fill the gaps; other blocks are ignored.
_write_cfg "`cfg'" ///
    `"someone_else:"' `"  dw_mode: "producer""' `"  sandboxRoot: "C:/not/mine""' ///
    `"tester:"' `"  dw_mode: "reviewer""' `"  teamsWrkData: "C:/mine/wrk""' ///
    `"  sandboxRoot: "C:/mine/sandbox""' ///
    `"sandboxRoot: "C:/top/sandbox""' `"dwZDrive: Z:/"' ///
    `"datalib:"' `"  root: "Z:/datalib""' `"  dw_mode: "producer""'
_reset
dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert "$dw_mode" == "reviewer"
assert "`r(dw_mode_source)'" == "dw_mode (user block)"
assert "$teamsWrkData" == "C:/mine/wrk"
assert "$sandboxRoot" == "C:/mine/sandbox"     // the block beats the top level
assert "$dwZDrive" == "Z:/"                    // a top-level key fills the gap
assert "$root" == ""                           // datalib's keys never leak
assert "`r(user)'" == "tester" & "`r(project)'" == "proj-x"

* DET-02. dw_mode_by_project for this project beats dw_mode; other projects do not.
_write_cfg "`cfg'" ///
    `"tester:"' `"  dw_mode: "reviewer""' `"  dw_mode_by_project:"' ///
    `"    proj-x: "producer""' `"    other-repo: "reviewer""'
_reset
dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert "$dw_mode" == "producer"
assert "`r(dw_mode_source)'" == "dw_mode_by_project"
_reset
dw_load_config, filepath("`cfg'") user(tester) project(another)
assert "$dw_mode" == "reviewer"

* DET-03. The flat layout (top-level keys only) still works.
_write_cfg "`cfg'" `"dw_mode: producer"' `"teamsWrkData: "C:/flat/wrk""'
_reset
dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert "$dw_mode" == "producer" & "$teamsWrkData" == "C:/flat/wrk"
assert "`r(dw_mode_source)'" == "dw_mode (top level)"

* DET-04. A top-level dw_mode_by_project map applies when the user block has none.
_write_cfg "`cfg'" ///
    `"dw_mode_by_project:"' `"  proj-x: "producer""' `"tester:"' `"  dw_mode: "reviewer""'
_reset
dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert "$dw_mode" == "producer"

* ERR-01. No dw_mode for this user: stop (another user's block is not adopted).
_write_cfg "`cfg'" `"someone_else:"' `"  dw_mode: "producer""'
_reset
capture noisily dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert _rc == 459
assert "$dw_mode" == ""

* ERR-02. An invalid value stops too.
_write_cfg "`cfg'" `"tester:"' `"  dw_mode: "author""'
capture noisily dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert _rc == 459

* ERR-03. dw_mode_by_project given a single value stops (it must be a map).
_write_cfg "`cfg'" `"tester:"' `"  dw_mode_by_project: "producer""'
capture noisily dw_load_config, filepath("`cfg'") user(tester) project(proj-x)
assert _rc == 459

* DET-05. The default project is the name of the folder that holds .git, found
*    upward from the working folder, and its dw_mode_by_project entry wins.
local here = c(pwd)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local top = subinstr(c(tmpdir), "\", "/", .)
local top = regexr("`top'", "/$", "") + "/cso_cub_`stamp'"
capture mkdir "`top'"
capture mkdir "`top'/proj-zz"
capture mkdir "`top'/proj-zz/.git"
capture mkdir "`top'/proj-zz/sub"
quietly cd "`top'/proj-zz/sub"
_write_cfg "`cfg'" `"tester:"' `"  dw_mode: "reviewer""' ///
    `"  dw_mode_by_project:"' `"    proj-zz: "producer""'
_reset
dw_load_config, filepath("`cfg'") user(tester)
assert "`r(project)'" == "proj-zz"
assert "$dw_mode" == "producer"
quietly cd "`here'"

* INT-01. Without user(), the user is USERNAME, then LOGNAME, USER, LNAME, then
*    c(username): the sidecars' order (step 4, decision 3,
*    docs/qa-audit-2026-12-05/decisions.md). Stata reads its environment
*    once, at launch, so child_stata_user.py runs dw_load_config in a child
*    Stata started with a changed environment (Stata 16+, through Python).
if c(stata_version) >= 16 {
    _write_cfg "`cfg'" `"lgchild:"' `"  dw_mode: "reviewer""' ///
        `"uschild:"' `"  dw_mode: "producer""' `"lnchild:"' `"  dw_mode: "producer""'
    local repo9 = subinstr(c(pwd), "\", "/", .)
    local sys9 = subinstr(c(sysdir_stata), "\", "/", .)
    foreach case in "LOGNAME=lgchild USER=uschild LNAME=lnchild lgchild" ///
                    "LOGNAME= USER= LNAME=lnchild lnchild" {
        local want : word 4 of `case'
        local set : list case - want
        global cub_child_user
        version 16: python script "stata/tests/child_stata_user.py", ///
            args("`repo9'" "`cfg'" "`sys9'" "`c(edition_real)'" "USERNAME=" `set')
        if substr("$cub_child_user", 1, 5) == "SKIP:" {
            * Under sh tools/certify (CERT_SUITE set) the suite's own Stata
            * is passed as STATA_EXE, so a skip there is a failure (#320).
            local under_certify : env CERT_SUITE
            if "`under_certify'" != "" {
                display as error "check 9 skipped under certify: $cub_child_user"
                error 9
            }
            display as text "NOTE: check 9 not run: $cub_child_user"
            continue, break
        }
        display as text "check 9: `set' -> $cub_child_user"
        assert "$cub_child_user" == "`want'"
    }
}

display as result "PASS: dw_load_config reads the user block, the project override and the top-level fallback."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
