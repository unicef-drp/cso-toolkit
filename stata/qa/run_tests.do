*! run_tests.do -- the one entry point to the Stata suites of cso-toolkit.
*===============================================================================
* stata/qa/run_tests.do
*-------------------------------------------------------------------------------
* From the repository root:
*
*   do stata/qa/run_tests.do              run every suite, append test_history.txt
*   do stata/qa/run_tests.do dw_review    run one suite (the history is not touched)
*   do stata/qa/run_tests.do ERR          run the suites that hold checks of one family
*   do stata/qa/run_tests.do LIST         print the suites, what each asks, its checks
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
* THE CHECKS AND THEIR FAMILIES
*
* A suite marks each check with a comment line, "* FAMILY-NN. what it asks":
* DET-01, ERR-03a. The family says what kind of question the check asks (the
* list is below; stata/qa/TESTING_GUIDE.md says what each means). Numbers run
* from 01 for each family inside a suite, so a check's full name is
* <suite>/<FAMILY-NN>. Before anything runs, every suite is read: one with no
* identifier, with the same identifier twice, with a family that is not in
* the list, with the numbers of a family not running from 01 in file order
* (a gap is a retired name), with a name the guide's table of retired names
* lists, or whose last line of code is not the one that sets cert_suite_done
* stops the run. A line that looks like a name but is not one is said, as a
* warning. When a suite fails, the last identifier its log reached is
* reported with it.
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
*                                  the Stata that runs this file (on macOS,
*                                  the console Stata in its application).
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
capture mata: mata drop csoqa_ids()
capture mata: mata drop csoqa_lastid()
capture mata: mata drop csoqa_line1()
capture mata: mata drop csoqa_lastcode()
capture mata: mata drop csoqa_retired()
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
// the identifiers of a suite: comment lines "* FAMILY-NN. text", outside
// Mata and Python blocks (there a line that starts with * is not a comment)
void csoqa_ids(string scalar path, string scalar fams, string scalar retired)
{
    string colvector L
    string rowvector F, seen, R, lastlet
    real rowvector   cnt, lastnum
    string scalar    s, id, fam, dup, bad, txt, ord, ret, mal, let, prev
    real scalar      i, j, k, n, inblock, hit, num, ok, fj

    F = tokens(fams)
    cnt = J(1, cols(F), 0)
    seen = J(1, 0, "")
    // the retired names of this suite, as FAMILY-NN[a]
    R = tokens(retired)
    lastnum = J(1, cols(F), 0)
    lastlet = J(1, cols(F), "")
    dup = "" ; bad = "" ; ord = "" ; ret = "" ; mal = "" ; n = 0 ; inblock = 0
    L = cat(path)
    for (i = 1; i <= rows(L); i++) {
        s = strtrim(subinstr(L[i], char(9), " "))
        if (inblock) {
            if (s == "end") inblock = 0
            continue
        }
        if (ustrregexm(s, "^(mata|python) *:? *$")) {
            inblock = 1
            continue
        }
        if (!ustrregexm(s, "^\* ([A-Z][A-Z0-9]*-[0-9][0-9]+[a-z]?)\. ")) {
            // a line that looks like a name and is not one: * ERR-3., *ERR-03., * err-03.
            if (ustrregexm(s, "^\*\s*([A-Za-z][A-Za-z0-9]*-[0-9]+[a-z]?)\.")) mal = mal + " line " + strofreal(i) + " (" + ustrregexs(1) + ")"
            continue
        }
        id = ustrregexs(1)
        n = n + 1
        if (cols(R)) {
            if (anyof(R, id)) ret = ret + " " + id
        }
        if (cols(seen)) {
            if (anyof(seen, id)) dup = dup + " " + id
        }
        seen = seen, id
        fam = substr(id, 1, strpos(id, "-") - 1)
        hit = 0
        for (j = 1; j <= cols(F); j++) {
            if (F[j] == fam) {
                cnt[j] = cnt[j] + 1
                hit = 1
                fj = j
            }
        }
        if (!hit) bad = bad + " " + id
        else {
            // numbers from 01 in file order: the same number with a later
            // letter, or the next number; a number skipped is a retired one
            (void) ustrregexm(id, "-([0-9]+)([a-z]?)$")
            num = strtoreal(ustrregexs(1))
            let = ustrregexs(2)
            ok = (num == lastnum[fj] & lastnum[fj] > 0 & let > lastlet[fj]) | num > lastnum[fj]
            for (k = lastnum[fj] + 1; ok & k < num; k++) ok = csoqa_isretired(R, fam, k)
            if (!ok) {
                prev = (lastnum[fj] ? fam + "-" + (lastnum[fj] < 10 ? "0" : "") + strofreal(lastnum[fj]) + lastlet[fj] : "the start")
                ord = ord + " " + id + " (after " + prev + ")"
            }
            if (num > lastnum[fj] | (num == lastnum[fj] & let > lastlet[fj])) {
                lastnum[fj] = num
                lastlet[fj] = let
            }
        }
    }
    txt = ""
    for (j = 1; j <= cols(F); j++) {
        if (cnt[j]) txt = txt + (txt == "" ? "" : ", ") + F[j] + " " + strofreal(cnt[j])
    }
    st_local("s_nid", strofreal(n))
    st_local("s_fams", txt)
    st_local("s_fcnt", invtokens(strofreal(cnt)))
    st_local("s_dup", strtrim(dup))
    st_local("s_bad", strtrim(bad))
    st_local("s_ord", strtrim(ord))
    st_local("s_ret", strtrim(ret))
    st_local("s_mal", strtrim(mal))
}
// is a number of a family retired: FAMILY-NN with or without a letter
real scalar csoqa_isretired(string rowvector R, string scalar fam, real scalar k)
{
    real scalar i
    for (i = 1; i <= cols(R); i++) {
        if (ustrregexm(R[i], "^" + fam + "-0*" + strofreal(k) + "[a-z]?$")) return(1)
    }
    return(0)
}
// the retired names of a suite, from the table in the testing guide:
// | <suite> | <FAMILY-NN> | <date> | <why> |
void csoqa_retired(string scalar guide, string scalar suite)
{
    string colvector L
    string scalar out, t, c1, c2
    real scalar i, on, q

    out = ""
    on = 0
    if (fileexists(guide)) {
        L = cat(guide)
        for (i = 1; i <= rows(L); i++) {
            if (strtrim(L[i]) == "### Retired names") on = 1
            else if (on & substr(strtrim(L[i]), 1, 2) == "##") on = 0
            if (!on | substr(strtrim(L[i]), 1, 1) != "|") continue
            t = substr(strtrim(L[i]), 2, .)
            q = strpos(t, "|")
            if (!q) continue
            c1 = strtrim(substr(t, 1, q - 1))
            t = substr(t, q + 1, .)
            q = strpos(t, "|")
            if (!q) continue
            c2 = strtrim(substr(t, 1, q - 1))
            if (c1 == suite & ustrregexm(c2, "^[A-Z][A-Z0-9]*-[0-9]+[a-z]?$")) out = out + " " + c2
        }
    }
    st_local("s_retired", strtrim(out))
}
// the last line of code of a suite, as sh tools/certify --lint reads it:
// /* */ blocks, * and // comment lines (with the lines a /// continues them
// onto) and trailing // comments left out. s_doneok is 1 when it is the
// line that sets cert_suite_done.
void csoqa_lastcode(string scalar path)
{
    string colvector L
    string scalar s, t, buf, last
    real scalar i, incom, q

    L = cat(path)
    buf = "" ; last = "" ; incom = 0
    for (i = 1; i <= rows(L) + 1; i++) {
        if (i <= rows(L)) {
            s = L[i]
            t = ""
            while (s != "") {
                if (incom) {
                    q = strpos(s, "*" + "/")
                    if (!q) s = ""
                    else {
                        s = substr(s, q + 2, .)
                        incom = 0
                        t = t + " "
                    }
                }
                else {
                    q = strpos(s, "/" + "*")
                    if (!q) {
                        t = t + s
                        s = ""
                    }
                    else {
                        t = t + substr(s, 1, q - 1)
                        s = substr(s, q + 2, .)
                        incom = 1
                    }
                }
            }
            if (ustrregexm(" " + t, "\s///\s*$")) {
                buf = buf + ustrregexra(t, "\s*///\s*$", " ")
                continue
            }
            s = strtrim(buf + t)
        }
        else s = strtrim(buf)
        buf = ""
        if (s == "" | substr(s, 1, 1) == "*" | substr(s, 1, 2) == "//") continue
        last = strtrim(ustrregexra(s, "\s+//.*$", ""))
    }
    st_local("s_doneok", strofreal(last == "global cert_suite_done 1"))
}
// the last identifier a suite's log reached: where a failed suite stopped
void csoqa_lastid(string scalar path)
{
    string colvector L
    string scalar    s, last
    real scalar      i

    last = ""
    if (fileexists(path)) {
        L = cat(path)
        for (i = 1; i <= rows(L); i++) {
            s = strtrim(L[i])
            if (ustrregexm(s, "^(?:\. |[0-9]+\. )?\* ([A-Z][A-Z0-9]*-[0-9][0-9]+[a-z]?)\. ")) last = ustrregexs(1)
        }
    }
    st_local("s_last", last)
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

*-- the families, and every suite's identifiers --------------------------------
* The typology of the author's Stata packages (StataQA's core families). The
* toolkit's suites use most of them; EXT and PERF have no check yet.
local FAMS "ENV SMOKE DET REGR ERR EDGE EXT PERF DATA TRANS META DISC SYNC INT DOC XPLAT"
local n_fam : word count `FAMS'
forvalues j = 1/`n_fam' {
    local tot`j' = 0
}
local n_ids_all = 0
local id_errs = 0
foreach f of local files {
    local nm = substr("`f'", 6, strlen("`f'") - 8)
    mata: csoqa_retired("`qa'/TESTING_GUIDE.md", "`nm'")
    mata: csoqa_ids("`tests'/`f'", "`FAMS'", "`s_retired'")
    if `s_nid' == 0 {
        display as error "stata/tests/`f': no check has an identifier (a comment line: * FAMILY-NN. what it asks)"
        local id_errs = `id_errs' + 1
    }
    if "`s_dup'" != "" {
        display as error "stata/tests/`f': an identifier is used twice: `s_dup'"
        local id_errs = `id_errs' + 1
    }
    if "`s_bad'" != "" {
        display as error "stata/tests/`f': a family that is not in the list: `s_bad'"
        local id_errs = `id_errs' + 1
    }
    if "`s_ord'" != "" {
        display as error "stata/tests/`f': the numbers of a family must run from 01 in the order of the file, a skipped number being a retired name: `s_ord'"
        local id_errs = `id_errs' + 1
    }
    if "`s_ret'" != "" {
        display as error "stata/tests/`f': a retired name is used again (stata/qa/TESTING_GUIDE.md, Retired names): `s_ret'"
        local id_errs = `id_errs' + 1
    }
    if "`s_mal'" != "" {
        display as text "stata/tests/`f': warning: a line that looks like the name of a check but is not one, so it is not counted (the form is: * FAMILY-NN. what it asks): `s_mal'"
    }
    mata: csoqa_lastcode("`tests'/`f'")
    if "`s_doneok'" != "1" {
        display as error "stata/tests/`f': the last line of code must be the one that sets cert_suite_done to 1, so the runner can tell a suite that ran to the end from one that left early (sh tools/certify --lint checks the same)"
        local id_errs = `id_errs' + 1
    }
    local n_ids_all = `n_ids_all' + `s_nid'
    forvalues j = 1/`n_fam' {
        local c : word `j' of `s_fcnt'
        local tot`j' = `tot`j'' + `c'
    }
}
if `id_errs' > 0 {
    display as error "run_tests.do: `id_errs' problem(s) with the names of the checks or the last lines of the suites; nothing ran."
    display as error "the families: `FAMS'"
    exit 198
}
local fam_totals ""
forvalues j = 1/`n_fam' {
    local fj : word `j' of `FAMS'
    if `tot`j'' > 0 {
        if "`fam_totals'" != "" local fam_totals "`fam_totals', "
        local fam_totals "`fam_totals'`fj' `tot`j''"
    }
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
        mata: csoqa_ids("`tests'/`f'", "`FAMS'", "")
        display as result "  `nm'"
        display as text `"      `about'"'
        display as text "      `s_nid' checks: `s_fams'"
        display as text "      stata/tests/`f', `s_asserts' assert statements"
    }
    display as text ""
    display as text "  `n_all' suites, `n_ids_all' checks: `fam_totals'"
    display as text ""
    display as text "  do stata/qa/run_tests.do <name>   run one suite"
    display as text "  do stata/qa/run_tests.do <FAMILY> run the suites that hold checks of that family"
    display as text "  do stata/qa/run_tests.do          run all, and append stata/qa/test_history.txt"
    display as text "{hline 78}"
    exit 0
}

local famtarget ""
if "`target'" != "" {
    local hit 0
    foreach f of local files {
        if "`f'" == "test_`target'.do" local hit 1
    }
    if !`hit' {
        * not a suite: a family, when it is one and a suite holds a check of it
        local up = upper("`target'")
        local isfam : list up in FAMS
        if `isfam' {
            local j : list posof "`up'" in FAMS
            if `tot`j'' > 0 local famtarget "`up'"
        }
        if "`famtarget'" == "" {
            display as error "run_tests.do: no suite named `target' (stata/tests/test_`target'.do), and no check of a family of that name"
            display as error "to see the suites and the families: do stata/qa/run_tests.do LIST"
            exit 198
        }
    }
}

*-- the Stata that runs a suite ------------------------------------------------
local exe `"$cso_qa_stata"'
local exe_src "cso_qa_stata"
if `"`exe'"' == "" {
    local exe : env STATA_EXE
    local exe_src "STATA_EXE"
}
if `"`exe'"' == "" {
    local exe_src ""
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
        * macOS: the console Stata is inside the application, as
        * StataMP.app/Contents/MacOS/stata-mp (#581).
        if "`c(os)'" == "MacOSX" {
            local lo = lower("`ed'")
            foreach cand in "Stata`ed'.app/Contents/MacOS/stata-`lo'" "Stata`ed'.app/Contents/MacOS/stata" {
                capture confirm file "`c(sysdir_stata)'`cand'"
                if _rc == 0 {
                    local exe "`c(sysdir_stata)'`cand'"
                    continue, break
                }
            }
        }
    }
}
local exe = subinstr(`"`exe'"', "\", "/", .)
* The Stata that runs the suites, for the stanza: this one, unless a setting
* names another, which is then given by its file name (not its path, which
* belongs to the machine) with the setting and this Stata.
local stata_desc "`c(stata_version)' `c(edition_real)' (`c(os)')"
if "`exe_src'" != "" {
    mata: st_local("exe_name", pathbasename(st_local("exe")))
    local stata_desc "`exe_name', set by `exe_src'; the runner: `stata_desc'"
}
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
        shell git -C "`repo'" status --porcelain -- . ":(exclude)stata/qa/test_history.txt" > "`gout'" 2>&1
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
display as text "  commit     : `commit'   changes not committed: `dirty'"
display as text "  Stata      : `c(stata_version)' `c(edition_real)' (`c(os)')"
display as text `"  runs with  : `exe'"'
display as text "  started    : `start_date' `start_time'"
if "`famtarget'" != ""    display as text "  family     : `famtarget' (the suites that hold a check of it)"
else if "`target'" != ""  display as text "  suite      : `target'"
display as text "{hline 78}"

*===============================================================================
* RUN
*===============================================================================
local n_suite = 0
local n_green = 0
local n_red   = 0
local asserts = 0
local checks  = 0
local failed  ""
local summary ""

foreach f of local files {
    local stem = substr("`f'", 1, strlen("`f'") - 3)
    local nm   = substr("`stem'", 6, .)
    mata: csoqa_ids("`tests'/`f'", "`FAMS'", "")
    if "`famtarget'" != "" {
        local j : list posof "`famtarget'" in FAMS
        local c : word `j' of `s_fcnt'
        if `c' == 0 continue
    }
    else if "`target'" != "" & "`target'" != "`nm'" continue

    local n_suite = `n_suite' + 1
    local wrap   "`logs'/`stem'.do"
    local result "`logs'/`stem'.result"
    local slog   "`logs'/`stem'.log"

    * What the run before left is erased first: an old result or log must
    * never be read as this run's.
    capture erase "`result'"
    capture erase "`slog'"
    * One that cannot be erased (locked, or read-only) would be read as this
    * run's: the run stops instead, as the certificate's does.
    foreach old in result slog {
        capture confirm file "``old''"
        if _rc == 0 {
            display as error "the run before left a file that cannot be erased: ``old''"
            exit 608
        }
    }

    * The wrapper. Its last three lines run whatever the suite did, and only
    * they write the result.
    tempname wh
    file open `wh' using "`wrap'", write text replace
    file write `wh' "* written by stata/qa/run_tests.do; runs one suite and records its result" _n
    * Windows: the suite's Stata shares the console it was started from. Without
    * one, each -shell- of a suite (the hasher, the clock, git) opens a window
    * of its own: a full run opens over a thousand, takes several times as long, and
    * where Windows Terminal is the default terminal it can hang. A Stata
    * without Python goes on as before. sh tools/certify does the same.
    if "`c(os)'" == "Windows" {
        file write `wh' "capture python: import ctypes; ctypes.windll.kernel32.AttachConsole(-1)" _n
    }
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
        * env sets the variables in any shell, csh as well as sh (#581).
        capture noisily shell env CERT_SUITE=1 PYTHONUTF8=1 STATA_EXE="`exe'" "`exe'" -b do "`wrap'"
    }
    quietly cd "`repo'"

    local secs = round((clock("`c(current_date)' `c(current_time)'", "DMYhms") - `t0') / 1000)
    if `secs' < 0 local secs = `secs' + 86400

    mata: csoqa_result("`result'")
    mata: csoqa_asserts("`tests'/`f'")

    * Where a suite that did not pass stopped: the last identifier in its log.
    mata: csoqa_lastid("`slog'")
    local at ""
    if "`s_last'" != "" local at " at `s_last'"

    if !`s_has' {
        local st "no-result"
        local n_red = `n_red' + 1
        local failed "`failed' `nm'(no-result`at')"
        display as error "  NO RESULT -- Stata stopped before the suite's wrapper finished`at'. This is not a pass."
    }
    else if "`s_rc'" != "0" {
        local st "failed"
        local n_red = `n_red' + 1
        local failed "`failed' `nm'(rc`s_rc'`at')"
        display as error "  FAILED -- return code `s_rc'`at'. See stata/qa/logs/`stem'.log"
    }
    else if !`s_done' {
        local st "incomplete"
        local n_red = `n_red' + 1
        local failed "`failed' `nm'(incomplete`at')"
        display as error "  NOT COMPLETED -- return code 0, but the suite's last line did not run`at'. This is not a pass."
    }
    else {
        local st "passed"
        local n_green = `n_green' + 1
        local asserts = `asserts' + `s_asserts'
        local checks  = `checks' + `s_nid'
        display as result "  PASSED -- `s_nid' checks (`s_fams'), `s_asserts' assert statements, `secs's"
    }
    local summary `"`summary' "`nm'|`st'|`s_asserts'|`secs'|`s_nid'""'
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
    display as text "  `1'" _col(32) "`3'" _col(46) "`9' checks" _col(60) "`5' asserts" _col(76) "`7's"
}
display as text ""
display as text "  suites   : `n_suite' run, `n_green' green, `n_red' red"
display as text "  checks   : `checks' in the suites that passed, of `n_ids_all' in all suites"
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
        file write `hh' "Stata:     `stata_desc'" _n
        file write `hh' "Suites:    `n_suite' run, `n_green' green, `n_red' red" _n
        file write `hh' "Checks:    `checks' of `n_ids_all'" _n
        file write `hh' "Families:  `fam_totals'" _n
        file write `hh' "Asserts:   `asserts'" _n
        foreach s of local summary {
            tokenize `"`s'"', parse("|")
            file write `hh' "  - `1'" _col(32) "`3'" _col(44) (string(`9', "%5.0f")) " checks" _col(56) (string(`5', "%5.0f")) " asserts" _col(70) (string(`7', "%5.0f")) "s" _n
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
else display as text "(a run of part of the suites: the history is not appended)"

if "`verdict'" != "GATE GREEN" exit 9
