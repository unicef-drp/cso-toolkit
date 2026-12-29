*! test_dw_compare.do -- dw_compare's counts, tolerance, returns, report and refusals.
*
* The Stata unit tests the QA audit asked for (io-core gap 25). The parity
* cases compare_counts and compare_same_file check the counts and the
* same-file refusal across languages; this suite checks the rest:
* added / removed / common rows and changed cells, r(col_changed) and
* r(col_identical), tol(), missing values, a column on one side only,
* valuevars(), the report() file, and the refusals (a missing file, the same
* file twice, an id variable missing on one side, ids that are not unique,
* no value column), each with the envelope. The data in memory is kept.
* Check DET-05: r(n_changed_rows) beside the cells, and strings folded as in R
* and Python (step 4, decision 7, docs/qa-audit-2026-12-05/decisions.md).
* Check EDGE-03: one missing id on each side is accepted and matched; two with
* the same missing id are duplicates (#512).
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_compare.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
global dw_mode ""

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_compare_`stamp'"
capture mkdir "`d'"
local lf "`d'/run.log"

* Reference: ids 1-4. Current: id 4 removed, ids 5 and 6 added; on the common ids,
* v moves by 0.5 (id 2) and by 1e-10 (id 3), s changes (id 1), w is the same.
clear
quietly set obs 4
gen id = _n
gen double v = 10 * _n
gen str3 s = "a" + string(_n)
gen w = 7
quietly save "`d'/ref.dta"
replace v = v + 0.5 if id == 2
replace v = v + 1e-10 if id == 3
replace s = "zz" if id == 1
quietly drop if id == 4
quietly set obs 4
replace id = 5 in 4
replace v = 50 in 4
replace s = "a5" in 4
replace w = 7 in 4
quietly set obs 5
replace id = 6 in 5
replace v = 60 in 5
replace s = "a6" in 5
replace w = 7 in 5
quietly save "`d'/cur.dta"

* DET-01. counts and returns, with the default tolerance (1e-5)
_run "`lf'" dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(id)
assert r(rc) == 0
dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(id)
assert r(n_ref) == 4 & r(n_cur) == 5
assert r(n_added) == 2 & r(n_removed) == 1 & r(n_common) == 3
assert r(n_changed) == 2 & r(n_changed_rows) == 2
assert `"`r(col_changed)'"' == " v(1) s(1)"
assert `"`r(col_identical)'"' == " w"
_log_has "`lf'" "dw_compare [dw_compare]"
assert "`r(found)'" == "1"

* DET-02. tol(): 0.5 within tol(1); 1e-10 counted with tol(1e-12)
quietly dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(id) tol(1)
assert r(n_changed) == 1 & `"`r(col_changed)'"' == " s(1)"
quietly dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(id) tol(1e-12)
assert r(n_changed) == 3 & `"`r(col_changed)'"' == " v(2) s(1)"
assert r(n_changed_rows) == 3

* DET-03. a ".dta" is added to a name without one; valuevars() limits the columns
quietly dw_compare, current("`d'/cur") reference("`d'/ref") idvars(id) valuevars(s w)
assert r(n_changed) == 1
assert `"`r(col_changed)'"' == " s(1)" & `"`r(col_identical)'"' == " w"

* EDGE-01. missing values: missing on one side is a change, missing on both is not
clear
quietly set obs 3
gen id = _n
gen x = cond(_n == 1, ., _n)
quietly save "`d'/mref.dta"
replace x = . if id == 2
quietly save "`d'/mcur.dta"
quietly dw_compare, current("`d'/mcur.dta") reference("`d'/mref.dta") idvars(id)
assert r(n_changed) == 1 & `"`r(col_changed)'"' == " x(1)"

* DATA-01. a column on one side only is left out, as the help says ("all non-id
*    columns common to both files"); it does not stop the comparison
use "`d'/ref.dta", clear
gen only_ref = 1
quietly save "`d'/ref_extra.dta"
use "`d'/cur.dta", clear
gen only_cur = 1
quietly save "`d'/cur_extra.dta"
_run "`lf'" dw_compare, current("`d'/cur_extra.dta") reference("`d'/ref_extra.dta") idvars(id)
assert r(rc) == 0
quietly dw_compare, current("`d'/cur_extra.dta") reference("`d'/ref_extra.dta") idvars(id)
assert r(n_changed) == 2
assert `"`r(col_changed)'"' == " v(1) s(1)" & `"`r(col_identical)'"' == " w"
assert "`r(col_only_ref)'" == "only_ref" & "`r(col_only_cur)'" == "only_cur"
_log_has "`lf'" "columns only in reference : only_ref"
assert "`r(found)'" == "1"

* META-01. report(): the detailed report, with the label
*    (test_dw_compare_report.do checks the report itself)
_run "`lf'" dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(id) ///
    report("`d'/cmp.md") label(wave2)
assert r(rc) == 0
* The names are in code spans; the report's backticks read as BT here, as a
* backtick in a Stata string would start a macro.
python: import sfi; t = open(sfi.Macro.getLocal("d") + "/cmp.md", encoding="utf-8").read().replace(chr(96), "BT").splitlines(); sfi.Macro.setLocal("md", "|".join(t))
foreach line in "# Comparison report: wave2" "- Key: BTidBT" "| In the reference | 4 |" ///
    "| In the current data | 5 |" "| Added (only in the current data) | 2 |" ///
    "| Removed (only in the reference) | 1 |" "| Same on both sides | 1 |" "| Changed | 2 |" ///
    "| BTsBT | 1 |" "| BTvBT | 1 |" {
    assert strpos(`"|`md'|"', `"|`line'|"') > 0
}

* DET-04. the data in memory is kept, after a comparison and after a refusal
clear
quietly set obs 2
gen keepme = _n
quietly dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(id)
assert _N == 2 & keepme[2] == 2
capture dw_compare, current("`d'/nope.dta") reference("`d'/ref.dta") idvars(id)
assert _rc == 601
assert _N == 2 & keepme[2] == 2

* ERR-01. refusals, each with the envelope
* ERR-01a. a missing file: r(601)
_run "`lf'" dw_compare, current("`d'/nope.dta") reference("`d'/ref.dta") idvars(id)
assert r(rc) == 601
* (the log wraps the long temp path mid-word, so only the text before it)
foreach t in "[cso_toolkit.dw_compare] FILE_NOT_FOUND: File not found (current):" "Fix:" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
* ERR-01b. the same file twice: r(198)
_run "`lf'" dw_compare, current("`d'/ref.dta") reference("`d'/ref") idvars(id)
assert r(rc) == 198
foreach t in "[cso_toolkit.dw_compare] current() and reference() are the same file" "Fix:" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
* ERR-01c. an id variable missing on one side: r(198), naming it and the side
use "`d'/cur.dta", clear
rename id code
quietly save "`d'/cur_noid.dta"
_run "`lf'" dw_compare, current("`d'/cur_noid.dta") reference("`d'/ref.dta") idvars(id)
assert r(rc) == 198
foreach t in "[cso_toolkit.dw_compare] idvars() [id] not found in current" "Fix:" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
_run "`lf'" dw_compare, current("`d'/ref.dta") reference("`d'/cur_noid.dta") idvars(id)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_compare] idvars() [id] not found in reference"
assert "`r(found)'" == "1"
* ERR-01d. a valuevars() column missing from either side: r(198)
_run "`lf'" dw_compare, current("`d'/cur.dta") reference("`d'/ref_extra.dta") idvars(id) valuevars(v only_ref)
assert r(rc) == 198
foreach t in "[cso_toolkit.dw_compare] valuevars() [only_ref] not found in current" "Fix:" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
_run "`lf'" dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(id) valuevars(v nope)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_compare] valuevars() [v nope] not found in reference"
assert "`r(found)'" == "1"
* ERR-01e. ids that are not unique: isid's r(459)
use "`d'/cur.dta", clear
replace id = 1 if id == 2
quietly save "`d'/cur_dup.dta"
_run "`lf'" dw_compare, current("`d'/cur_dup.dta") reference("`d'/ref.dta") idvars(id)
assert r(rc) == 459
foreach t in "[cso_toolkit.dw_compare] KEYS_NOT_UNIQUE: idvars [id] do not uniquely identify current" "Fix:" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}

* ERR-01f. no value column: r(198)
use "`d'/ref.dta", clear
keep id
quietly save "`d'/ref_idonly.dta"
quietly save "`d'/cur_idonly.dta"
_run "`lf'" dw_compare, current("`d'/cur_idonly.dta") reference("`d'/ref_idonly.dta") idvars(id)
assert r(rc) == 198
foreach t in "[cso_toolkit.dw_compare] No value columns to compare" "Fix:" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}

* EDGE-02. an empty side is compared, with a warning, as in R and Python (step 4,
*    decision 6, docs/qa-audit-2026-12-05/decisions.md): an empty reference
*    is a first deposit (every current row added), an empty current reports
*    every reference row removed. A missing current file still stops with
*    601 (ERR-01a); a missing reference file is a first deposit (check EDGE-05).
use "`d'/ref.dta", clear
quietly drop if 1
quietly save "`d'/ref_empty.dta"
use "`d'/cur.dta", clear
quietly drop if 1
quietly save "`d'/cur_empty.dta"
foreach side in reference current {
    if "`side'" == "reference" local args current("`d'/cur.dta") reference("`d'/ref_empty.dta")
    else local args current("`d'/cur_empty.dta") reference("`d'/ref.dta")
    quietly log using "`lf'", text replace name(_sg)
    capture noisily dw_compare, `args' idvars(id)
    local rc = _rc
    local na = r(n_added)
    local nr = r(n_removed)
    quietly log close _sg
    assert `rc' == 0
    if "`side'" == "reference" assert `na' == 5 & `nr' == 0
    else assert `na' == 0 & `nr' == 4
    foreach t in "[cso_toolkit.dw_compare] COMPARE_`=upper("`side'")'_EMPTY: `side' is empty" "Fix:" {
        _log_has "`lf'" "`t'"
        assert "`r(found)'" == "1"
    }
}
* No warning on a normal comparison.
quietly log using "`lf'", text replace name(_sg)
dw_compare, current("`d'/cur.dta") reference("`d'/ref.dta") idvars(id)
quietly log close _sg
assert "`r(warning_codes)'" == ""
_log_has "`lf'" "COMPARE_"
assert "`r(found)'" == "0"
* Two empty files are compared too, with both warnings and nothing added or
* removed, as R and Python compare two zero-row frames (only NULL / None on
* both sides stops there) (#320).
copy "`d'/ref_empty.dta" "`d'/ref_empty2.dta", replace
quietly log using "`lf'", text replace name(_sg)
capture noisily dw_compare, current("`d'/ref_empty.dta") reference("`d'/ref_empty2.dta") idvars(id)
local rc = _rc
local na = r(n_added)
local nr = r(n_removed)
quietly log close _sg
assert `rc' == 0
assert `na' == 0 & `nr' == 0
foreach t in "COMPARE_REFERENCE_EMPTY: reference is empty" "COMPARE_CURRENT_EMPTY: current is empty" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
* DET-05. changed rows beside changed cells; strings folded as in R and Python:
*     trimmed, and "", "NA", "N/A", "NULL" and "." read as one value
*     (step 4, decision 7). On the common ids: s "" vs "NA" (id 1), "NULL"
*     vs " N/A " (id 2) and "a" vs " a" (id 5) are the same; s "x" vs "."
*     (id 3) differs; id 4 differs in t (a strL) and in v, one row with two
*     changed cells. u is "." in the reference and "", "NA" or "." in the
*     current: the same. Numbers are not folded.
clear
quietly set obs 5
gen id = _n
gen double v = _n
gen str4 s = ""
replace s = "NULL" in 2
replace s = "x" in 3
replace s = "a" in 4/5
gen strL t = "p"
replace t = "c" in 4
gen str2 u = "."
quietly save "`d'/fref.dta"
replace u = "" in 1
replace u = "NA" in 2
replace s = "NA" in 1
replace s = " N/A " in 2
replace s = "." in 3
replace s = " a" in 5
replace t = "b" in 4
replace v = 40 in 4
quietly save "`d'/fcur.dta"
_run "`lf'" dw_compare, current("`d'/fcur.dta") reference("`d'/fref.dta") idvars(id) ///
    report("`d'/fcmp.md")
assert r(rc) == 0
quietly dw_compare, current("`d'/fcur.dta") reference("`d'/fref.dta") idvars(id)
assert r(n_common) == 5
assert r(n_changed) == 3 & r(n_changed_rows) == 2
assert `"`r(col_changed)'"' == " v(1) s(1) t(1)"
assert `"`r(col_identical)'"' == " u"
foreach t in "changed rows (across common rows) : 2" "changed cells (across common rows) : 3" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
python: import sfi; t = open(sfi.Macro.getLocal("d") + "/fcmp.md", encoding="utf-8").read().replace(chr(96), "BT").splitlines(); sfi.Macro.setLocal("md", "|".join(t))
foreach line in "| Changed | 2 |" "| BTsBT | 1 |" "| BTtBT | 1 |" "| BTvBT | 1 |" {
    assert strpos(`"|`md'|"', `"|`line'|"') > 0
}
*     s alone: only id 3; a value that merely contains "." is not folded
quietly dw_compare, current("`d'/fcur.dta") reference("`d'/fref.dta") idvars(id) valuevars(s)
assert r(n_changed) == 1 & r(n_changed_rows) == 1
use "`d'/fcur.dta", clear
replace s = "a." in 1
quietly save "`d'/fcur2.dta"
quietly dw_compare, current("`d'/fcur2.dta") reference("`d'/fref.dta") idvars(id) valuevars(s)
assert r(n_changed) == 2

* EDGE-03. one missing id on each side is accepted, and the two rows are matched,
*     as in R and Python; two rows with the same missing id are duplicates
*     (#512: -isid- refused one)
clear
quietly set obs 3
gen id = cond(_n == 3, ., _n)
gen double v = _n
quietly save "`d'/kref.dta"
replace v = 9 in 3
quietly save "`d'/kcur.dta"
replace id = . in 2
quietly save "`d'/kcur2.dta"
_run "`lf'" dw_compare, current("`d'/kcur.dta") reference("`d'/kref.dta") idvars(id)
assert r(rc) == 0
quietly dw_compare, current("`d'/kcur.dta") reference("`d'/kref.dta") idvars(id)
assert r(n_added) == 0 & r(n_removed) == 0 & r(n_common) == 3
assert r(n_changed) == 1 & r(n_changed_rows) == 1
foreach side in current reference {
    if "`side'" == "current" local args current("`d'/kcur2.dta") reference("`d'/kref.dta")
    else                     local args current("`d'/kcur.dta") reference("`d'/kcur2.dta")
    _run "`lf'" dw_compare, `args' idvars(id)
    assert r(rc) == 459
    _log_has "`lf'" "[cso_toolkit.dw_compare] KEYS_NOT_UNIQUE: idvars [id] do not uniquely identify `side'"
    assert "`r(found)'" == "1"
}

* EDGE-04. strings are trimmed of every Unicode space, and only "", "NA", "N/A",
*     "NULL" and "." are one value: "nan", "None" and "na" are text (#320)
local nb = uchar(160)
local ideo = uchar(12288)
clear
quietly set obs 7
gen id = _n
gen strL s = ""
replace s = "x" in 1
replace s = "x" in 2
replace s = "" in 3
replace s = "" in 4
replace s = "" in 5
replace s = "" in 6
replace s = "x" in 7
quietly save "`d'/uref.dta"
replace s = "x`nb'" in 1
replace s = "`ideo'x" + char(9) in 2
replace s = "`nb'NA" in 3
replace s = "nan" in 4
replace s = "None" in 5
replace s = "na" in 6
replace s = "x" in 7
quietly save "`d'/ucur.dta"
quietly dw_compare, current("`d'/ucur.dta") reference("`d'/uref.dta") idvars(id) valuevars(s)
assert r(n_changed) == 3 & r(n_changed_rows) == 3

* EDGE-05. only a missing reference file is a first deposit (#320): it is
*     compared as an empty reference, with a warning that names the path,
*     and every current row is added. A reference that exists but cannot be
*     read stops with the envelope: a folder (603), a zero-byte or damaged
*     .dta (610).
quietly log using "`lf'", text replace name(_sg)
capture noisily dw_compare, current("`d'/cur.dta") reference("`d'/no_ref.dta") idvars(id)
local rc = _rc
local na = r(n_added)
local nr = r(n_removed)
local nref = r(n_ref)
quietly log close _sg
assert `rc' == 0
assert `na' == 5 & `nr' == 0 & `nref' == 0
foreach t in "COMPARE_REFERENCE_EMPTY: reference is empty (no file:" "first deposit" "Fix:" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
*     the name without .dta, as the other refusals take it
quietly dw_compare, current("`d'/cur.dta") reference("`d'/no_ref") idvars(id)
assert r(n_added) == 5 & r(n_ref) == 0
* ERR-02. a reference or a current file that exists but cannot be read stops: a folder (603), a zero-byte or damaged .dta (610)
capture mkdir "`d'/ref_folder.dta"
tempname fh
file open `fh' using "`d'/ref_zero.dta", write binary replace
file close `fh'
file open `fh' using "`d'/ref_bad.dta", write text replace
file write `fh' "not a Stata dataset" _n
file close `fh'
foreach f in ref_folder ref_zero ref_bad {
    _run "`lf'" dw_compare, current("`d'/cur.dta") reference("`d'/`f'.dta") idvars(id)
    assert r(rc) == cond("`f'" == "ref_folder", 603, 610)
    foreach t in "[cso_toolkit.dw_compare] reference()" "Only a missing reference is a first deposit." "Fix:" {
        _log_has "`lf'" "`t'"
        assert "`r(found)'" == "1"
    }
}
*     a current file that cannot be read stops the same way
_run "`lf'" dw_compare, current("`d'/ref_zero.dta") reference("`d'/ref.dta") idvars(id)
assert r(rc) == 610
_log_has "`lf'" "[cso_toolkit.dw_compare] current() exists but cannot be read as a Stata dataset"
assert "`r(found)'" == "1"

display as result "PASS: dw_compare counts, tolerance, returns, report and refusals."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
