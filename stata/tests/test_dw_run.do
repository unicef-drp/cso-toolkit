*! test_dw_run.do -- dw_run runs any part of the pipeline from the run plan.
*
* Mirrors r/tests/testthat/test-dw_run.R where Stata has the feature: the
* plan's errors, the selections that are refused, every level of a run (the
* whole plan, a sector, a domain, an indicator with its own script, an
* indicator of shared steps), the order of the steps and the codes each one
* is given, the verdicts, on_error(), action(plan) and action(load), the
* run's folder and run.json, the records by data folder, and the add-only
* copies in the shared stores.
*
* Each check has a name, FAMILY-NN, and says what it asks. The families:
*   SMOKE  the command runs at all on the simplest input
*   DET    a pinned plan gives the pinned result: the steps, their order, the
*          codes each step is given, the verdicts, the returned values
*   ERR    a wrong plan, selection or setting is refused, with its return
*          code and the envelope
*   EDGE   boundary inputs and settings: forms of YAML, no log, a missing
*          output, two runs in one second, files that are not .dta
*   META   the records of a run: the log, run.json, the records by data
*          folder, the copies in the shared stores, the report
*   DOC    the help files say what the commands do
*   XPLAT  Stata gives what R's dw_run() gives
*   INT    work with something outside the command: git, and steps that
*          change the session they run in
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_run.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
global REPO "`repo'"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_dw_run_`stamp'"
global W "`d'"
global P "`d'/repo"
foreach f in "" /repo /repo/code /repo/code/gn /repo/code/cpd /repo/code/cpd/cm /repo/code/cpd/pt ///
    /sb /sb/gn /sb/CPD /sb/CPD/cm /sb/CPD/pt /dep /dep/gn /dep/CPD /dep/CPD/cm /dep/CPD/pt {
    capture mkdir "`d'`f'"
}

*------------------------------------------------------------------------
* The programs of the suite
*------------------------------------------------------------------------

* _put <file> <line> [<line> ...]: write the lines, LF ended, as bytes.
program define _put
    gettoken f 0 : 0
    local n 0
    while `"`0'"' != "" {
        gettoken ln 0 : 0
        local ++n
        local l`n' `"`ln'"'
    }
    mata: _tst_put(st_local("f"), strtoreal(st_local("n")))
end

mata:
void _tst_put(string scalar f, real scalar n)
{
    real scalar fh, i
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    for (i = 1; i <= n; i++) fwrite(fh, st_local("l" + strofreal(i)) + char(10))
    fclose(fh)
}
real scalar _tst_has(string scalar f, string scalar text)
{
    if (!fileexists(f)) return(0)
    return(sum(strpos(cat(f), text) :> 0) > 0)
}
real scalar _tst_order(string scalar f, string scalar keys)
{
    string colvector L
    string rowvector k
    real scalar i, j, at
    L = cat(f)
    k = tokens(keys)
    at = 0
    for (j = 1; j <= cols(k); j++) {
        for (i = at + 1; i <= rows(L); i++) {
            if (substr(L[i], 1, strlen(k[j]) + 5) == "  " + char(34) + k[j] + char(34) + ":") break
        }
        if (i > rows(L)) return(0)
        at = i
    }
    return(1)
}
// The log holds the text. A line the log wrapped (it goes on after "> ") is
// read as one line, and runs of spaces as one space.
real scalar _tst_inlog(string scalar f, string scalar text)
{
    string colvector L
    string scalar t, x
    real scalar i
    L = cat(f)
    t = ""
    for (i = 1; i <= rows(L); i++) {
        if (substr(L[i], 1, 2) == "> ") t = t + substr(L[i], 3, .)
        else t = t + " " + L[i]
    }
    x = text
    while (strpos(t, "  ")) t = subinstr(t, "  ", " ")
    while (strpos(x, "  ")) x = subinstr(x, "  ", " ")
    return(strpos(t, strtrim(x)) > 0)
}
// The toolkit's plan template, with do-files for its R scripts: the plan is
// written to <root>/run_plan.yml and each script it lists is made, empty,
// under <root>/code.
void _tst_template(string scalar from, string scalar root)
{
    string colvector L
    string rowvector parts
    string scalar s, f, d
    real scalar i, j, fh
    L = cat(from)
    for (i = 1; i <= rows(L); i++) L[i] = ustrregexra(L[i], "\.R\b", ".do")
    fh = fopen(root + "/run_plan.yml", "w")
    for (i = 1; i <= rows(L); i++) fput(fh, L[i])
    fclose(fh)
    for (i = 1; i <= rows(L); i++) {
        s = L[i]
        if (strpos(s, "#")) s = substr(s, 1, strpos(s, "#") - 1)
        while (ustrregexm(s, "([A-Za-z0-9_./-]+\.do)\b")) {
            f = ustrregexs(1)
            s = subinstr(s, f, "", 1)
            parts = tokens(f, "/")
            d = root + "/code"
            for (j = 1; j < cols(parts); j++) {
                if (parts[j] == "/") continue
                d = d + "/" + parts[j]
                if (!direxists(d)) mkdir(d)
            }
            if (!fileexists(root + "/code/" + f)) {
                fh = fopen(root + "/code/" + f, "w")
                fput(fh, "// a step of the template: it does nothing")
                fclose(fh)
            }
        }
    }
}
string scalar _tst_lastdir(string scalar d)
{
    string colvector x
    x = sort(dir(d, "dirs", "*", 0), 1)
    if (rows(x) == 0) return("")
    return(x[rows(x)])
}
real scalar _tst_ndirs(string scalar d)
{
    return(rows(dir(d, "dirs", "*", 0)))
}
end

* _has <file> <text>: the file holds the text. _hasnt: it does not.
program define _has
    args f text
    mata: st_local("found", strofreal(_tst_has(st_local("f"), st_local("text"))))
    if !`found' {
        di as error `"not found in `f': `text'"'
        exit 9
    }
end
program define _hasnt
    args f text
    mata: st_local("found", strofreal(_tst_has(st_local("f"), st_local("text"))))
    if `found' {
        di as error `"found in `f', and should not be: `text'"'
        exit 9
    }
end

* _in_log <text>: the log of the last _refused, _said or _run holds the text.
* _not_in_log: it does not. (_log_has of the helpers reads a wrapped line as
* two words; the lines of a run are long, and wrap inside a word.)
program define _in_log
    args text
    mata: st_local("found", strofreal(_tst_inlog("$W/t.log", st_local("text"))))
    if !`found' {
        di as error `"not said: `text'"'
        exit 9
    }
end
program define _not_in_log
    args text
    mata: st_local("found", strofreal(_tst_inlog("$W/t.log", st_local("text"))))
    if `found' {
        di as error `"said, and should not be: `text'"'
        exit 9
    }
end

* _refused <rc> <text> <command>: the command ends with <rc>, in the
* toolkit's envelope (what, Why, Fix), and says <text>.
program define _refused
    gettoken rc 0 : 0
    gettoken text 0 : 0
    _run "$W/t.log" `0'
    if r(rc) != `rc' {
        di as error `"return code "' r(rc) `", not `rc': `0'"'
        exit 9
    }
    foreach t in "[cso_toolkit.dw_run]" "Why:" "Fix:" `"`text'"' {
        mata: st_local("found", strofreal(_tst_inlog("$W/t.log", st_local("t"))))
        if !`found' {
            di as error `"not said: `t' -- by: `0'"'
            exit 9
        }
    }
end

* _said <text> <command>: the command ends well and says <text>.
program define _said
    gettoken text 0 : 0
    _run "$W/t.log" `0'
    if r(rc) != 0 {
        di as error `"return code "' r(rc) `": `0'"'
        exit 9
    }
    mata: st_local("found", strofreal(_tst_inlog("$W/t.log", st_local("text"))))
    if !`found' {
        di as error `"not said: `text' -- by: `0'"'
        exit 9
    }
end

* What a step does. A step's do-file is one line that calls one of these, so
* the suite can ask what each step was given.
*   _mk <name> <output> "<codes>" <value>: make the output (two rows a code),
*       keeping only the codes dw_run_indicators asks for.
*   _tr <name>: a step that makes nothing.
* $TRAIL: <name>:<codes asked for, joined by +> of every step that ran.
* $SCOPES: <name>=<sector>|<domains>|<indicators> from dw_run_scope, each
*     list joined by +.
* $T_FAIL: the step that fails. $T_DIFF: the step whose values differ.
* $T_NOOUT: the step that writes nothing.
program define _note
    args name
    dw_run_indicators
    global TRAIL "$TRAIL `name':`=subinstr("`r(indicators)'", " ", "+", .)'"
    dw_run_scope
    global SCOPES "$SCOPES `name'=`r(sector)'|`=subinstr("`r(domain)'", " ", "+", .)'|`=subinstr("`r(indicator)'", " ", "+", .)'"
    if "$T_FAIL" == "`name'" confirm file "no_such_file.txt"
end
program define _tr
    args name
    _note `name'
end
program define _mk
    args name out codes val fmt
    _note `name'
    if "$T_DIFF" == "`name'" local val = `val' + 1
    clear
    local n : word count `codes'
    quietly set obs `=2 * `n''
    gen str12 INDICATOR = word("`codes'", ceil(_n / 2))
    gen str3 REF_AREA = cond(mod(_n, 2) == 1, "AAA", "BBB")
    gen double OBS_VALUE = `val'
    quietly dw_run_indicators
    local asked `"`r(indicators)'"'
    if "`asked'" != "" quietly keep if strpos(" `asked' ", " " + INDICATOR + " ")
    if "$T_NOOUT" == "`name'" exit
    if "`fmt'" == "csv" quietly export delimited using "$teamsWrkData/`out'.csv", replace
    else quietly save "$teamsWrkData/`out'.dta", replace
end

* _mknote <name> <output>: as _mk for the code GN_A, with a text column,
* NOTE, that holds $T_NOTE.
program define _mknote
    args name out
    _mk `name' `out' GN_A 1
    use "$teamsWrkData/`out'.dta", clear
    gen str5 NOTE = "$T_NOTE"
    quietly save "$teamsWrkData/`out'.dta", replace
end

* _ran: r(names), the names of the steps in $TRAIL, in the order they ran.
program define _ran, rclass
    local names ""
    foreach t of global TRAIL {
        local names "`names' `=substr("`t'", 1, strpos("`t'", ":") - 1)'"
    }
    return local names "`=strtrim("`names'")'"
end

* _settings: the project profile's globals, as a reviewer's session.
program define _settings
    foreach g in TRAIL SCOPES T_FAIL T_DIFF T_NOOUT dw_records_dir dw_records_mirror teamsFolderCanonical ///
        dwZDrive dw_z_available repoBranch repoCommit dw_run_plan DW_SCOPE_DOMAINS DW_SCOPE_INDICATORS {
        global `g' ""
    }
    global projectFolder "$P"
    global teamsWrkData "$W/sb"
    global teamsWrkDataCanonical "$W/dep"
    global dw_mode "reviewer"
    global USERNAME "tester"
    global dw_verbose 1
    foreach f in gn/dw_gn CPD/cm/A CPD/cm/B CPD/cm/C CPD/PT_CM CPD/pt/PT CPD/dw_cpd {
        capture erase "$W/sb/`f'.dta"
    }
end

* _lastrun <sector folder>: r(dir), the newest run folder of the sector
* under the records folder, and r(name), its name.
program define _lastrun, rclass
    args sector
    mata: st_local("name", _tst_lastdir("$P/work/records/`sector'/runs"))
    return local name "`name'"
    return local dir "$P/work/records/`sector'/runs/`name'"
end

*------------------------------------------------------------------------
* The project: a plan of two sectors, one with two domains
*------------------------------------------------------------------------
_put "$P/code/gn/01.do" `"_mk gn/01 gn/dw_gn "GN_A GN_B" 1"'
_put "$P/code/cpd/setup.do" "_tr cpd/setup"
_put "$P/code/cpd/cm/setup.do" "_tr cm/setup"
_put "$P/code/cpd/cm/A.do" "_mk cm/A CPD/cm/A A 1"
_put "$P/code/cpd/cm/B.do" "_mk cm/B CPD/cm/B B 1"
_put "$P/code/cpd/cm/C.do" "_mk cm/C CPD/cm/C C 1"
_put "$P/code/cpd/cm/finish.do" `"_mk cm/finish CPD/PT_CM "A B C" 1"'
_put "$P/code/cpd/pt/run.do" "_mk pt/run CPD/pt/PT P1 1"
_put "$P/code/cpd/finish.do" `"_mk cpd/finish CPD/dw_cpd "A B C P1" 1"'
_put "$P/code/cpd/old.R" "invisible(1)"

_put "$P/run_plan.yml" ///
    "# the run plan of the suite" ///
    "code_root: code" ///
    "sectors:" ///
    "  gn:" ///
    "    selects: indicators" ///
    "    steps: [gn/01.do]" ///
    "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA]}" ///
    "  cpd:" ///
    "    setup: [cpd/setup.do]" ///
    "    domains:" ///
    "      cm:" ///
    "        setup: [cpd/cm/setup.do]" ///
    "        indicators:" ///
    "          - {code: A, script: cpd/cm/A.do, output: CPD/cm/A.dta}" ///
    "          - {code: B, script: cpd/cm/B.do, output: CPD/cm/B.dta, needs: [A]}" ///
    "          - {code: C, script: cpd/cm/C.do, output: CPD/cm/C.dta, reference: canonical, by: [INDICATOR, REF_AREA]}" ///
    "        finish: [cpd/cm/finish.do]" ///
    "        compare:" ///
    "          - {output: CPD/PT_CM.dta, reference: canonical, by: [INDICATOR, REF_AREA], report: true, unit_col: REF_AREA}" ///
    "      pt:" ///
    "        steps: [cpd/pt/run.do]" ///
    "        compare:" ///
    "          - {output: CPD/pt/PT.dta, reference: canonical, by: [INDICATOR, REF_AREA]}" ///
    "    finish: [cpd/finish.do]" ///
    "    compare:" ///
    "      - {output: CPD/dw_cpd.dta, reference: canonical, by: [INDICATOR, REF_AREA]}"

* The deposit: what a producer's run left.
_settings
global teamsWrkData "$W/dep"
_mk dep gn/dw_gn "GN_A GN_B" 1
_mk dep CPD/cm/C C 1
_mk dep CPD/PT_CM "A B C" 1
_mk dep CPD/pt/PT P1 1
_mk dep CPD/dw_cpd "A B C P1" 1
_settings
local pwd0 = c(pwd)

*========================================================================
* SMOKE
*========================================================================

* SMOKE-01. Does action(plan) list the steps of the whole plan, and run none?
dw_run, action(plan)
assert r(n_steps) == 13
assert "`r(action)'" == "plan"
assert "`r(step1)'" == "gn/01.do" & "`r(step1_kind)'" == "steps" & "`r(step1_node)'" == "gn"
assert "`r(step12)'" == "cpd/finish.do" & "`r(step12_kind)'" == "finish" & "`r(step12_node)'" == "cpd"
assert "`r(step13_kind)'" == "compare" & "`r(step13_output)'" == "CPD/dw_cpd.dta"
assert "$TRAIL" == ""

* SMOKE-02. Does a run of the whole plan run every step and end clean?
dw_run, nolog
assert "`r(verdict)'" == "clean"
assert r(n_steps) == 13 & r(n_ok) == 13 & r(n_error) == 0 & r(n_skipped) == 0
assert strtrim("$TRAIL") == "gn/01: cpd/setup: cm/setup: cm/A:A cm/B:B cm/C:C cm/finish: pt/run: cpd/finish:"

* SMOKE-03. Do dw_run_indicators and dw_run_scope answer outside a run?
dw_run_indicators
assert "`r(indicators)'" == "" & r(n) == 0
dw_run_scope
assert "`r(sector)'" == "" & "`r(domain)'" == "" & "`r(indicator)'" == "" & r(inside) == 0

*========================================================================
* DET
*========================================================================

* DET-01. Does the same selection list the same steps, call after call?
_settings
dw_run, sector(cpd) domain(cm) action(plan)
local n1 = r(n_steps)
forvalues i = 1/`n1' {
    local a`i' "`r(step`i'_node)'|`r(step`i'_kind)'|`r(step`i')'|`r(step`i'_indicators)'"
}
dw_run, sector(cpd) domain(cm) action(plan)
assert r(n_steps) == `n1'
forvalues i = 1/`n1' {
    assert "`a`i''" == "`r(step`i'_node)'|`r(step`i'_kind)'|`r(step`i')'|`r(step`i'_indicators)'"
}

* DET-02. Do the steps of a node run in the plan's order: setup, steps, indicators in list order, finish, compare?
dw_run, sector(cpd) domain(cm) action(plan)
assert r(n_steps) == 7
local kinds ""
forvalues i = 1/7 {
    local kinds "`kinds' `r(step`i'_node)':`r(step`i'_kind)'"
}
assert strtrim("`kinds'") == "cpd:setup cpd/cm:setup cpd/cm:indicator cpd/cm:indicator cpd/cm:indicator cpd/cm:finish cpd/cm:compare"
assert "`r(step3)'" == "cpd/cm/A.do" & "`r(step4)'" == "cpd/cm/B.do" & "`r(step5)'" == "cpd/cm/C.do"

* DET-03. Do two runs of one selection give the same verdict and the same counts?
_settings
dw_run, sector(gn) nolog
local v1 "`r(verdict)'|`r(n_outputs)'|`r(n_comparisons)'|`r(n_differing)'|`r(n_problems)'"
dw_run, sector(gn) nolog
assert "`v1'" == "`r(verdict)'|`r(n_outputs)'|`r(n_comparisons)'|`r(n_differing)'|`r(n_problems)'"
assert "`v1'" == "clean|1|1|0|0"

* DET-04a. Does a run of one sector run that sector only?
_settings
dw_run, sector(gn) nolog
assert strtrim("$TRAIL") == "gn/01:"
assert strtrim("$SCOPES") == "gn/01=gn||"

* DET-04b. Does a run of one domain run the sector's setup, then the domain, and not the sector's finish?
_settings
dw_run, sector(cpd) domain(cm) nolog
assert strtrim("$TRAIL") == "cpd/setup: cm/setup: cm/A:A cm/B:B cm/C:C cm/finish:"
assert "`r(verdict)'" == "clean"
assert word("$SCOPES", 1) == "cpd/setup=cpd|cm|"
assert word("$SCOPES", 3) == "cm/A=cpd|cm|A"

* DET-04c. Does a run of an indicator with its own script run the scripts it needs, give each setup the codes, and skip the finish?
_settings
dw_run, indicator(B) nolog
assert strtrim("$TRAIL") == "cpd/setup:A+B cm/setup:A+B cm/A:A cm/B:B"
assert "`r(verdict)'" == "unverified"
assert "`r(node1)'" == "cpd/cm" & "`r(node1_reason)'" == "compared nothing"
assert word("$SCOPES", 2) == "cm/setup=cpd|cm|A+B"

* DET-04d. Does a run of a code that shared steps make give the steps that code, and compare its rows only?
_settings
dw_run, sector(gn) indicator(GN_A) nolog
assert strtrim("$TRAIL") == "gn/01:GN_A"
assert "`r(verdict)'" == "clean" & r(n_comparisons) == 1
assert strtrim("$SCOPES") == "gn/01=gn||GN_A"
use "$W/sb/gn/dw_gn.dta", clear
assert _N == 2

* DET-04e. Does a run of an indicator with a reference of its own compare its output?
_settings
dw_run, indicator(C) nolog
assert strtrim("$TRAIL") == "cpd/setup:C cm/setup:C cm/C:C"
assert "`r(verdict)'" == "clean" & r(n_comparisons) == 1 & r(n_outputs) == 1

* DET-04f. In producer mode, does an indicator with its own script still run?
_settings
global dw_mode "producer"
dw_run, indicator(A) nolog
assert strtrim("$TRAIL") == "cpd/setup:A cm/setup:A cm/A:A"
assert r(n_ok) == 3 & r(n_error) == 0

* DET-05a. Is a run whose output differs from the deposit given the verdict differs?
_settings
global T_DIFF "pt/run"
dw_run, sector(cpd) nolog
assert "`r(verdict)'" == "differs" & r(n_differing) == 1 & r(n_error) == 0
assert "`r(node2_verdict)'" == "clean" & "`r(node3)'" == "cpd/pt" & "`r(node3_verdict)'" == "differs"
assert "`r(node3_reason)'" == "1 comparison differs"

* DET-05b. Is a run with a comparison that could not be made given the verdict unverified?
_settings
erase "$W/dep/CPD/cm/C.dta"
dw_run, sector(cpd) domain(cm) nolog
assert "`r(verdict)'" == "unverified" & r(n_problems) == 1 & r(n_differing) == 0
assert "`r(node1_reason)'" == "1 could not be checked"
global teamsWrkData "$W/dep"
_mk dep CPD/cm/C C 1
_settings

* DET-05c. Is a run with a failed step given the verdict errors, whatever else it found?
_settings
global T_FAIL "pt/run"
global T_DIFF "cm/finish"
dw_run, sector(cpd) on_error(continue) nolog
assert "`r(verdict)'" == "errors" & r(n_error) == 1 & r(n_differing) == 1
assert "`r(node1_verdict)'" == "differs" & "`r(node2_verdict)'" == "errors"
assert "`r(node2_reason)'" == "a step failed; logged no output"

* DET-06a. With on_error(continue), does a failed step end its node, skip the sector's finish, and let the other nodes run?
_settings
global T_FAIL "cm/B"
dw_run, on_error(continue) nolog
assert strtrim("$TRAIL") == "gn/01: cpd/setup: cm/setup: cm/A:A cm/B:B pt/run:"
assert r(n_error) == 1 & r(n_skipped) == 5 & r(n_ok) == 7
assert "`r(step6_status)'" == "error" & strpos("`r(step6_message)'", "file no_such_file.txt not found") == 1
assert "`r(step7_status)'" == "skipped" & "`r(step7_message)'" == "an earlier step of this node failed"
assert "`r(step12_status)'" == "skipped" & "`r(step12_message)'" == "a domain of this sector failed"
assert "`r(verdict)'" == "errors"

* DET-06b. With on_error(continue), does a failed step of a sector skip its domains?
_settings
global T_FAIL "cpd/setup"
dw_run, sector(cpd) on_error(continue) nolog
assert strtrim("$TRAIL") == "cpd/setup:"
assert "`r(step2_status)'" == "skipped" & "`r(step2_message)'" == "a step of cpd failed"
assert r(n_ok) == 0 & r(n_error) == 1 & r(n_skipped) == 10

* DET-06c. With on_error(stop), does the run end at the failed step with the step's return code, and say so in the log?
_settings
global T_FAIL "cm/A"
capture noisily dw_run, sector(cpd) on_error(stop) log_file(logs/stop.txt)
assert _rc == 601
assert strtrim("$TRAIL") == "cpd/setup: cm/setup: cm/A:A"
_has "$P/logs/stop.txt" "Error in cpd/cm/A.do | Message: file no_such_file.txt not found [r(601)]"
_has "$P/logs/stop.txt" "dw_run stopped at cpd/cm/A.do"
_hasnt "$P/logs/stop.txt" "Run summary:"

* DET-07a. Does action(load) leave the deposited rows of a whole node in memory, running nothing?
_settings
clear
dw_run, sector(cpd) domain(cm) action(load)
assert _N == 6 & r(n_files) == 1
assert "$TRAIL" == ""
quietly count if INDICATOR == "B"
assert r(N) == 2

* DET-07b. Does action(load) of a code read its rows only, from its own output or from the node's assembled output?
dw_run, sector(gn) indicator(GN_B) action(load)
assert _N == 2
assert INDICATOR[1] == "GN_B" & INDICATOR[2] == "GN_B"
dw_run, indicator(C) action(load)
assert _N == 2 & "`r(files)'" == "CPD/cm/C.dta"

* DET-07c. Is a node with no output in the plan said with a code, not silently empty (#602)?
_put "$P/p_empty.yml" "code_root: code" "sectors:" "  cpd:" "    steps: [cpd/setup.do]" "  gn:" "    steps: [gn/01.do]" ///
    "    compare:" "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA]}"
quietly dw_warnings, clear
dw_run, plan(p_empty.yml) sector(cpd gn) action(load)
assert _N == 4 & "`r(warning_codes)'" == "RUN_OUTPUT_EMPTY"
assert "$DW_WARN1_message" == "The plan lists no output for cpd, so nothing of it was read."
assert "$DW_WARN1_fix" == "add a compare block with the outputs of the node to the plan."

* DET-08. Does a run return its verdict, its counts, every step and every node?
_settings
dw_run, sector(cpd) nolog
assert "`r(verdict)'" == "clean" & "`r(action)'" == "export" & "`r(call)'" == "dw_run, sector(cpd)"
assert r(n_steps) == 11 & r(n_ok) == 11 & r(n_nodes) == 3
assert r(n_outputs) == 6 & r(n_comparisons) == 4 & r(n_differing) == 0 & r(n_problems) == 0
assert "`r(step1)'" == "cpd/setup.do" & "`r(step1_node)'" == "cpd" & "`r(step1_kind)'" == "setup" & "`r(step1_status)'" == "ok"
assert "`r(step5)'" == "cpd/cm/C.do" & "`r(step5_indicators)'" == "C" & "`r(step5_output)'" == "CPD/cm/C.dta"
assert "`r(node1)'" == "cpd" & "`r(node1_verdict)'" == "clean" & r(node1_outputs) == 1 & r(node1_comparisons) == 1
assert "`r(node2)'" == "cpd/cm" & "`r(node2_verdict)'" == "clean" & r(node2_outputs) == 4 & r(node2_comparisons) == 2
assert "`r(node3)'" == "cpd/pt" & "`r(node3_verdict)'" == "clean"
assert "`r(plan)'" == "$P/run_plan.yml"

* DET-09. Does action(load) return what it read, and action(plan) the notes of what a run of some codes leaves out?
_settings
dw_run, sector(gn) action(load)
assert r(n_files) == 1 & r(n_rows) == 4 & "`r(files)'" == "gn/dw_gn.dta" & "`r(action)'" == "load"
dw_run, indicator(B) action(plan)
assert r(n_steps) == 4 & r(n_notes) == 1
assert strpos("`r(note1)'", "cpd/cm: its finish was not run (a run of some indicators)") == 1
assert strpos("`r(note1)'", "not compared on this run: CPD/PT_CM.dta.") > 0

* DET-10. With several values, does each node's setup run once, each needed script once, and all in the plan's order?
_settings
dw_run, indicator(C B) nolog
_ran
assert "`r(names)'" == "cpd/setup cm/setup cm/A cm/B cm/C"
global TRAIL ""
dw_run, indicator(B A) nolog
_ran
assert "`r(names)'" == "cpd/setup cm/setup cm/A cm/B"
global TRAIL ""
dw_run, sector(cpd gn) nolog
_ran
assert "`r(names)'" == "gn/01 cpd/setup cm/setup cm/A cm/B cm/C cm/finish pt/run cpd/finish"
global TRAIL ""
dw_run, sector(cpd) domain(pt cm) nolog
_ran
assert "`r(names)'" == "cpd/setup cm/setup cm/A cm/B cm/C cm/finish pt/run"
global TRAIL ""
dw_run, sector(gn) indicator(GN_B GN_A) nolog
assert inlist(strtrim("$TRAIL"), "gn/01:GN_A+GN_B", "gn/01:GN_B+GN_A")
use "$W/sb/gn/dw_gn.dta", clear
assert _N == 4
* a code with a script of its own and a code that shared steps make, in one call
global TRAIL ""
dw_run, sector(gn cpd) indicator(A GN_B) nolog
_ran
assert "`r(names)'" == "gn/01 cpd/setup cm/setup cm/A"

* DET-11. Is the plan's file the plan() option, else the profile's dw_run_plan, else run_plan.yml?
_settings
capture mkdir "$P/meta"
_put "$P/meta/plan_gn.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]"
dw_run, action(plan)
assert r(n_steps) == 13 & "`r(plan)'" == "$P/run_plan.yml"
global dw_run_plan "meta/plan_gn.yml"
dw_run, action(plan)
assert r(n_steps) == 1 & "`r(plan)'" == "$P/meta/plan_gn.yml"
dw_run, action(plan) plan("$P/run_plan.yml")
assert r(n_steps) == 13 & "`r(plan)'" == "$P/run_plan.yml"

* DET-12. Does numeric_value_cols leave every shared column compared, as in R, with value_cols alone naming the columns compared?
_settings
_put "$P/code/gn/txt.do" "_mknote gn/txt gn/dw_txt"
global teamsWrkData "$W/dep"
global T_NOTE "old"
_mknote dep gn/dw_txt
_settings
_put "$P/p_num.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/txt.do]" "    compare:" ///
    "      - {output: gn/dw_txt.dta, reference: canonical, by: [INDICATOR, REF_AREA], numeric_value_cols: [OBS_VALUE]}"
_put "$P/p_val.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/txt.do]" "    compare:" ///
    "      - {output: gn/dw_txt.dta, reference: canonical, by: [INDICATOR, REF_AREA], value_cols: [OBS_VALUE], numeric_value_cols: [OBS_VALUE]}"
dw_run, plan(p_num.yml) nolog
assert "`r(verdict)'" == "clean"
* The text column changes, the number does not: the run differs, unless the
* plan says that the number is the only column to compare.
global T_NOTE "new"
dw_run, plan(p_num.yml) nolog
assert "`r(verdict)'" == "differs" & r(n_differing) == 1
dw_run, plan(p_val.yml) nolog
assert "`r(verdict)'" == "clean" & r(n_differing) == 0
global T_NOTE ""

* DET-13. Is a value_cols name that one file lacks left out, as in R, with the rest compared (#581)?
_settings
_put "$P/code/gn/extra.do" `"_mk gn/01 gn/dw_gn "GN_A GN_B" 1"' `"use "$W/sb/gn/dw_gn.dta", clear"' ///
    "gen double EXTRA = 1" `"save "$W/sb/gn/dw_gn.dta", replace"'
_put "$P/p_vc.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/extra.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA], value_cols: [OBS_VALUE, EXTRA], numeric_value_cols: [OBS_VALUE, EXTRA]}"
dw_run, plan(p_vc.yml) nolog
assert "`r(verdict)'" == "clean" & r(n_comparisons) == 1
global T_DIFF "gn/01"
dw_run, plan(p_vc.yml) nolog
assert "`r(verdict)'" == "differs" & r(n_differing) == 1
global T_DIFF ""

* DET-14. Does action(load) of several files keep the plan's order, as R's bind_rows does (#581)?
_settings
dw_run, sector(cpd) domain(cm) nolog
dw_run, indicator(C A) action(load)
assert r(n_files) == 2 & "`r(files)'" == "CPD/cm/A.dta, CPD/cm/C.dta"
assert INDICATOR[1] == "A" & INDICATOR[_N] == "C"
_settings

*========================================================================
* ERR
*========================================================================

* ERR-01a. Is an unknown top-level key of the plan refused before anything runs?
_settings
_put "$P/p_bad.yml" "code_root: code" "sektors: {}" "sectors:" "  gn:" "    steps: [gn/01.do]"
_refused 198 `"unknown top-level key "sektors""' dw_run, plan(p_bad.yml)
assert "$TRAIL" == ""

* ERR-01b. Is an unknown key of a node refused, naming the node?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    stepz: [gn/01.do]"
_refused 198 `"gn: unknown key "stepz""' dw_run, plan(p_bad.yml)

* ERR-01c. Are two siblings of one name refused?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "  gn:" "    steps: [gn/01.do]"
_refused 198 `"two siblings share the name "gn""' dw_run, plan(p_bad.yml)

* ERR-01d. Is a code listed twice in a node, or in two nodes, refused?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  cpd:" "    domains:" "      cm:" "        indicators:" ///
    "          - {code: A, script: cpd/cm/A.do, output: CPD/cm/A.dta}" ///
    "          - {code: A, script: cpd/cm/B.do, output: CPD/cm/B.dta}"
_refused 198 "the indicator A is listed twice" dw_run, plan(p_bad.yml)
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  cpd:" "    indicators:" ///
    "      - {code: A, script: cpd/cm/A.do, output: CPD/cm/A.dta}" "    domains:" "      cm:" "        indicators:" ///
    "          - {code: A, script: cpd/cm/B.do, output: CPD/cm/B.dta}"
_refused 198 "the indicator A is listed in more than one node (cpd, cpd/cm)" dw_run, plan(p_bad.yml)

* ERR-01e. Is a needs that names itself, a code of another node, or a later code refused?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  cpd:" "    indicators:" ///
    "      - {code: A, script: cpd/cm/A.do, output: CPD/cm/A.dta, needs: [A]}" ///
    "      - {code: B, script: cpd/cm/B.do, output: CPD/cm/B.dta, needs: [ZZ]}" ///
    "      - {code: C, script: cpd/cm/C.do, output: CPD/cm/C.dta, needs: [D]}" ///
    "      - {code: D, script: cpd/cm/C.do, output: CPD/cm/D.dta}"
_refused 198 "cpd: indicator A: needs itself" dw_run, plan(p_bad.yml)
_in_log "needs ZZ, which is not an indicator of cpd"
_in_log "needs D, which comes later in the list"
_in_log "The run plan has 3 problems"

* ERR-01f. Is a compare entry without output, reference or by refused?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {reference: canonical, by: [INDICATOR]}" ///
    "      - {output: gn/dw_gn.dta, by: [INDICATOR]}" ///
    "      - {output: gn/dw_gn.dta, reference: canonical}"
_refused 198 "gn: compare[1]: has no" dw_run, plan(p_bad.yml)
_in_log "gn: compare[2]: has no"
_in_log "gn: compare[3]: has no"

* ERR-01g. Is a file that is not the plan's YAML refused, with its line?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do"
_refused 198 "the file is not valid YAML: line 4" dw_run, plan(p_bad.yml)
_put "$P/p_bad.yml" "just some text"
_refused 198 "the file must be a map with" dw_run, plan(p_bad.yml)

* ERR-01h. Is a step whose file is not there refused, in a node that is not selected too?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "  cpd:" "    steps: [cpd/not_there.do]"
_refused 198 "cpd: steps: cpd/not_there.do: the file does not exist" dw_run, sector(gn) plan(p_bad.yml)

* ERR-01i. Are a selects that is not indicators, report settings without report: true, and an absolute output refused?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    selects: all" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR], unit_col: INDICATOR}" ///
    "      - {output: /abs/dw_gn.dta, reference: canonical, by: [INDICATOR]}"
_refused 198 "can only be" dw_run, plan(p_bad.yml)
_in_log "has settings of the report (unit_col) but no"
_in_log "output /abs/dw_gn.dta: must be relative to the working-data root"
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR], report: true, refresh: sometimes}" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR], refresh: false}"
_refused 198 "must be true or false" dw_run, plan(p_bad.yml)
_in_log "has settings of the report (refresh) but no"

* ERR-01j. Is an output, a label or a sector name that leads out of its folder refused (#581)?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    indicators:" ///
    "      - {code: GN_A, script: gn/01.do, output: ../gn/dw_gn.dta}" "    compare:" ///
    "      - {output: gn\..\..\dw_gn.dta, reference: canonical, by: [INDICATOR]}" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR], label: ../gn}" ///
    "  ..:" "    steps: [gn/01.do]"
_refused 198 "gn: indicator GN_A: output ../gn/dw_gn.dta: must stay inside the working-data root" dw_run, plan(p_bad.yml)
_in_log "gn: compare: output gn\..\..\dw_gn.dta: must stay inside the working-data root"
_in_log "gn: compare: label ../gn: must be a name, not a path"
_in_log "a sector's name must be a folder name, not . or .."
_in_log "The run plan has 4 problems"
* a name with dots in it is a name
_put "$P/p_ok.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR], label: dw_gn.v2}"
dw_run, plan(p_ok.yml) action(plan)

* ERR-01k. Is an empty list of setup, steps or finish refused, as in R (#581)?
foreach k in setup finish {
    _put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    `k': []"
    _refused 198 "must be a list of script paths, relative to code_root" dw_run, plan(p_bad.yml)
}
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: []" "    finish: [gn/01.do]"
_refused 198 "must be a list of script paths, relative to code_root" dw_run, plan(p_bad.yml)

* ERR-01l. Is a flow list with an empty item refused, and a value on the line below its key said as such (#581)?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do, , gn/01.do]"
_refused 198 "line 4: an empty item in a flow list" dw_run, plan(p_bad.yml)
_put "$P/p_bad.yml" "code_root:" "  code" "sectors:" "  gn:" "    steps: [gn/01.do]"
_refused 198 "line 2: the value of code_root is on the line below it" dw_run, plan(p_bad.yml)
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "  just text"
_refused 198 "expected" dw_run, plan(p_bad.yml)

* ERR-02a. Is a sector the plan does not list refused?
_refused 198 `""zz" is not a sector of the run plan"' dw_run, sector(zz)

* ERR-02b. Is domain() without sector() refused, saying whose domain it is?
_refused 198 "domain() needs sector()" dw_run, domain(cm)
_in_log "cm is a domain of cpd"

* ERR-02c. Is a domain that is not one of the sector's refused?
_refused 198 `""cm" is not a domain of gn in the run plan"' dw_run, sector(gn) domain(cm)

* ERR-02d. Is a sector that has none of the domains asked for refused?
_refused 198 `""gn" has none of the domains asked for (cm)"' dw_run, sector(gn cpd) domain(cm)

* ERR-02e. Is a code that shared steps make refused without sector(), saying that Stata does not read the register?
_refused 198 "GN_A is not a per-indicator script in the run plan" dw_run, indicator(GN_A)
_in_log "the Stata dw_run does not read the indicator register"
_in_log "dw_run, sector(<sector>) indicator(GN_A)"

* ERR-02f. Is a code refused when its node's steps do not say selects: indicators?
_refused 198 "ZZ is not a per-indicator script, and cpd/pt does not say" dw_run, sector(cpd) domain(pt) indicator(ZZ)

* ERR-02g. Is a per-indicator script outside the selection refused?
_refused 198 "A is a per-indicator script of cpd/cm, which is not in the selection (sector(gn))" dw_run, sector(gn) indicator(A)
assert "$TRAIL" == ""

* ERR-03a. Is an action that is not export, plan or load refused?
_refused 198 "action() must be export, load or plan" dw_run, action(check)

* ERR-03b. Is an on_error that is not stop or continue refused?
_refused 198 "on_error() must be stop or continue" dw_run, on_error(maybe)

* ERR-03c. Are log_file() and nolog together refused?
_refused 198 "log_file() and nolog were both given" dw_run, log_file(logs/x.txt) nolog

* ERR-04a. Is a call without the project profile refused?
global projectFolder ""
_refused 459 "the global projectFolder is not set" dw_run
global projectFolder "$W/not_a_folder"
_refused 601 "projectFolder is not a folder" dw_run
_settings

* ERR-04b. Is a plan that is not there refused, saying where the name came from?
_refused 601 "The run plan is not there" dw_run, plan(nowhere.yml)
_in_log "from the plan() option"
global dw_run_plan "elsewhere.yml"
_refused 601 "dw_run_plan" dw_run
_settings

* ERR-04c. Is a run without the working-data root refused, and action(plan) still answered?
global teamsWrkData ""
_refused 459 "teamsWrkData is not set" dw_run, sector(gn)
dw_run, sector(gn) action(plan)
assert r(n_steps) == 2
_settings

* ERR-05. Is an R step of a selected node refused, saying that R's dw_run() runs it, while one of another node is not?
_put "$P/p_r.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "  cpd:" "    steps: [cpd/old.R]"
_refused 198 "cpd: steps: cpd/old.R: an R script" dw_run, plan(p_r.yml)
_in_log "dw_run() runs it"
assert "$TRAIL" == ""
dw_run, sector(gn) plan(p_r.yml) nolog
assert strtrim("$TRAIL") == "gn/01:"

* ERR-06. Does producer mode refuse a code that a node's shared steps make?
_settings
global dw_mode "producer"
_refused 459 "In producer mode, GN_A cannot be made on its own" dw_run, sector(gn) indicator(GN_A)
assert "$TRAIL" == ""
_settings

* ERR-07. Is a dw_run inside a step refused, with the outer run going on to its verdict?
_put "$P/code/gn/nested.do" "dw_run, sector(gn) action(plan)"
_put "$P/p_nest.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/nested.do]" "  cpd:" "    steps: [cpd/setup.do]"
_run "$W/t.log" dw_run, plan(p_nest.yml) on_error(continue) nolog
assert r(rc) == 0
_in_log "dw_run was called inside a step of gn"
dw_run, plan(p_nest.yml) on_error(continue) nolog
assert "`r(verdict)'" == "errors" & "`r(step1_status)'" == "error" & "`r(step2_status)'" == "ok"

* ERR-08. Is a run refused when the checkout moved since the profile was run, and noted when git does not answer?
_settings
global repoBranch "main"
global repoCommit "abcdef1"
_said "git did not answer in the repository root" dw_run, sector(gn) action(plan)
quietly _dw_shell, cmd(git -C "$P" init -q && git -C "$P" -c user.name=t -c user.email=t@example.org commit -q --allow-empty -m first && git -C "$P" branch -M trunk)
assert r(ok) == 1
_refused 459 "The checkout moved since the project profile was run (its branch and commit)" dw_run, sector(gn) action(plan)
global repoBranch "trunk"
global repoCommit ""
dw_run, sector(gn) action(plan)
assert r(n_steps) == 2
_settings

* ERR-09. Is action(load) refused when the plan lists no output for the selection?
_put "$P/p_noout.yml" "code_root: code" "sectors:" "  cpd:" "    steps: [cpd/setup.do]"
_refused 198 "The selection has no output in the plan to read" dw_run, plan(p_noout.yml) action(load)

* ERR-10a. Is YAML that the reader does not take refused with its line, and never read as something else: an alias, an escape it does not know, a colon inside a plain value?
_settings
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [*keys]}"
_refused 198 "line 6: anchors, aliases and tags" dw_run, plan(p_bad.yml)
_put "$P/p_bad.yml" `"code_root: "C:\data""' "sectors:" "  gn:" "    steps: [gn/01.do]"
_refused 198 "line 1: an escape in double quotes" dw_run, plan(p_bad.yml)
_put "$P/p_bad.yml" "code_root: code: more" "sectors:" "  gn:" "    steps: [gn/01.do]"
_refused 198 "line 1: a colon ends a value" dw_run, plan(p_bad.yml)
assert "$TRAIL" == ""

* ERR-10b. Is a name with a space refused, since a Stata list would read it as two names?
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    `"      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, "REF AREA"]}"'
_refused 198 "has a space, which the Stata dw_run does not read" dw_run, plan(p_bad.yml)
_put "$P/p_bad.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: INDICATOR REF_AREA}"
_refused 198 "has a space, which the Stata dw_run does not read" dw_run, plan(p_bad.yml)
assert "$TRAIL" == ""

*========================================================================
* EDGE
*========================================================================

* EDGE-01. Is the working directory put back after a run, a run that stopped, and a call that was refused?
_settings
assert c(pwd) == "`pwd0'"
dw_run, sector(gn) nolog
assert c(pwd) == "`pwd0'"
global T_FAIL "gn/01"
capture noisily dw_run, sector(gn) on_error(stop) nolog
assert _rc == 601
assert c(pwd) == "`pwd0'"
global T_FAIL ""
capture dw_run, sector(zz)
assert _rc == 198
assert c(pwd) == "`pwd0'"

* EDGE-02. Is the selection cleared when a run ends, also one that stopped at a step?
_settings
global T_FAIL "gn/01"
capture noisily dw_run, sector(gn) indicator(GN_A) on_error(stop) nolog
assert _rc == 601
assert "$DW_RUN_ACTIVE" == "" & "$DW_RUN_NODE" == "" & "$DW_RUN_INDICATORS" == "" & "$DW_RUN_LOG" == ""
dw_run_indicators
assert "`r(indicators)'" == ""
global T_FAIL ""
dw_run, sector(gn) indicator(GN_A) nolog
assert "$DW_RUN_ACTIVE" == "" & "$DW_RUN_INDICATORS" == ""
dw_run_scope
assert "`r(sector)'" == "" & "`r(indicator)'" == ""
* a call that is refused before any step leaves nothing either
capture dw_run, sector(gn) domain(cm)
assert _rc == 198
assert "$DW_RUN_ACTIVE" == "" & "$DW_RUN_NODE" == "" & "$DW_RUN_INDICATORS" == ""

* EDGE-03. Does the plan read the same written with block lists, quoted values, comments, flow maps on two lines and Windows line ends?
_settings
_put "$P/p_block.yml" ///
    "---" ///
    "code_root: 'code'   # the scripts" ///
    "sectors:" ///
    "  gn:" ///
    "    selects: indicators`=char(13)'" ///
    "    steps:" ///
    "      - gn/01.do" ///
    "    compare:" ///
    "    - output: gn/dw_gn.dta   # the assembled file" ///
    `"      reference: "canonical""' ///
    "      by:" ///
    "        - INDICATOR" ///
    "        - REF_AREA" ///
    "  cpd:" ///
    "    setup:" ///
    "    - cpd/setup.do" ///
    "    domains:" ///
    "      cm:" ///
    "        setup: [cpd/cm/setup.do]" ///
    "        indicators:" ///
    "          - code: A" ///
    "            script: cpd/cm/A.do" ///
    "            output: CPD/cm/A.dta" ///
    "          - {code: B, script: cpd/cm/B.do," ///
    "             output: CPD/cm/B.dta, needs: [A]}" ///
    "          - {code: C, script: cpd/cm/C.do, output: CPD/cm/C.dta, reference: canonical, by: [INDICATOR, REF_AREA]}" ///
    "        finish: [cpd/cm/finish.do]" ///
    "        compare:" ///
    "          - {output: CPD/PT_CM.dta, reference: canonical, by: [INDICATOR, REF_AREA], report: true, unit_col: REF_AREA}" ///
    "      pt:" ///
    "        steps: [cpd/pt/run.do]" ///
    "        compare:" ///
    "          - {output: CPD/pt/PT.dta, reference: canonical, by: [INDICATOR, REF_AREA]}" ///
    "    finish: [cpd/finish.do]" ///
    "    compare:" ///
    "      - output: CPD/dw_cpd.dta" ///
    "        reference: canonical" ///
    "        by: [INDICATOR, REF_AREA]"
dw_run, action(plan)
local n1 = r(n_steps)
forvalues i = 1/`n1' {
    local a`i' "`r(step`i'_node)'|`r(step`i'_kind)'|`r(step`i')'|`r(step`i'_output)'"
}
dw_run, action(plan) plan(p_block.yml)
assert r(n_steps) == `n1'
forvalues i = 1/`n1' {
    assert "`a`i''" == "`r(step`i'_node)'|`r(step`i'_kind)'|`r(step`i')'|`r(step`i'_output)'"
}

* EDGE-04a. Does nolog write no log and no run folder, and log_file() name the log and keep no run folder?
_settings
global dw_records_dir "work/records"
dw_run, sector(gn) nolog
assert "`r(log_file)'" == "" & "`r(run_dir)'" == ""
capture confirm file "$P/work/records/gn/runs/nul"
assert _rc != 0
dw_run, sector(gn) log_file(logs/named.txt)
assert "`r(log_file)'" == "$P/logs/named.txt" & "`r(run_dir)'" == ""
_has "$P/logs/named.txt" "Starting dw_run, sector(gn)"
mata: st_local("nruns", strofreal(_tst_ndirs("$P/work/records/gn/runs")))
assert `nruns' == 0

* EDGE-04b. Without a records folder, is the log named after the branch and the user, in logs/?
_settings
dw_run, sector(gn)
assert "`r(log_file)'" == "$P/logs/dw_run_trunk_tester.txt"
_has "`r(log_file)'" "User: tester | Mode: reviewer"

* EDGE-05. Is an output the plan lists and no step wrote said, and the node unverified?
_settings
global T_NOOUT "pt/run"
_said "OUTPUT MISSING: expected output was not written" dw_run, sector(cpd) domain(pt) nolog
dw_run, sector(cpd) domain(pt) nolog
assert "`r(verdict)'" == "unverified" & r(n_outputs) == 0 & r(n_problems) == 1
assert "`r(node1)'" == "cpd/pt" & "`r(node1_reason)'" == "1 could not be checked; logged no output"

* EDGE-06. Do two runs that begin in the same second get folders of their own?
_settings
global dw_records_dir "work/records"
quietly _dw_utc
local t0 = clock(subinstr(substr("`r(now)'", 1, 19), "T", " ", 1), "YMDhms")
assert `t0' < .
forvalues s = 0/8 {
    local nm = string(`t0' + `s' * 1000, "%tcCCYYNNDD!THHMMSS") + "Z_reviewer_tester"
    foreach f in work work/records work/records/gn work/records/gn/runs "work/records/gn/runs/`nm'" {
        capture mkdir "$P/`f'"
    }
    mata: assert(direxists("$P/work/records/gn/runs/`nm'"))
}
dw_run, sector(gn)
assert regexm("`r(run_dir)'", "Z_reviewer_tester_2$")
confirm file "`r(run_dir)'/run.json"
forvalues s = 0/8 {
    local nm = string(`t0' + `s' * 1000, "%tcCCYYNNDD!THHMMSS") + "Z_reviewer_tester"
    capture rmdir "$P/work/records/gn/runs/`nm'"
}
capture erase "`r(run_dir)'/run.json"
capture erase "`r(run_dir)'/log.txt"
capture rmdir "`r(run_dir)'"

* EDGE-06b. Is a record that cannot be written a warning, and does the run stand (#602)?
_settings
global dw_records_dir "work/records"
* The step puts a folder where run.json goes, so that file cannot be written.
capture program drop _block
program define _block
    local rs : dir "$P/work/records/gn/runs" dirs "*", respectcase
    foreach r of local rs {
        capture mkdir "$P/work/records/gn/runs/`r'/run.json"
    }
end
_put "$P/code/gn/block.do" "_block"
_put "$P/p_norecord.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/block.do]"
dw_run, plan(p_norecord.yml) sector(gn)
assert "`r(warning_codes)'" == "RUN_RECORD_INCOMPLETE" & r(n_steps) == 1

* EDGE-07. Are outputs that are not .dta files compared, and a comparison of some codes kept to their rows?
_settings
_put "$P/code/gn/csv.do" `"_mk gn/csv gn/dw_csv "GN_A GN_B" 1 csv"'
_put "$P/p_csv.yml" "code_root: code" "sectors:" "  gn:" "    selects: indicators" "    steps: [gn/csv.do]" "    compare:" ///
    "      - {output: gn/dw_csv.csv, reference: canonical, by: [INDICATOR, REF_AREA]}"
global teamsWrkData "$W/dep"
_mk dep gn/dw_csv "GN_A GN_B" 1 csv
_settings
dw_run, plan(p_csv.yml) nolog
assert "`r(verdict)'" == "clean" & r(n_comparisons) == 1
* one code only: the other code's rows are not reported as removed
dw_run, plan(p_csv.yml) sector(gn) indicator(GN_A) nolog
assert "`r(verdict)'" == "clean" & r(n_differing) == 0
* a value that differs, in the rows of the code asked for
global T_DIFF "gn/csv"
dw_run, plan(p_csv.yml) sector(gn) indicator(GN_B) nolog
assert "`r(verdict)'" == "differs" & r(n_differing) == 1
_settings

* EDGE-08. Is a comparison that cannot be made (no canonical root, the output its own reference) said, with the node unverified?
_settings
global teamsWrkDataCanonical ""
_said "COMPARE SKIPPED for dw_gn.dta: the canonical working-data root is not set" dw_run, sector(gn) nolog
_settings
global teamsWrkDataCanonical "$W/sb"
dw_run, sector(gn) nolog
assert "`r(verdict)'" == "unverified" & r(n_problems) == 1 & r(n_comparisons) == 0
_settings

* EDGE-09. Does debug show the selection and the codes a step is given, and dw_verbose 0 keep dw_run_scope quiet?
_settings
_said "[cso_toolkit.dw_run:debug] selection: indicator | nodes: gn (codes)" dw_run, sector(gn) indicator(GN_A) action(plan) debug
_in_log "[cso_toolkit.dw_run:debug] root=$P | plan=$P/run_plan.yml | action=plan"
_put "$P/code/gn/dbg.do" "dw_run_indicators, debug"
_put "$P/p_dbg.yml" "code_root: code" "sectors:" "  gn:" "    selects: indicators" "    steps: [gn/dbg.do]"
_said "[cso_toolkit.dw_run_indicators:debug] node gn: GN_A" dw_run, plan(p_dbg.yml) sector(gn) indicator(GN_A) nolog
_said "[cso_toolkit.dw_run_indicators:debug] not in a dw_run step: every code" dw_run_indicators, debug
global dw_verbose 0
global DW_SCOPE_DOMAINS "quiet1"
_run "$W/t.log" dw_run_scope
_not_in_log "Outside a dw_run call"
global DW_SCOPE_DOMAINS "quiet2"
_said "[cso_toolkit.dw_run_scope:debug] from DW_SCOPE_DOMAINS and DW_SCOPE_INDICATORS" dw_run_scope, debug
_settings

* EDGE-10. Is strict accepted, with a note that it has no effect in Stata?
_said "strict has no effect in Stata, which does not read the indicator register" dw_run, sector(gn) action(plan) strict
dw_run, sector(gn) action(plan) strict
assert r(n_steps) == 2

* EDGE-11. Does a run start its log empty, when the file is there from an earlier run?
_settings
dw_run, sector(gn) log_file(logs/twice.txt)
dw_run, sector(gn) log_file(logs/twice.txt)
mata: st_local("nstart", strofreal(sum(strpos(cat("$P/logs/twice.txt"), "Starting dw_run") :> 0)))
assert `nstart' == 1

* EDGE-12. Are a tab at the end of a value or after a colon, a quote inside a plain value before a comment, and an escape in double quotes read as R reads them?
_settings
_put "$P/p_forms.yml" ///
    "code_root: code`=char(9)'" ///
    "sectors:" ///
    "  gn:" ///
    `"    steps: ["\u0067n/01.do"]"' ///
    "    compare:" ///
    "      - output: gn/dw_gn.dta" ///
    "        reference: canonical`=char(9)'" ///
    "        by:`=char(9)'[INDICATOR, REF_AREA]" ///
    "        label: gn 's # the label ends before this"
_said "Compared gn 's against" dw_run, plan(p_forms.yml) nolog
dw_run, plan(p_forms.yml) nolog
assert "`r(verdict)'" == "clean" & r(n_comparisons) == 1 & r(n_differing) == 0 & r(n_problems) == 0
assert "`r(step1)'" == "gn/01.do" & "`r(step1_status)'" == "ok"

* EDGE-13. Is a comparison that dw_compare refuses (keys that repeat, no value column left) said, with the node unverified (#581)?
_settings
_put "$P/p_dup.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR]}"
_said "COMPARE FAILED for dw_gn.dta: dw_compare stopped" dw_run, plan(p_dup.yml) nolog
_settings
dw_run, plan(p_dup.yml) nolog
assert "`r(verdict)'" == "unverified" & r(n_comparisons) == 0
_put "$P/p_none.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA], value_cols: [NOT_THERE]}"
_settings
_said "COMPARE FAILED for dw_gn.dta: dw_compare stopped" dw_run, plan(p_none.yml) nolog
_settings
dw_run, plan(p_none.yml) nolog
assert "`r(verdict)'" == "unverified"
_settings

*========================================================================
* META
*========================================================================

* META-01. Does run.json hold the keys of R's record, in R's order, with the run's values?
_settings
global dw_records_dir "work/records"
global repoBranch "trunk"
dw_run, sector(cpd) domain(pt)
local rd "`r(run_dir)'"
assert regexm("`rd'", "/work/records/cpd/runs/[0-9]+T[0-9]+Z_reviewer_tester$")
assert "`r(log_file)'" == "`rd'/log.txt"
mata: st_local("ok", strofreal(_tst_order("`rd'/run.json", "format run started finished call nodes folders mode user branch commit toolkit verdict node_verdicts steps fetches files")))
assert `ok'
_has "`rd'/run.json" `""format": "dw_run.record/1""'
_has "`rd'/run.json" `""call": "dw_run, sector(cpd) domain(pt)""'
_has "`rd'/run.json" `""mode": "reviewer""'
_has "`rd'/run.json" `""user": "tester""'
_has "`rd'/run.json" `""branch": "trunk""'
_has "`rd'/run.json" `""verdict": "clean""'
_has "`rd'/run.json" `""uncompared": 0"'
_has "`rd'/run.json" `""unverified": false"'
_has "`rd'/run.json" `""step": "cpd/pt/run.do""'
_has "`rd'/run.json" `""file": "log.txt""'
quietly dw_toolkit_version
_has "`rd'/run.json" `""toolkit": "`r(version)'""'
quietly _dw_sha256 using "`rd'/log.txt"
_has "`rd'/run.json" `""sha256": "`r(sha256)'""'
mata: st_local("ok", strofreal(ustrregexm(invtokens(cat("`rd'/run.json")'), `""started": "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z""')))
assert `ok'

* META-02. Does the log have R's lines: the start, the header, a heading per node, each step and the verdict?
_has "`rd'/log.txt" "Starting dw_run, sector(cpd) domain(pt)"
_has "`rd'/log.txt" "Branch: trunk | Commit: "
_has "`rd'/log.txt" " | User: tester | Mode: reviewer | Stata: "
_has "`rd'/log.txt" "=== Sector cpd ==="
_has "`rd'/log.txt" "=== Domain cpd/pt ==="
_has "`rd'/log.txt" "Running cpd/pt/run.do"
_has "`rd'/log.txt" "Completed cpd/pt/run.do | Duration: "
_has "`rd'/log.txt" "Output created: $W/sb/CPD/pt/PT.dta"
_has "`rd'/log.txt" "result: added=0 removed=0 changed=0 (reference=2 rows, current=2 rows)"
_has "`rd'/log.txt" "reproducibility: PT.dta is IDENTICAL to the reference (no differences at tol=1e-05)"
_has "`rd'/log.txt" "Run summary: 1 output(s) created, 1 comparison(s) logged, 0 DIFFERING from canonical; UNVERIFIED: 0 comparison(s) failed or missing, 0 output(s) not compared"
_has "`rd'/log.txt" "   cpd/pt: clean (1 output(s), 1 comparison(s))"
_has "`rd'/log.txt" "dw_run completed -- all outputs reproduce the canonical reference."
mata: st_local("ok", strofreal(sum(ustrregexm(cat("`rd'/log.txt"), "^\[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\] ")) == rows(cat("`rd'/log.txt"))))
assert `ok'

* META-03. Is a run that stopped at a step recorded as STOPPED?
_settings
global dw_records_dir "work/records"
global T_FAIL "pt/run"
capture noisily dw_run, sector(cpd) domain(pt) on_error(stop)
assert _rc == 601
_lastrun cpd
_has "`r(dir)'/run.json" `""verdict": "STOPPED""'
_has "`r(dir)'/run.json" `""node_verdicts": [],"'
_has "`r(dir)'/run.json" `""steps": [],"'
_has "`r(dir)'/log.txt" "last lines of the step (most recent last):"

* META-04. Does a run keep, in its folder, the records of each data folder it writes to?
_settings
global dw_records_dir "work/records"
capture mkdir "$P/work/records/CPD"
_put "$P/work/records/CPD/manifest.yml" "files: {}"
_put "$P/work/records/CPD/review.yml" "reviews: {}"
dw_run, sector(cpd) domain(pt)
local rd "`r(run_dir)'"
_has "`rd'/records/CPD/manifest.yml" "files: {}"
_has "`rd'/records/CPD/review.yml" "reviews: {}"
_has "`rd'/run.json" `""file": "records/CPD/manifest.yml""'
_has "`rd'/run.json" `""CPD","'
local kept : dir "`rd'/records" dirs "*", respectcase
assert `: word count `kept'' == 1 & `kept' == "CPD"

* META-04b. Does a run keep its coded warnings in its folder, and count them in the summary?
_settings
global dw_mode "producer"
global dw_records_dir "work/records_coded"
global dw_records_mirror "off"
global CSO_RUN_DIR ""
quietly dw_warnings, clear
_put "$P/code/gn/warn.do" `"_dw_warn FETCH_NO_RECORD, fn(x) message("A finding.") why("w") fix("f")"' ///
    `"_dw_warn FETCH_NEW, fn(x) message("A finding.") why("w") fix("f")"'
_put "$P/p_warn.yml" "code_root: code" "sectors:" "  gn:" "    selects: indicators" "    steps: [gn/warn.do, gn/warn.do]"
_said "Warnings with a code: FETCH_NO_RECORD 2" dw_run, sector(gn) plan(p_warn.yml)
_in_log "Notes with a code: FETCH_NEW 2"
dw_run, sector(gn) plan(p_warn.yml)
_has "`r(run_dir)'/warnings.jsonl" `"{"code":"FETCH_NO_RECORD","level":"warning","function":"x""'
_has "`r(run_dir)'/run.json" `""file": "warnings.jsonl""'
assert "$CSO_RUN_DIR" == ""
quietly dw_warnings, clear

* META-04c. Does a run list the frozen fetches it read: in fetches.jsonl, in run.json and in the summary?
_settings
global dw_mode "producer"
global dw_apis_allowed "true"
global dw_records_dir "work/records_fetches"
global dw_records_mirror "off"
global CSO_RUN_DIR ""
global teamsRawData "$P/raw"
global teamsRawDataCanonical "$P/raw"
foreach s in raw raw/_apis raw/_apis/csv {
    capture mkdir "$P/`s'"
}
quietly _dw_utc
quietly _dw_iso_ms "`r(now)'"
local at = string(r(ms) - 10 * 86400000 - 300000, "%tcCCYY-NN-DD!THH:MM:SS") + "Z"
foreach k in b a {
    _put "$P/raw/_apis/csv/`k'.csv" "id,v" "x,1"
    quietly _dw_sha256 using "$P/raw/_apis/csv/`k'.csv"
    local m = cond("`k'" == "b", `""fetched_at": "`at'""', "")
    _put "$P/raw/_apis/csv/`k'.csv.provenance.json" `"{"sha256": "`r(sha256)'", "user": "ana", "metadata": {`m'}}"'
}
_put "$P/code/gn/fetch.do" "dw_api_fetch csv, fetchkey(b)" "dw_api_fetch csv, fetchkey(a)" "dw_api_fetch csv, fetchkey(b)"
_put "$P/p_fetch.yml" "code_root: code" "sectors:" "  gn:" "    selects: indicators" "    steps: [gn/fetch.do]"
_said "Files fetched, or read from a frozen copy: 2" dw_run, sector(gn) plan(p_fetch.yml)
_in_log "csv/a: fetch time not known, by ana"
_in_log "csv/b: fetched at `at', 10 days old, by ana"
dw_run, sector(gn) plan(p_fetch.yml)
_has "`r(run_dir)'/run.json" `""fetch_key":"b""'
_has "`r(run_dir)'/run.json" `""file": "fetches.jsonl""'
mata: st_local("n", strofreal(rows(cat("`r(run_dir)'/fetches.jsonl"))))
assert `n' == 2
foreach g in teamsRawData teamsRawDataCanonical dw_apis_allowed {
    global `g' ""
}
quietly dw_warnings, clear

* META-04d. Does a run list the files its steps read, by node: in inputs.jsonl, in run.json and in the summary?
_settings
global dw_mode "producer"
global dw_records_dir "work/records_inputs"
global dw_records_mirror "off"
global CSO_RUN_DIR ""
_put "$P/in.csv" "id,v" "x,1"
quietly _dw_sha256 using "$P/in.csv"
local sha = substr("`r(sha256)'", 1, 12)
_put "$P/code/gn/read.do" "dw_use, filename(in.csv) path($P)" "dw_use, filename(in.csv) path($P)"
_put "$P/p_read.yml" "code_root: code" "sectors:" "  gn:" "    selects: indicators" "    steps: [gn/read.do]"
_said "Files read with dw_use: 1" dw_run, sector(gn) plan(p_read.yml)
_in_log "in.csv: SHA-256 `sha', with no record of when it was saved"
dw_run, sector(gn) plan(p_read.yml)
_has "`r(run_dir)'/run.json" `""node":"gn""'
_has "`r(run_dir)'/run.json" `""file": "inputs.jsonl""'
_has "`r(run_dir)'/run.json" `""fetches": []"'
mata: st_local("n", strofreal(rows(cat("`r(run_dir)'/inputs.jsonl"))))
assert `n' == 1
quietly dw_warnings, clear

* META-04e. Is a read of the toolkit itself left out, and does a list that cannot be written warn and stop nothing?
capture mkdir "$P/rl"
capture mkdir "$P/rl/inputs.jsonl"
global CSO_RUN_DIR "$P/rl"
global CSO_UNLISTED 1
quietly dw_use, filename(in.csv) path($P)
assert "$CSO_UNLISTED" == "" & 0$DW_WARN_N == 0
quietly dw_use, filename(in.csv) path($P)
assert _N == 1 & 0$DW_WARN_N == 1 & "$DW_WARN1_code" == "RUN_RECORD_INCOMPLETE"
global CSO_RUN_DIR ""
quietly dw_warnings, clear

* META-05a. Is a producer's run folder copied to the shared stores, and is a store brought up to date with the runs it lacks?
_settings
global dw_records_dir "work/records"
global teamsFolderCanonical "$W/teams"
global dwZDrive "$W/z"
global dw_z_available "0"
global dw_mode "producer"
global teamsWrkData "$W/dep"
capture mkdir "$W/teams"
capture mkdir "$W/z"
dw_run, sector(gn)
local n1 = substr("`r(run_dir)'", strrpos("`r(run_dir)'", "/") + 1, .)
confirm file "$W/teams/work/records/gn/runs/`n1'/run.json"
confirm file "$W/teams/work/records/gn/runs/`n1'/log.txt"
capture confirm file "$W/z/work/records/gn/runs/`n1'/run.json"
assert _rc != 0
global dw_z_available "1"
_said "Run record copied to z:" dw_run, sector(gn)
_in_log "(2 runs)"
_lastrun gn
local n2 "`r(name)'"
assert "`n2'" != "`n1'"
confirm file "$W/z/work/records/gn/runs/`n1'/run.json"
confirm file "$W/z/work/records/gn/runs/`n2'/run.json"
confirm file "$W/teams/work/records/gn/runs/`n2'/run.json"

* META-05b. Is a run's folder that a store already has never replaced?
_put "$W/teams/work/records/gn/runs/`n1'/log.txt" "kept as it was"
dw_run, sector(gn)
local n3 = substr("`r(run_dir)'", strrpos("`r(run_dir)'", "/") + 1, .)
_has "$W/teams/work/records/gn/runs/`n1'/log.txt" "kept as it was"
confirm file "$W/teams/work/records/gn/runs/`n3'/run.json"
mata: st_local("left", strofreal(rows(dir("$W/teams/work/records/gn/runs", "dirs", ".*", 0))))
assert `left' == 0

* META-05c. Does a producer's run also copy the manifest of each data folder it writes to, over the store's copy?
capture mkdir "$P/work/records/gn"
_put "$P/work/records/gn/manifest.yml" "files: {local: 1}"
_put "$W/teams/work/records/gn/manifest.yml" "files: {shared: 1}"
dw_run, sector(gn)
assert "`r(verdict)'" == "unverified"
assert regexm("`r(run_dir)'", "Z_producer_tester(_[0-9]+)?$")
_has "$W/teams/work/records/gn/manifest.yml" "files: {local: 1}"
_has "$W/z/work/records/gn/manifest.yml" "files: {local: 1}"

* META-05d. Is a copy that fails said, with the run ending as it would have?
_settings
global dw_mode "producer"
global teamsWrkData "$W/dep"
global dw_records_dir "work/records"
_put "$W/afile" "a file, not a folder"
global teamsFolderCanonical "$W/afile/sub"
_said "Run record NOT copied to teams" dw_run, sector(gn)
_in_log "The next run that reaches it copies it."
_lastrun gn
confirm file "`r(dir)'/run.json"

* META-05e. Do dw_records_mirror off, and a records folder outside the repository, keep a producer's record local?
_settings
global dw_mode "producer"
global teamsWrkData "$W/dep"
global dw_records_dir "work/records"
global teamsFolderCanonical "$W/teams"
global dw_records_mirror "0"
dw_run, sector(gn)
local n5 = substr("`r(run_dir)'", strrpos("`r(run_dir)'", "/") + 1, .)
confirm file "`r(run_dir)'/run.json"
capture confirm file "$W/teams/work/records/gn/runs/`n5'/run.json"
assert _rc != 0
global dw_records_mirror ""
global dw_records_dir "$W/outside_records"
dw_run, sector(gn)
assert strpos("`r(run_dir)'", "$W/outside_records/gn/runs/") == 1
confirm file "`r(run_dir)'/run.json"
capture confirm file "$W/teams/outside_records/gn/runs/nul"
assert _rc != 0
mata: st_local("nteams", strofreal(_tst_ndirs("$W/teams")))
assert `nteams' == 1

* META-05f. Does a reviewer's run copy nothing to the stores, and a producer's run none of a reviewer's runs?
* Review of #575: dw_save writes nothing to the stores in reviewer mode either.
_settings
global dw_records_dir "work/records"
global teamsFolderCanonical "$W/teams_r"
capture mkdir "$W/teams_r"
dw_run, sector(gn)
local nr = substr("`r(run_dir)'", strrpos("`r(run_dir)'", "/") + 1, .)
confirm file "`r(run_dir)'/run.json"
mata: st_local("nstore", strofreal(_tst_ndirs("$W/teams_r")))
assert `nstore' == 0
global dw_mode "producer"
global teamsWrkData "$W/dep"
dw_run, sector(gn)
local np = substr("`r(run_dir)'", strrpos("`r(run_dir)'", "/") + 1, .)
confirm file "$W/teams_r/work/records/gn/runs/`np'/run.json"
capture confirm file "$W/teams_r/work/records/gn/runs/`nr'/run.json"
assert _rc != 0

* META-05g. Is a producer's run whose run.json a crash cut short left out of the stores (#581)?
_settings
global dw_mode "producer"
global teamsWrkData "$W/dep"
global dw_records_dir "work/records"
global teamsFolderCanonical "$W/teams_g"
capture mkdir "$W/teams_g"
local cut "$P/work/records/gn/runs/20261201T000000Z_producer_tester"
capture mkdir "`cut'"
_put "`cut'/run.json" "{" `"  "format": "dw_run.record/1","'
dw_run, sector(gn)
local ng = substr("`r(run_dir)'", strrpos("`r(run_dir)'", "/") + 1, .)
confirm file "$W/teams_g/work/records/gn/runs/`ng'/run.json"
mata: st_local("there", strofreal(direxists("$W/teams_g/work/records/gn/runs/20261201T000000Z_producer_tester")))
assert `there' == 0
erase "`cut'/run.json"
rmdir "`cut'"

* META-05h. When another run copies a run's folder between the listing and the rename, is nothing said and nothing left behind (#581)?
global teamsFolderCanonical "$W/teams_h"
capture mkdir "$W/teams_h"
global DW_TEST_RACE "1"
_run "$W/t.log" dw_run, sector(gn)
global DW_TEST_RACE ""
assert r(rc) == 0
_not_in_log "NOT copied"
_lastrun gn
mata: st_local("there", strofreal(direxists("$W/teams_h/work/records/gn/runs/`r(name)'")))
assert `there' == 1
mata: st_local("left", strofreal(rows(dir("$W/teams_h/work/records/gn/runs", "dirs", ".*", 0))))
assert `left' == 0

* META-05i. Does the manifest go in under another name first: when that fails, does the store keep its copy whole, with nothing beside it, and is it said (#581)?
_put "$P/work/records/gn/manifest.yml" "files: {local: 2}"
_put "$W/teams_h/work/records/gn/manifest.yml" "files: {shared: 2}"
global DW_TEST_NOREPLACE "1"
_said "could not copy the manifest of gn" dw_run, sector(gn)
global DW_TEST_NOREPLACE ""
_has "$W/teams_h/work/records/gn/manifest.yml" "files: {shared: 2}"
mata: st_local("beside", strofreal(rows(dir("$W/teams_h/work/records/gn", "files", ".*", 0))))
assert `beside' == 0
* the move itself, and Java's where there is no shell (Stata 17 and later)
dw_run, sector(gn)
_has "$W/teams_h/work/records/gn/manifest.yml" "files: {local: 2}"
if c(stata_version) >= 17 {
    _put "$P/work/records/gn/manifest.yml" "files: {local: 3}"
    global DW_TEST_NOSHELL "1"
    dw_run, sector(gn)
    global DW_TEST_NOSHELL ""
    global DW_SHELL_OK ""
    _has "$W/teams_h/work/records/gn/manifest.yml" "files: {local: 3}"
}
mata: st_local("beside", strofreal(rows(dir("$W/teams_h/work/records/gn", "files", ".*", 0))))
assert `beside' == 0

* META-06. Does report: true write the detailed report in the run's folder, or beside the log?
_settings
global dw_records_dir "work/records"
global T_DIFF "cm/finish"
dw_run, sector(cpd) domain(cm)
assert "`r(verdict)'" == "differs"
_has "`r(run_dir)'/compare/CPD/PT_CM.dta_compare.md" "REF_AREA"
_has "`r(run_dir)'/log.txt" "REPRODUCIBILITY ALERT: PT_CM.dta DIFFERS from the canonical reference"
_has "`r(run_dir)'/log.txt" "report: `r(run_dir)'/compare/CPD/PT_CM.dta_compare.md"
_has "`r(run_dir)'/run.json" `""file": "compare/CPD/PT_CM.dta_compare.md""'
_settings
global T_DIFF "cm/finish"
dw_run, sector(cpd) domain(cm) log_file(logs/rep.txt)
confirm file "$P/logs/compare/CPD/PT_CM.dta_compare.md"

* META-07. Do the report's settings reach the report: the units split by base_units_pattern, under the plan's level names?
_settings
_put "$P/p_rep.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA], report: true, unit_col: REF_AREA, base_units_pattern: '^A', level_names: [countries, groups], max_lines: 5}"
global T_DIFF "gn/01"
dw_run, plan(p_rep.yml) log_file(logs/rep2.txt)
assert "`r(verdict)'" == "differs"
_has "$P/logs/compare/gn/dw_gn.dta_compare.md" "countries"
_has "$P/logs/compare/gn/dw_gn.dta_compare.md" "groups"

* META-07b. Does refresh: false keep the report that is there, and say it is of an earlier run (#615)?
_settings
_put "$P/logs/compare/gn/dw_gn.dta_compare.md" "kept"
_put "$P/p_rep.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA], report: true, refresh: false}"
global T_DIFF "gn/01"
dw_run, plan(p_rep.yml) log_file(logs/rep2.txt)
_has "$P/logs/compare/gn/dw_gn.dta_compare.md" "kept"
_hasnt "$P/logs/compare/gn/dw_gn.dta_compare.md" "Comparison report"
_has "$P/logs/rep2.txt" "(of an earlier run, kept: refresh is false)"
_put "$P/p_rep.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA], report: true, refresh: true}"
dw_run, plan(p_rep.yml) log_file(logs/rep2.txt)
_has "$P/logs/compare/gn/dw_gn.dta_compare.md" "Comparison report"
_has "$P/logs/compare/gn/dw_gn.dta_compare.md" "> - **Produced by:**"

* META-08. Is a records folder that .. takes out of the repository kept local, with nothing written beside the shared store?
_settings
global dw_mode "producer"
global teamsWrkData "$W/dep"
global dw_records_dir "../records_up"
global teamsFolderCanonical "$W/teams/deep"
dw_run, sector(gn)
assert strpos("`r(run_dir)'", "$W/records_up/gn/runs/") == 1
confirm file "`r(run_dir)'/run.json"
mata: st_local("beside", strofreal(direxists("$W/teams/records_up") | direxists("$W/teams/deep")))
assert `beside' == 0

* META-09. Does a report run without unit_col, with no levels when the plan gives no base units, as in R?
* Review of #579: the output's file name took the place of the plan's base units.
local rep "$P/logs/compare/gn/dw_gn.dta_compare.md"
_settings
_put "$P/p_rep9.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA], report: true}"
global T_DIFF "gn/01"
capture erase "`rep'"
dw_run, plan(p_rep9.yml) log_file(logs/rep9.txt)
assert "`r(verdict)'" == "differs"
confirm file "`rep'"
_settings
_put "$P/p_rep9.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA], report: true, unit_col: REF_AREA}"
global T_DIFF "gn/01"
capture erase "`rep'"
dw_run, plan(p_rep9.yml) log_file(logs/rep9.txt)
assert "`r(verdict)'" == "differs"
_hasnt "`rep'" "## Levels"

* META-10. With no UTC clock, do started and finished in run.json give the local time, without Z (#581)?
_settings
global dw_records_dir "work/records"
global DW_TEST_NOCLOCK "1"
dw_run, sector(gn)
global DW_TEST_NOCLOCK ""
local rj "`r(run_dir)'/run.json"
_dw_json using "`rj'", keys(started finished)
assert r(ok) == 1
assert ustrregexm("`r(v1)'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$")
assert ustrregexm("`r(v2)'", "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$")
* with the clock: UTC, in Z
dw_run, sector(gn)
local rj "`r(run_dir)'/run.json"
_dw_json using "`rj'", keys(started finished)
assert ustrregexm("`r(v1)'", "Z$") & ustrregexm("`r(v2)'", "Z$")

*========================================================================
* DOC
*========================================================================

* DOC-01. Does the help of dw_run say what differs from R, under that heading?
_has "$REPO/stata/src/dw_run.sthlp" "{title:Differences from R}"
_has "$REPO/stata/src/dw_run.sthlp" "indicator register"
_has "$REPO/stata/src/dw_run.sthlp" "quit_on_failure"
_has "$REPO/stata/src/dw_run.sthlp" "dw_log_output"

* DOC-02. Does the help of dw_run name every option of the command, and every result it returns?
foreach o in sector domain indicator action on_error plan log_file nolog strict verbose debug {
    _has "$REPO/stata/src/dw_run.sthlp" "{opt `o'"
}
foreach r in verdict log_file run_dir n_steps n_ok n_error n_skipped n_nodes n_outputs n_comparisons n_differing n_problems {
    _has "$REPO/stata/src/dw_run.sthlp" "r(`r')"
}

* DOC-03. Do the three commands have a help file with examples, listed in the package file?
foreach c in dw_run dw_run_indicators dw_run_scope {
    _has "$REPO/stata/src/`c'.sthlp" "{title:Examples}"
    _has "$REPO/stata/cso_toolkit.pkg" "src/`c'.ado"
    _has "$REPO/stata/cso_toolkit_help.pkg" "src/`c'.sthlp"
}

*========================================================================
* XPLAT
*========================================================================

* XPLAT-01. Does each level give the steps, the codes and the verdict that R's dw_run() gives for the parity case (conformance/cases/run_plan_levels.json)?
_settings
_put "$P/p_parity.yml" "code_root: code" "sectors:" "  gn:" "    selects: indicators" "    steps: [gn/01.do]" "    compare:" ///
    "      - {output: gn/dw_gn.dta, reference: canonical, by: [INDICATOR, REF_AREA]}" ///
    "  cpd:" "    setup: [cpd/setup.do]" "    domains:" "      cm:" "        setup: [cpd/cm/setup.do]" "        indicators:" ///
    "          - {code: A, script: cpd/cm/A.do, output: CPD/cm/A.dta}" ///
    "          - {code: B, script: cpd/cm/B.do, output: CPD/cm/B.dta, needs: [A]}" ///
    "        finish: [cpd/cm/finish.do]" "        compare:" ///
    "          - {output: CPD/PT_CM.dta, reference: canonical, by: [INDICATOR, REF_AREA]}"
dw_run, plan(p_parity.yml) nolog
assert strtrim("$TRAIL") == "gn/01: cpd/setup: cm/setup: cm/A:A cm/B:B cm/finish:"
global TRAIL ""
dw_run, plan(p_parity.yml) sector(cpd) domain(cm) nolog
assert strtrim("$TRAIL") == "cpd/setup: cm/setup: cm/A:A cm/B:B cm/finish:"
global TRAIL ""
dw_run, plan(p_parity.yml) indicator(B) nolog
assert strtrim("$TRAIL") == "cpd/setup:A+B cm/setup:A+B cm/A:A cm/B:B"
assert "`r(verdict)'" == "unverified"
global TRAIL ""
dw_run, plan(p_parity.yml) sector(gn) indicator(GN_A) nolog
assert strtrim("$TRAIL") == "gn/01:GN_A"
assert "`r(verdict)'" == "clean"
dw_run, plan(p_parity.yml) indicator(B) action(plan)
assert "`r(step1_kind)' `r(step2_kind)' `r(step3_kind)' `r(step4_kind)'" == "setup setup indicator indicator"

* XPLAT-02. Does the list of action(plan) have the line shapes of R's list?
_settings
_said "would run 2 step(s), from" dw_run, sector(gn) indicator(GN_A) action(plan)
_in_log "1 gn steps gn/01.do [dw_run_indicators: GN_A]"
_in_log "2 gn compare gn/dw_gn.dta against canonical (only GN_A)"
_said "5 cpd/cm indicator cpd/cm/C.do -> CPD/cm/C.dta (compared with canonical)" dw_run, sector(cpd) action(plan)
_in_log "7 cpd/cm compare CPD/PT_CM.dta against canonical, with a report"

* XPLAT-03. Outside a run, does dw_run_scope read DW_SCOPE_DOMAINS and DW_SCOPE_INDICATORS as R does: split on commas, trimmed, each once?
_settings
global DW_SCOPE_DOMAINS "cm, pt,,cm"
global DW_SCOPE_INDICATORS ""
_said "Outside a dw_run call, the scope comes from" dw_run_scope
dw_run_scope
assert "`r(sector)'" == "" & "`r(domain)'" == "cm pt" & "`r(indicator)'" == ""
global DW_SCOPE_INDICATORS " A ,B"
dw_run_scope
assert "`r(indicator)'" == "A B"
* the values are said once, not at every call
_run "$W/t.log" dw_run_scope
_not_in_log "Outside a dw_run call"
* dw_run itself never reads them
global DW_SCOPE_DOMAINS "pt"
dw_run, sector(cpd) action(plan)
assert r(n_steps) == 11
_settings

* XPLAT-04. Is the toolkit's plan template read as R reads it: the same steps, in the same order, once its R scripts are do-files?
_settings
capture mkdir "$W/tmpl"
capture mkdir "$W/tmpl/code"
mata: _tst_template("$REPO/templates/metadata/run_plan.yml", "$W/tmpl")
global projectFolder "$W/tmpl"
dw_run, action(plan)
assert r(n_steps) == 11
local kinds ""
local nodes ""
forvalues i = 1/11 {
    local kinds "`kinds' `r(step`i'_kind)'"
    local nodes "`nodes' `r(step`i'_node)'"
}
assert strtrim("`kinds'") == "steps steps compare setup setup indicator indicator indicator finish compare steps"
local nodes : list uniq nodes
assert "`nodes'" == "gn cpd cpd/cm cpd/pt"
* gn says selects: indicators, so one of its codes can be planned alone
dw_run, sector(gn) indicator(XX_CODE) action(plan)
assert r(n_steps) == 3 & "`r(step1_kind)' `r(step2_kind)' `r(step3_kind)'" == "steps steps compare"
assert "`r(step1_indicators)'" == "XX_CODE" & "`r(step2_indicators)'" == "XX_CODE" & "`r(step3_indicators)'" == "XX_CODE"
assert "$TRAIL" == ""
_settings

*========================================================================
* INT
*========================================================================

* INT-01. Are the branch and the commit read from git when the project profile does not give them?
_settings
dw_run, sector(gn) log_file(logs/git.txt)
mata: st_local("ok", strofreal(sum(ustrregexm(cat("$P/logs/git.txt"), "Branch: trunk \| Commit: [0-9a-f]{7} \| User: tester")) == 1))
assert `ok'
_has "$P/logs/git.txt" "the project profile sets neither repoBranch nor repoCommit, so the check that the checkout has not moved was skipped."
global dw_records_dir "work/records"
dw_run, sector(gn)
_has "`r(run_dir)'/run.json" `""branch": "trunk""'
mata: st_local("ok", strofreal(sum(ustrregexm(cat("`r(run_dir)'/run.json"), `""commit": "[0-9a-f]{7}""')) == 1))
assert `ok'

* INT-02. Does each step start in the repository root, whatever the step before it did to the working directory?
_settings
_put "$P/code/gn/away.do" `"cd "$W""'
_put "$P/code/gn/where.do" "global T_WHERE = c(pwd)"
_put "$P/p_cd.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/away.do, gn/where.do]"
global T_WHERE ""
dw_run, plan(p_cd.yml) nolog
assert r(n_ok) == 2
assert subinstr("$T_WHERE", "\", "/", .) == "$P"
assert c(pwd) == "`pwd0'"

* INT-03. Does a run go on, compare its output and keep its log and its record, when a step clears everything and closes every log?
* (clear all drops the programs of this suite too, so only INT-04, which uses none, comes after it)
_settings
global dw_records_dir "work/records"
clear
quietly set obs 1
gen str3 REF_AREA = "AAA"
gen double OBS_VALUE = 1
quietly save "$W/dep/gn/wiped.dta", replace
clear
_put "$P/code/gn/wipe.do" "clear all" "capture log close _all" "global T_WIPED 1"
_put "$P/code/gn/after.do" "clear" "quietly set obs 1" `"gen str3 REF_AREA = "AAA""' "gen double OBS_VALUE = 1" ///
    `"quietly save "$W/sb/gn/wiped.dta", replace"' "global T_AFTER 1"
_put "$P/p_wipe.yml" "code_root: code" "sectors:" "  gn:" "    steps: [gn/wipe.do, gn/after.do]" "    compare:" ///
    "      - {output: gn/wiped.dta, reference: canonical, by: [REF_AREA]}"
global T_WIPED ""
global T_AFTER ""
dw_run, plan(p_wipe.yml)
assert "$T_WIPED" == "1" & "$T_AFTER" == "1"
assert "`r(step1_status)'" == "ok" & "`r(step2_status)'" == "ok" & r(n_error) == 0
assert "`r(verdict)'" == "clean" & r(n_comparisons) == 1 & r(n_differing) == 0
local rdw "`r(run_dir)'"
assert "$DW_RUN_ACTIVE" == ""
assert c(pwd) == "`pwd0'"
confirm file "`rdw'/run.json"
foreach t in "Completed gn/wipe.do" "Completed gn/after.do" "Compared wiped.dta against" "Run summary:" {
    mata: st_local("ok", strofreal(sum(strpos(cat("`rdw'/log.txt"), "`t'") :> 0) > 0))
    assert `ok'
}
mata: st_local("ok", strofreal(sum(strpos(cat("`rdw'/run.json"), char(34) + "verdict" + char(34) + ": " + char(34) + "clean" + char(34)) :> 0) > 0))
assert `ok'

* INT-04. Does each step run under the version of this Stata, c(stata_version), as one typed in a new session (#581)?
* (After INT-03's clear all: it uses no program of this suite.)
tempname fh
file open `fh' using "$P/code/gn/ver.do", write text replace
file write `fh' "global T_VER = c(version)" _n
file close `fh'
file open `fh' using "$P/p_ver.yml", write text replace
file write `fh' "code_root: code" _n "sectors:" _n "  gn:" _n "    steps: [gn/ver.do]" _n
file close `fh'
global T_VER ""
dw_run, plan(p_ver.yml) nolog
assert "$T_VER" != "" & $T_VER == c(stata_version)

foreach g in TRAIL SCOPES T_FAIL T_DIFF T_NOOUT T_NOTE T_WHERE T_WIPED T_AFTER T_VER W P REPO USERNAME dw_records_dir dw_records_mirror ///
    teamsFolderCanonical dwZDrive dw_z_available repoBranch repoCommit dw_run_plan projectFolder teamsWrkData ///
    teamsWrkDataCanonical dw_mode dw_verbose DW_TEST_RACE DW_TEST_NOREPLACE DW_TEST_NOCLOCK {
    global `g' ""
}
capture macro drop DW_SCOPE_*
display as result "test_dw_run: all checks passed"
global cert_suite_done 1
