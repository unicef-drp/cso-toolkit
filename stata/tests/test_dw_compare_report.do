*! test_dw_compare_report.do -- dw_compare, report(): the detailed report.
*
* The report of dw_compare, with the units that differ by level. Mirror:
* r/tests/testthat/test-dw_compare-report.R and
* python/tests/test_dw_compare_report.py. The expected text is a shared
* fixture (conformance/fixtures/expected/compare_report.md), so the three
* languages are held to the same bytes.
*  REGR-01: the report is the expected text, byte for byte
*  DET-01: the counts returned add up to those of the report
*  META-01: without unitvar(): the counts, the columns and the sizes only
*  META-02: without baseunits(): every unit in one level
*  META-03: no difference: a report that says so
*  META-04: maxlines() cuts a table and says so
*  EDGE-01: a unit with a bar cannot break a table
*  META-05: with -diagnose-, the profile goes beside the report
*  ERR-01: settings that cannot work are refused, with the fix
*  DET-02: the data in memory is kept
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_compare_report.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
global dw_mode ""

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_cmprep_`stamp'"
capture mkdir "`d'"
local lf "`d'/run.log"

foreach side in reference current {
    _fixture compare_report_`side'.csv
    import delimited using "`r(path)'", clear varnames(1) case(preserve) asdouble
    quietly save "`d'/`side'.dta", replace
}
_fixture expected/compare_report.md
local expected "`r(path)'"

* The bytes of a file.
mata:
string scalar _bytes(string scalar path)
{
    real scalar fh
    string scalar s
    string matrix b
    fh = fopen(path, "r")
    s = ""
    while ((b = fread(fh, 65536)) != J(0, 0, "")) s = s + b
    fclose(fh)
    return(s)
}
end

* The lines of a report, its backticks read as BT (a backtick in a Stata
* string would start a macro), between bars so that a whole line is matched.
capture program drop _report_lines
program define _report_lines, rclass
    args path
    mata: st_local("md", "|" + invtokens(subinstr(cat(st_local("path")), char(96), "BT")', "|") + "|")
    return local md `"`md'"'
end
capture program drop _has_line
program define _has_line
    args md line
    assert strpos(`"`md'"', `"|`line'|"') > 0
end

local full unitvar(REF_AREA) baseunits(AAA BBB CCC DDD) groupvar(INDICATOR) levelnames(countries aggregates)
local both current("`d'/current.dta") reference("`d'/reference.dta") idvars(REF_AREA INDICATOR TIME_PERIOD)

* REGR-01. the report is the expected text, byte for byte
dw_compare, `both' tol(1e-5) label(compare_report) report("`d'/full.md") `full'
* DET-01. the counts returned are those of the report
assert r(n_ref) == 16 & r(n_cur) == 17 & r(n_added) == 5 & r(n_removed) == 4
assert r(n_changed_rows) == 7 & r(n_common) - r(n_changed_rows) == 5
*    but for the header, below the title (#615)
mata: _tb = _bytes(st_local("d") + "/full.md"); _hd = "> - **Produced by:** not recorded" + char(10) + "> - **Mode:** not set" + char(10) + char(10); st_local("nhd", strofreal(strpos(_tb, char(10) + char(10) + _hd) > 0)); st_local("same", strofreal(subinstr(_tb, _hd, "") == _bytes(st_local("expected"))))
assert "`nhd'" == "1"
assert "`same'" == "1"
_report_lines "`d'/full.md"
local md `"`r(md)'"'
_has_line `"`md'"' "| Same on both sides | 5 |"
_has_line `"`md'"' "| countries | 3 | 4 | 5 | 2 | 2 | 1 |"
_has_line `"`md'"' "| aggregates | 3 | 3 | 0 | 5 | 3 | 3 |"
*    a change that lies halfway is rounded up; 10% itself is "10% and over"
_has_line `"`md'"' "| REG_TWO | changed | 2 | 953% | 1,900% |"
_has_line `"`md'"' "| REG_ONE | changed | 3 | 4.00% | 10.0% |"
_has_line `"`md'"' "| 10% and over | 2 |"
_has_line `"`md'"' "| Not measured (the reference is 0 or not a number) | 1 |"

* META-01. without unitvar(): the counts, the columns and the sizes only
dw_compare, `both' tol(1e-5) label(compare_report) report("`d'/plain.md")
_report_lines "`d'/plain.md"
local md `"`r(md)'"'
_has_line `"`md'"' "## Counts"
_has_line `"`md'"' "## Size of the changes in BTOBS_VALUEBT"
_has_line `"`md'"' "## Columns that differ"
assert strpos(`"`md'"', "## Units that differ") == 0
assert strpos(`"`md'"', "Unit column") == 0 & strpos(`"`md'"', "## Levels") == 0

* META-02. without baseunits(): every unit in one level
dw_compare, `both' tol(1e-5) report("`d'/units.md") unitvar(REF_AREA)
_report_lines "`d'/units.md"
local md `"`r(md)'"'
_has_line `"`md'"' "## Units that differ"
_has_line `"`md'"' "Units with a row that differs: 8 of 8."
assert strpos(`"`md'"', "## Levels") == 0 & strpos(`"`md'"', "### ") == 0

* META-03. no difference: a report that says so
quietly copy "`d'/reference.dta" "`d'/reference_copy.dta"
dw_compare, current("`d'/reference_copy.dta") reference("`d'/reference.dta") ///
    idvars(REF_AREA INDICATOR TIME_PERIOD) report("`d'/none.md") unitvar(REF_AREA)
assert r(n_changed_rows) == 0
_report_lines "`d'/none.md"
local md `"`r(md)'"'
_has_line `"`md'"' "No column differs."
_has_line `"`md'"' "No row of the units differs (6 units)."
_has_line `"`md'"' "- Columns compared as numbers, with a tolerance of 0.00001: BTOBS_VALUEBT"
assert strpos(`"`md'"', "## Size of the changes") == 0

* META-04. maxlines() cuts a table and says so
dw_compare, `both' tol(1e-5) report("`d'/cut.md") `full' maxlines(2)
_report_lines "`d'/cut.md"
local md `"`r(md)'"'
_has_line `"`md'"' "The first 2 of 6 lines."
_has_line `"`md'"' "The first 2 of 7 lines."
assert strpos(`"`md'"', "| REG_TWO | changed | 2 |") == 0

* EDGE-01. a unit with a bar cannot break a table
clear
input str3 K double V
"a|b" 1
"c d" 2
end
quietly save "`d'/bar_ref.dta"
quietly replace V = 3 in 2
quietly replace V = 4 in 1
quietly save "`d'/bar_cur.dta"
dw_compare, current("`d'/bar_cur.dta") reference("`d'/bar_ref.dta") idvars(K) report("`d'/bar.md") unitvar(K)
mata: st_local("found", strofreal(any(cat(st_local("d") + "/bar.md") :== "| a\|b | changed | 1 | 300% | 300% |")))
assert "`found'" == "1"
mata: st_local("found", strofreal(any(cat(st_local("d") + "/bar.md") :== "| c d | changed | 1 | 50.0% | 50.0% |")))
assert "`found'" == "1"

* META-05. with -diagnose-, the profile goes beside the report, which stays the same
dw_compare, `both' tol(1e-5) label(compare_report) report("`d'/diag.md") `full' diagnose
local nl = r(diag_nlines)
mata: st_local("same", strofreal(_bytes(st_local("d") + "/diag.md") == _bytes(st_local("d") + "/full.md")))
assert "`same'" == "1"
confirm file "`d'/diag_profile.txt"
mata: st_local("n", strofreal(rows(cat(st_local("d") + "/diag_profile.txt"))))
assert `n' == `nl' & `n' > 0

* ERR-01. settings that cannot work are refused, with the fix
* ERR-01a. the unit is not an id variable
_run "`lf'" dw_compare, `both' report("`d'/bad.md") unitvar(OBS_VALUE)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_compare] unitvar() must be one of the idvars()"
assert "`r(found)'" == "1"
* ERR-01b. base units without a unit variable
_run "`lf'" dw_compare, `both' report("`d'/bad.md") baseunits(AAA)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_compare] baseunits() and groupvar() need unitvar()."
assert "`r(found)'" == "1"
* ERR-01c. the breakdown is the unit
_run "`lf'" dw_compare, `both' report("`d'/bad.md") unitvar(REF_AREA) groupvar(REF_AREA)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_compare] groupvar() is the same variable as unitvar()."
assert "`r(found)'" == "1"
* ERR-01d. two level names that are the same, and one alone
_run "`lf'" dw_compare, `both' report("`d'/bad.md") unitvar(REF_AREA) levelnames(a a)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_compare] levelnames() must be two different names."
assert "`r(found)'" == "1"
capture dw_compare, `both' report("`d'/bad.md") unitvar(REF_AREA) levelnames(a)
assert _rc == 198
* ERR-01e. no line to show
_run "`lf'" dw_compare, `both' report("`d'/bad.md") unitvar(REF_AREA) maxlines(0)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_compare] maxlines() must be 1 or more; it was 0."
assert "`r(found)'" == "1"
* ERR-01f. settings of the report without the report
_run "`lf'" dw_compare, `both' unitvar(REF_AREA)
assert r(rc) == 198
_log_has "`lf'" "describe the report, and report() was not given."
assert "`r(found)'" == "1"
capture confirm file "`d'/bad.md"
assert _rc == 601
* ERR-01g. a folder that does not exist: refused before the files are read
_run "`lf'" dw_compare, `both' report("`d'/no_such_folder/x.md")
assert r(rc) == 601
_log_has "`lf'" "[cso_toolkit.dw_compare] The folder of report() does not exist"
assert "`r(found)'" == "1"

* ERR-01h. norefresh and refsource() without the report
foreach o in norefresh refsource(x.csv) {
    _run "`lf'" dw_compare, `both' `o'
    assert r(rc) == 198
    _log_has "`lf'" "norefresh and refsource() are about the report, and report() was not given."
    assert "`r(found)'" == "1"
}

* META-06. the header: the producer from the record of refsource(), the reviewer in a reviewer's session
tempname fh
file open `fh' using "`d'/src.csv.provenance.json", write text replace
file write `fh' `"{"user": "alice", "written_at": "2026-06-01T23:30:00-0200"}"' _n
file close `fh'
global CSO_USER_ID "Reviewer One"
global dw_mode "reviewer"
dw_compare, `both' report("`d'/head.md") refsource("`d'/src.csv")
_report_lines "`d'/head.md"
local md `"`r(md)'"'
_has_line `"`md'"' "> - **Produced by:** alice, 2026-06-02T01:30:00Z"
_has_line `"`md'"' "> - **Mode:** reviewer"
assert ustrregexm(`"`md'"', "\|> - \*\*Reviewed by:\*\* Reviewer One, [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\|")
global dw_mode ""
global CSO_USER_ID ""

* META-07. norefresh keeps the report and the profile beside it, says so, and still compares
foreach f in kept.md kept_profile.txt {
    file open `fh' using "`d'/`f'", write text replace
    file write `fh' "kept" _n
    file close `fh'
}
_run "`lf'" dw_compare, `both' report("`d'/kept.md") diagnose norefresh
assert r(rc) == 0
_log_has "`lf'" "norefresh: kept the report that was there"
assert "`r(found)'" == "1"
foreach f in kept.md kept_profile.txt {
    _report_lines "`d'/`f'"
    assert `"`r(md)'"' == "|kept|"
}
dw_compare, `both' tol(1e-5) report("`d'/kept.md") norefresh
assert r(n_changed_rows) == 7
dw_compare, `both' report("`d'/kept.md")
_report_lines "`d'/kept.md"
assert strpos(`"`r(md)'"', "|# Comparison report") == 1
*    no report there: written, whatever norefresh says
dw_compare, `both' report("`d'/fresh.md") norefresh
confirm file "`d'/fresh.md"

* DET-02. the data in memory is kept, after a report and after a refusal
clear
quietly set obs 2
gen keepme = _n
quietly dw_compare, `both' report("`d'/keep.md") `full'
assert _N == 2 & keepme[2] == 2
capture dw_compare, `both' report("`d'/bad.md") unitvar(OBS_VALUE)
assert _rc == 198
assert _N == 2 & keepme[2] == 2

display as result "PASS: dw_compare, report(): the detailed report."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
