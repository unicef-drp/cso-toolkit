*! run_tests.do -- the one entry point to the Stata suites of cso-toolkit.
*===============================================================================
* stata/qa/run_tests.do
*-------------------------------------------------------------------------------
* From the repository root:
*
*   do stata/qa/run_tests.do              run every suite, append test_history.txt
*   do stata/qa/run_tests.do dw_review    run one suite (the history is not touched)
*   do stata/qa/run_tests.do LIST         print the suites and what each asks
*
* In batch, on Windows:   "<StataMP-64.exe>" /e do stata/qa/run_tests.do
*           elsewhere:    stata-mp -b do stata/qa/run_tests.do
*
* WHAT IT RUNS
*
* Every stata/tests/test_*.do, found by listing the folder: the rule
* sh tools/certify uses, so a new suite cannot be left out of either. The
* suites are not rewritten or copied here; this file runs them and reports.
*
* HOW IT DECIDES (the certificate's evidence, conformance/certify.py)
*
*   1. Each suite runs in a batch Stata of its own. A suite starts with
*      -clear all- and expects a new session; what one suite leaves behind
*      cannot reach the next.
*   2. A wrapper runs the suite under -capture- and then writes
*      <suite>.result: the return code, and whether the suite's last line,
*      -global cert_suite_done 1-, ran. Only execution can write that file.
*      The log is never read for a verdict: it echoes every line it reads, so
*      "PASS" reaches it from a comment or from a branch that did not run.
*   3. A suite is green only with return code 0 AND the last line reached. No
*      result file means Stata stopped before the wrapper's last lines: red.
*   4. The result and the log of the run before are erased before a suite
*      starts, so an old file is never read as this run's.
*
* WHAT IT RECORDS
*
* A full run appends one stanza to stata/qa/test_history.txt, red runs as
* well as green: date, times, branch, commit, whether tracked files had
* changes, toolkit version, Stata, and a line per suite. A run of one suite
* is not a record of the suites and appends nothing.
*
* The parity certificate (sh tools/certify --record) stays the gate of a
* release: it also runs these suites and ties the result to the content of
* the source. This runner is the Stata-only way to the same verdict, and the
* history is its readable record. See stata/qa/TESTING_GUIDE.md.
*
* SETTINGS
*
*   global cso_qa_stata "<path>"   the Stata to start; otherwise the
*                                  environment variable STATA_EXE; otherwise
*                                  the Stata that runs this file.
*===============================================================================

version 16
set more off

local repo = subinstr(`"`c(pwd)'"', "\", "/", .)
capture confirm file "`repo'/stata/qa/run_tests.do"
if _rc {
    display as error "run_tests.do: run it from the repository root (do stata/qa/run_tests.do)"
    exit 601
}
local qa    "`repo'/stata/qa"
local logs  "`qa'/logs"
local tests "`repo'/stata/tests"

*-- the readers ----------------------------------------------------------------
* In Mata: a suite's source and a log hold quotes and backquotes, which a
* macro-expanded string expression would read as syntax.
capture mata: mata drop csoqa_about()
capture mata: mata drop csoqa_asserts()
capture mata: mata drop csoqa_result()
capture mata: mata drop csoqa_line1()
mata:
// what a suite asks: its first line after " -- ", and the "*! " lines that
// continue it
void csoqa_about(string scalar path)
{
    string colvector L
    string scalar    s, a
    real scalar      p, i

    L = cat(path, 1, 6)
    s = (rows(L) ? L[1] : "")
    p = strpos(s, " -- ")
    a = (p ? strtrim(substr(s, p + 4, .)) : "")
    for (i = 2; i <= rows(L); i++) {
        if (a == "" | substr(L[i], 1, 3) != "*! ") break
        a = a + " " + strtrim(substr(L[i], 4, .))
    }
    st_local("about", a)
}
// the assert statements in a suite's source (comment lines left out)
void csoqa_asserts(string scalar path)
{
    string colvector L
    string scalar    s
    real scalar      i, n

    L = cat(path)
    n = 0
    for (i = 1; i <= rows(L); i++) {
        s = strtrim(subinstr(L[i], char(9), " "))
        if (substr(s, 1, 1) == "*" | substr(s, 1, 2) == "//") continue
        if (regexm(s, "(^| )assert ")) n = n + 1
    }
    st_local("s_asserts", strofreal(n))
}
// the wrapper's result file: "rc <n> done <1 or nothing>"
void csoqa_result(string scalar path)
{
    string colvector L
    string rowvector t

    st_local("s_has", "0")
    st_local("s_rc", "")
    st_local("s_done", "0")
    if (!fileexists(path)) return
    L = cat(path)
    if (rows(L) == 0) return
    t = tokens(L[1])
    if (cols(t) < 3) return
    if (t[1] != "rc" | t[3] != "done") return
    st_local("s_has", "1")
    st_local("s_rc", t[2])
    st_local("s_done", ((cols(t) >= 4 ? t[4] : "") == "1" ? "1" : "0"))
}
// the first line of a file into a local; "" when there is none
void csoqa_line1(string scalar path, string scalar name)
{
    string colvector L

    st_local(name, "")
    if (!fileexists(path)) return
    L = cat(path, 1, 1)
    if (rows(L)) st_local(name, strtrim(L[1]))
}
end

*-- the suites: every stata/tests/test_*.do ------------------------------------
local files : dir "`tests'" files "test_*.do", respectcase
local files : list sort files
local n_all : word count `files'
if `n_all' == 0 {
    display as error "run_tests.do: no suite found in `tests'"
    exit 601
}

*-- mode -----------------------------------------------------------------------
* Anything that is not LIST is a suite's name, with or without test_ and .do.
* A name that matches nothing stops the run; it never means "run them all".
local target = trim(`"`0'"')
if upper(`"`target'"') == "LIST" local target "LIST"
else {
    local target = lower(`"`target'"')
    if substr(`"`target'"', -3, 3) == ".do"   local target = substr(`"`target'"', 1, strlen(`"`target'"') - 3)
    if substr(`"`target'"', 1, 5)  == "test_" local target = substr(`"`target'"', 6, .)
}

if "`target'" == "LIST" {
    display as text _n "{hline 78}"
    display as text "cso-toolkit: the Stata suites (stata/tests/)"
    display as text "{hline 78}"
    foreach f of local files {
        local nm = substr("`f'", 6, strlen("`f'") - 8)
        mata: csoqa_about("`tests'/`f'")
        mata: csoqa_asserts("`tests'/`f'")
        display as result "  `nm'"
        display as text `"      `about'"'
        display as text "      stata/tests/`f', `s_asserts' assert statements"
    }
    display as text ""
    display as text "  do stata/qa/run_tests.do <name>   run one suite"
    display as text "  do stata/qa/run_tests.do          run all, and append stata/qa/test_history.txt"
    display as text "{hline 78}"
    exit 0
}

if "`target'" != "" {
    local hit 0
    foreach f of local files {
        if "`f'" == "test_`target'.do" local hit 1
    }
    if !`hit' {
        display as error "run_tests.do: no suite named `target' (stata/tests/test_`target'.do)"
        display as error "to see the suites: do stata/qa/run_tests.do LIST"
        exit 198
    }
}

*-- the Stata that runs a suite ------------------------------------------------
local exe `"$cso_qa_stata"'
if `"`exe'"' == "" local exe : env STATA_EXE
if `"`exe'"' == "" {
    local ed "`c(edition_real)'"
    if "`ed'" == "" {
        local ed "IC"
        if c(SE) == 1 local ed "SE"
        if c(MP) == 1 local ed "MP"
    }
    if "`c(os)'" == "Windows" local exe "`c(sysdir_stata)'Stata`ed'-64.exe"
    else {
        local exe "`c(sysdir_stata)'stata"
        if "`ed'" == "SE" local exe "`c(sysdir_stata)'stata-se"
        if "`ed'" == "MP" local exe "`c(sysdir_stata)'stata-mp"
    }
}
local exe = subinstr(`"`exe'"', "\", "/", .)
capture confirm file `"`exe'"'
if _rc {
    display as error `"run_tests.do: no Stata at `exe'"'
    display as error `"name the one to start:  global cso_qa_stata "<path to the Stata program>""'
    exit 601
}

*-- what is being tested -------------------------------------------------------
capture mkdir "`logs'"

* The toolkit's version, from the package file (tools/check_versions.py keeps
* that line in step with every other stamp).
local tkver "(unknown)"
capture {
    tempname ph
    file open `ph' using "`repo'/stata/cso_toolkit.pkg", read text
    file read `ph' pline
    while r(eof) == 0 {
        if substr(`"`macval(pline)'"', 1, 11) == "d Version: " {
            local tkver = trim(substr(`"`macval(pline)'"', 12, .))
        }
        file read `ph' pline
    }
    file close `ph'
}

* Branch, commit, and whether a tracked file differs from the commit. The
* history file is left out of that question: this runner changes it.
local branch "(unknown)"
local commit "(unknown)"
local dirty  "(unknown)"
tempfile gout
capture {
    shell git -C "`repo'" rev-parse --abbrev-ref HEAD > "`gout'" 2>&1
    mata: csoqa_line1("`gout'", "g1")
    if `"`g1'"' != "" & strpos(`"`g1'"', " ") == 0 local branch `"`g1'"'
    shell git -C "`repo'" rev-parse HEAD > "`gout'" 2>&1
    mata: csoqa_line1("`gout'", "g2")
    if strlen(`"`g2'"') == 40 & strpos(`"`g2'"', " ") == 0 {
        local commit `"`g2'"'
        shell git -C "`repo'" status --porcelain --untracked-files=no -- . ":(exclude)stata/qa/test_history.txt" > "`gout'" 2>&1
        mata: csoqa_line1("`gout'", "g3")
        local dirty = cond(`"`g3'"' == "", "no", "yes")
    }
}

local start_date = c(current_date)
local start_time = c(current_time)
local t_start = clock("`start_date' `start_time'", "DMYhms")

display as text _n "{hline 78}"
display as text "cso-toolkit: the Stata suites"
display as text "{hline 78}"
display as text "  repository : `repo'"
display as text "  toolkit    : `tkver'"
display as text "  branch     : `branch'"
display as text "  commit     : `commit'   changes in tracked files: `dirty'"
display as text "  Stata      : `c(stata_version)' `c(edition_real)' (`c(os)')"
display as text `"  runs with  : `exe'"'
display as text "  started    : `start_date' `start_time'"
if "`target'" != "" display as text "  suite      : `target'"
display as text "{hline 78}"

*===============================================================================
* RUN
*===============================================================================
local n_suite = 0
local n_green = 0
local n_red   = 0
local asserts = 0
local failed  ""
local summary ""

foreach f of local files {
    local stem = substr("`f'", 1, strlen("`f'") - 3)
    local nm   = substr("`stem'", 6, .)
    if "`target'" != "" & "`target'" != "`nm'" continue

    local n_suite = `n_suite' + 1
    local wrap   "`logs'/`stem'.do"
    local result "`logs'/`stem'.result"
    local slog   "`logs'/`stem'.log"

    * What the run before left is erased first: an old result or log must
    * never be read as this run's.
    capture erase "`result'"
    capture erase "`slog'"

    * The wrapper. Its last three lines run whatever the suite did, and only
    * they write the result.
    tempname wh
    file open `wh' using "`wrap'", write text replace
    file write `wh' "* written by stata/qa/run_tests.do; runs one suite and records its result" _n
    file write `wh' "global cert_suite_done" _n
    file write `wh' `"cd "`repo'""' _n
    file write `wh' `"capture noisily do "`tests'/`f'""' _n
    file write `wh' `"file open csoqa_fh using "`result'", write text replace"' _n
    file write `wh' `"file write csoqa_fh "rc " (string(_rc)) " done \$cert_suite_done" _n"' _n
    file write `wh' "file close csoqa_fh" _n
    file close `wh'

    display as text _n "SUITE `nm'  (stata/tests/`f') ..."
    local t0 = clock("`c(current_date)' `c(current_time)'", "DMYhms")

    * A batch Stata of its own, started in logs/ so that its log is
    * logs/<suite>.log. CERT_SUITE and STATA_EXE are what sh tools/certify
    * sets: a suite that starts a child Stata uses this one, and may not skip.
    quietly cd "`logs'"
    if "`c(os)'" == "Windows" {
        local exe_w = subinstr(`"`exe'"', "/", "\", .)
        capture noisily shell set "CERT_SUITE=1"&& set "PYTHONUTF8=1"&& set "STATA_EXE=`exe'"&& "`exe_w'" /e do "`wrap'"
    }
    else {
        capture noisily shell CERT_SUITE=1 PYTHONUTF8=1 STATA_EXE="`exe'" "`exe'" -b do "`wrap'"
    }
    quietly cd "`repo'"

    local secs = round((clock("`c(current_date)' `c(current_time)'", "DMYhms") - `t0') / 1000)
    if `secs' < 0 local secs = `secs' + 86400

    mata: csoqa_result("`result'")
    mata: csoqa_asserts("`tests'/`f'")

    if !`s_has' {
        local st "no-result"
        local n_red = `n_red' + 1
        local failed "`failed' `nm'(no-result)"
        display as error "  NO RESULT -- Stata stopped before the suite's wrapper finished. This is not a pass."
    }
    else if "`s_rc'" != "0" {
        local st "failed"
        local n_red = `n_red' + 1
        local failed "`failed' `nm'(rc`s_rc')"
        display as error "  FAILED -- return code `s_rc'. See stata/qa/logs/`stem'.log"
    }
    else if !`s_done' {
        local st "incomplete"
        local n_red = `n_red' + 1
        local failed "`failed' `nm'(incomplete)"
        display as error "  NOT COMPLETED -- return code 0, but the suite's last line did not run. This is not a pass."
    }
    else {
        local st "passed"
        local n_green = `n_green' + 1
        local asserts = `asserts' + `s_asserts'
        display as result "  PASSED -- `s_asserts' assert statements, `secs's"
    }
    local summary `"`summary' "`nm'|`st'|`s_asserts'|`secs'""'
}

*===============================================================================
* SUMMARY
*===============================================================================
local end_time = c(current_time)
local dur = round((clock("`c(current_date)' `end_time'", "DMYhms") - `t_start') / 1000)
if `dur' < 0 local dur = `dur' + 86400
local dur_str = string(floor(`dur' / 60)) + "m " + string(mod(`dur', 60)) + "s"

local verdict "GATE GREEN"
if `n_red' > 0 local verdict "GATE RED"

display as text _n "{hline 78}"
display as text "SUMMARY"
display as text "{hline 78}"
foreach s of local summary {
    tokenize `"`s'"', parse("|")
    display as text "  `1'" _col(32) "`3'" _col(46) "`5' asserts" _col(62) "`7's"
}
display as text ""
display as text "  suites   : `n_suite' run, `n_green' green, `n_red' red"
display as text "  asserts  : `asserts' in the suites that passed (statements in the source)"
display as text "  duration : `dur_str'"
display as text ""
if "`verdict'" == "GATE GREEN" display as result "  GATE GREEN"
else                           display as error  "  GATE RED --`failed'"
display as text "{hline 78}"

*===============================================================================
* HISTORY
*===============================================================================
* Appended, never rewritten; a red run is recorded like a green one. A run of
* one suite appends nothing.
if "`target'" == "" {
    local sep "=============================================================================="
    tempname hh
    capture file open `hh' using "`qa'/test_history.txt", write append text
    if _rc == 0 {
        file write `hh' _n "`sep'" _n
        file write `hh' "Test Run:  `start_date'" _n
        file write `hh' "Started:   `start_time'" _n
        file write `hh' "Ended:     `end_time'" _n
        file write `hh' "Duration:  `dur_str'" _n
        file write `hh' "Branch:    `branch'" _n
        file write `hh' "Commit:    `commit'" _n
        file write `hh' "Dirty:     `dirty'" _n
        file write `hh' "Version:   `tkver'" _n
        file write `hh' "Stata:     `c(stata_version)' `c(edition_real)' (`c(os)')" _n
        file write `hh' "Suites:    `n_suite' run, `n_green' green, `n_red' red" _n
        file write `hh' "Asserts:   `asserts'" _n
        foreach s of local summary {
            tokenize `"`s'"', parse("|")
            file write `hh' "  - `1'" _col(32) "`3'" _col(44) (string(`5', "%5.0f")) " asserts" _col(60) (string(`7', "%5.0f")) "s" _n
        }
        file write `hh' "Result:    `verdict'" _n
        if "`verdict'" != "GATE GREEN" file write `hh' "Failed:   `failed'" _n
        file write `hh' "Logs:      stata/qa/logs/test_<suite>.log" _n
        file write `hh' "`sep'" _n
        file close `hh'
        display as text "History appended: stata/qa/test_history.txt"
    }
    else display as error "run_tests.do: could not append stata/qa/test_history.txt (rc `=_rc')"
}
else display as text "(a run of one suite: the history is not appended)"

if "`verdict'" != "GATE GREEN" exit 9
