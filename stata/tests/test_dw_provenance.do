*! test_dw_provenance.do -- dw_provenance_read, dw_provenance_diff, dw_save inputs(), and dw_compare, diagnose / dw_profile_diff.
*
* The parity cases provenance_diff_status and compare_diagnose check the
* statuses and the profile across languages; this suite checks the rest:
* the input record dw_save writes, what dw_provenance_read returns (and a
* missing or invalid sidecar), saving(), the two hashes and flags of
* dw_provenance_diff, its warning and refusals, a custom inputskey(), input
* records that are not usable; and the diagnose profile (ties, top(), a
* string numericvars() column, no difference, the report, dw_profile_diff
* returning what dw_compare, diagnose returns).
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_provenance.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
global dw_mode ""
global dw_verbose ""
global dw_debug ""

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_provenance_`stamp'"
capture mkdir "`d'"
local lf "`d'/run.log"

clear
quietly set obs 2
gen str1 k = cond(_n == 1, "x", "y")
gen double v = _n

*------------------------------------------------------------------
* META-01. dw_save inputs(): the record R and Python write; pairs only
*------------------------------------------------------------------
quietly dw_save, filename(out.csv) path("`d'") idvars(k) overwrite inputs(a.csv aaa "b b.csv" bbb)
quietly _dw_json using "`d'/out.csv.provenance.json", keys(metadata.inputs metadata.inputs[1].file metadata.inputs[1].sha256 metadata.inputs[2].file metadata.inputs[2].sha256)
assert "`r(t1)'" == "array" & "`r(v1)'" == "2"
assert "`r(v2)'" == "a.csv" & "`r(v3)'" == "aaa"
assert "`r(v4)'" == "b b.csv" & "`r(v5)'" == "bbb"
* ERR-01. dw_save inputs(): an odd number of tokens stops with 198 and writes nothing
* An odd number of tokens: refused before anything is written.
_run "`lf'" dw_save, filename(odd.csv) path("`d'") idvars(k) inputs(a.csv aaa b.csv)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_save] inputs() takes pairs"
assert r(found) == "1"
capture confirm file "`d'/odd.csv"
assert _rc != 0

*------------------------------------------------------------------
* META-02. dw_provenance_read
*------------------------------------------------------------------
dw_provenance_read "`d'/out.csv"
assert r(found) == 1
assert strlen("`r(sha256)'") == 64
assert "`r(format)'" == "dw_save.provenance/1"
assert r(rows) == 2 & r(cols) == 2
assert "`r(isid)'" == "k"
assert r(has_inputs) == 1 & r(n_inputs) == 2
assert `"`r(inputs_files)'"' == `"a.csv "b b.csv""'
assert "`r(inputs_sha256)'" == "aaa bbb"
assert `"`r(sidecar)'"' == "`d'/out.csv.provenance.json"
* The sidecar itself reads the same.
local sha "`r(sha256)'"
dw_provenance_read "`d'/out.csv.provenance.json"
assert "`r(sha256)'" == "`sha'"
* No sidecar: r(found) 0, nothing else; saving() copies nothing.
dw_provenance_read "`d'/absent.csv", saving("`d'/none")
assert r(found) == 0 & r(n_inputs) == 0 & "`r(sha256)'" == ""
capture confirm file "`d'/none.provenance.json"
assert _rc != 0
* saving(): the suffix is added; replace is needed the second time.
dw_provenance_read "`d'/out.csv", saving("`d'/keep")
assert `"`r(saved)'"' == "`d'/keep.provenance.json"
confirm file "`d'/keep.provenance.json"
capture dw_provenance_read "`d'/out.csv", saving("`d'/keep")
assert _rc == 602
quietly dw_provenance_read "`d'/out.csv", saving("`d'/keep.provenance.json") replace
* ERR-02. dw_provenance_read: a sidecar that is not valid JSON stops with 610
* Not valid JSON: error 610 with the envelope.
tempname fh
file open `fh' using "`d'/bad.csv.provenance.json", write text replace
file write `fh' `"{"sha256": "x",}"' _n
file close `fh'
_run "`lf'" dw_provenance_read "`d'/bad.csv"
assert r(rc) == 610
_log_has "`lf'" "[cso_toolkit.dw_provenance_read] RECORD_NOT_READABLE: The provenance sidecar is not valid JSON"
assert r(found) == "1"

*------------------------------------------------------------------
* META-03. dw_provenance_diff
*------------------------------------------------------------------
* No previous(): a first run; the flags are missing.
dw_provenance_diff, current("`d'/out.csv")
assert "`r(status)'" == "first_run" & r(same_inputs) == . & r(same_output) == .
assert "`r(current_sha256)'" == "`sha'" & "`r(previous_sha256)'" == ""
* previous() without a sidecar: also a first run.
dw_provenance_diff, current("`d'/out.csv") previous("`d'/absent.csv")
assert "`r(status)'" == "first_run"
* Same data, same inputs: reproduced.
quietly dw_save, filename(out.csv) path("`d'") idvars(k) overwrite inputs(a.csv aaa "b b.csv" bbb)
dw_provenance_diff, current("`d'/out.csv") previous("`d'/keep")
assert "`r(status)'" == "reproduced" & r(same_inputs) == 1 & r(same_output) == 1
assert "`r(previous_sha256)'" == "`r(current_sha256)'"
* Same inputs, other data: output_changed, with the warning unless nowarn.
preserve
quietly replace v = v * 10
quietly dw_save, filename(out.csv) path("`d'") idvars(k) overwrite inputs(a.csv aaa "b b.csv" bbb)
restore
_run "`lf'" dw_provenance_diff, current("`d'/out.csv") previous("`d'/keep")
assert r(rc) == 0
_log_has "`lf'" "[cso_toolkit.dw_provenance_diff] PROVENANCE_OUTPUT_CHANGED: Same inputs as the previous run but a different output"
assert r(found) == "1"
_run "`lf'" dw_provenance_diff, current("`d'/out.csv") previous("`d'/keep") nowarn
_log_has "`lf'" "PROVENANCE_OUTPUT_CHANGED"
assert r(found) == "0"
dw_provenance_diff, current("`d'/out.csv") previous("`d'/keep") nowarn
assert "`r(status)'" == "output_changed" & r(same_inputs) == 1 & r(same_output) == 0
* Inputs changed: added, removed (a name with spaces, quoted) and changed,
* in the current run's order.
quietly dw_save, filename(out.csv) path("`d'") idvars(k) overwrite inputs(z.csv zzz a.csv aaa2 c.csv ccc)
dw_provenance_diff, current("`d'/out.csv") previous("`d'/keep")
assert "`r(status)'" == "inputs_changed" & r(same_inputs) == 0 & r(same_output) == 1
assert "`r(inputs_added)'" == "z.csv c.csv"
assert `"`r(inputs_removed)'"' == `""b b.csv""'
assert "`r(inputs_changed)'" == "a.csv"
* No input record on one side: only the outputs are compared.
quietly dw_save, filename(out.csv) path("`d'") idvars(k) overwrite
dw_provenance_diff, current("`d'/out.csv") previous("`d'/keep")
assert "`r(status)'" == "no_input_record" & r(same_inputs) == . & r(same_output) == 1
* An "inputs" that is not a record (a plain metadata value): not usable.
quietly dw_save, filename(out.csv) path("`d'") idvars(k) overwrite metadata("inputs a.csv")
dw_provenance_read "`d'/out.csv"
assert r(has_inputs) == 0 & r(n_inputs) == 0
* A record without sha256 in one element: not usable, as in R and Python.
file open `fh' using "`d'/part.csv.provenance.json", write text replace
file write `fh' `"{"sha256": "s", "metadata": {"inputs": [{"file": "a.csv", "sha256": "aaa"}, {"file": "b.csv"}]}}"' _n
file close `fh'
dw_provenance_read "`d'/part.csv"
assert r(has_inputs) == 0 & r(n_inputs) == 0 & "`r(inputs_files)'" == ""
* An empty array: not usable either.
file open `fh' using "`d'/empty.csv.provenance.json", write text replace
file write `fh' `"{"sha256": "s", "metadata": {"inputs": []}}"' _n
file close `fh'
dw_provenance_read "`d'/empty.csv"
assert r(has_inputs) == 0
* inputskey(): a record under another name.
file open `fh' using "`d'/k1.csv.provenance.json", write text replace
file write `fh' `"{"sha256": "s1", "metadata": {"sources_in": [{"file": "a.csv", "sha256": "1"}]}}"' _n
file close `fh'
file open `fh' using "`d'/k2.csv.provenance.json", write text replace
file write `fh' `"{"sha256": "s1", "metadata": {"sources_in": [{"file": "a.csv", "sha256": "1"}]}}"' _n
file close `fh'
dw_provenance_diff, current("`d'/k2.csv") previous("`d'/k1.csv") inputskey(sources_in)
assert "`r(status)'" == "reproduced"
dw_provenance_diff, current("`d'/k2.csv") previous("`d'/k1.csv")
assert "`r(status)'" == "no_input_record"
* ERR-03. dw_provenance_diff: a current output without a sidecar stops with 601
* The current run without a sidecar: error 601 with the envelope.
_run "`lf'" dw_provenance_diff, current("`d'/absent.csv") previous("`d'/keep")
assert r(rc) == 601
_log_has "`lf'" "[cso_toolkit.dw_provenance_diff] RECORD_NOT_READABLE: The current output has no provenance sidecar"
assert r(found) == "1"

*------------------------------------------------------------------
* META-04. dw_compare, diagnose and dw_profile_diff
*------------------------------------------------------------------
* Reference ids 1-6; current: ids 1-4 changed (v by 10%, 10%, 20%, 50%;
* s on id 1), id 6 removed, ids 7 and 8 added. g groups the ids: A, A, B,
* B, C, C (a tie between A and B among the changed rows).
clear
quietly set obs 6
gen id = _n
gen str1 g = cond(_n <= 2, "A", cond(_n <= 4, "B", "C"))
gen double v = 10
gen str3 s = "a"
gen str3 t = "1"
quietly save "`d'/dref.dta"
replace v = 11 in 1
replace v = 11 in 2
replace v = 12 in 3
replace v = 15 in 4
replace s = "b" in 1
replace t = "2" in 1
quietly drop in 6
quietly set obs 7
replace id = 7 in 6
replace id = 8 in 7
replace g = "D" in 6/7
replace v = 1 in 6/7
replace s = "a" in 6/7
replace t = "1" in 6/7
quietly save "`d'/dcur.dta"

dw_compare, current("`d'/dcur.dta") reference("`d'/dref.dta") idvars(id g) ///
    valuevars(v s t) numericvars(v t) diagnose report("`d'/diag.md")
assert "`r(diag_columns)'" == "v s t" & "`r(diag_columns_n)'" == "4 1 1"
* Ties keep the valuevars() order; the magnitude rows follow numericvars().
matrix M = r(diag_magnitude)
assert rowsof(M) == 2
local rn : rownames M
assert "`rn'" == "v t"
* v: |abs| 1, 1, 2, 5 and rel 0.1, 0.1, 0.2, 0.5 (R's type-7 quantiles).
assert reldif(M[1, colnumb(M, "abs_q50")], 1.5) < 1e-12
assert reldif(M[1, colnumb(M, "abs_q90")], 4.1) < 1e-12
assert reldif(M[1, colnumb(M, "abs_max")], 5) < 1e-12
assert reldif(M[1, colnumb(M, "rel_q50")], 0.15) < 1e-12
assert reldif(M[1, colnumb(M, "rel_q99")], 0.491) < 1e-12
* t is a string column read as numbers: 1 -> 2.
assert M[2, colnumb(M, "abs_max")] == 1 & M[2, colnumb(M, "rel_max")] == 1
assert "`r(diag_keys)'" == "id g"
assert "`r(diag_changed_1)'" == "1 2 3 4" & "`r(diag_changed_n_1)'" == "1 1 1 1"
assert "`r(diag_changed_pct_1)'" == "25 25 25 25"
* A and B tie (2 each): alphabetical.
assert "`r(diag_changed_2)'" == "A B" & "`r(diag_changed_n_2)'" == "2 2"
assert "`r(diag_changed_pct_2)'" == "50 50"
assert "`r(diag_added_1)'" == "7 8" & "`r(diag_added_2)'" == "D" & "`r(diag_added_n_2)'" == "2"
assert "`r(diag_removed_1)'" == "6" & "`r(diag_removed_2)'" == "C"
assert r(diag_nlines) == 7
assert `"`r(diag_line1)'"' == "diff columns: v(4) s(1) t(1)"
assert `"`r(diag_line2)'"' == "v |abs| q50/q90/q99/max: 1.5 / 4.1 / 4.91 / 5 | rel: 0.15 / 0.41 / 0.491 / 0.5"
assert `"`r(diag_line4)'"' == "changed by id (4 distinct): 1(25%) 2(25%) 3(25%) 4(25%)"
assert `"`r(diag_line6)'"' == "added rows by key -- id: 7(1),8(1) | g: D(2)"
* The profile is written beside the report, as <report>_profile.txt.
mata: st_local("inprof", strofreal(cat(st_local("d") + "/diag_profile.txt")[1] == "diff columns: v(4) s(1) t(1)"))
assert `inprof' == 1
mata: st_local("inprof", strofreal(any(cat(st_local("d") + "/diag_profile.txt") :== "changed by g (2 distinct): A(50%) B(50%)")))
assert `inprof' == 1
mata: st_local("inprof", strofreal(any(cat(st_local("d") + "/diag.md") :== "## Columns that differ")))
assert `inprof' == 1
* top(1): one value per key; top(0) is refused.
quietly dw_compare, current("`d'/dcur.dta") reference("`d'/dref.dta") idvars(id g) diagnose top(1)
assert "`r(diag_changed_1)'" == "1" & "`r(diag_changed_2)'" == "A"
_run "`lf'" dw_compare, current("`d'/dcur.dta") reference("`d'/dref.dta") idvars(id g) diagnose top(0)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_compare] top() must be 1 or more"
assert r(found) == "1"
* Without numericvars(): no magnitude, as R without numeric_value_cols.
quietly dw_compare, current("`d'/dcur.dta") reference("`d'/dref.dta") idvars(id g) diagnose
capture confirm matrix r(diag_magnitude)
assert _rc != 0
* Without diagnose: no profile returned.
quietly dw_compare, current("`d'/dcur.dta") reference("`d'/dref.dta") idvars(id g)
assert "`r(diag_columns)'" == "" & r(diag_nlines) == .
* No difference: an empty profile.
copy "`d'/dref.dta" "`d'/dref2.dta"
quietly dw_compare, current("`d'/dref.dta") reference("`d'/dref2.dta") idvars(id) diagnose
assert r(diag_nlines) == 0 & "`r(diag_columns)'" == "" & "`r(diag_changed_1)'" == ""
* dw_profile_diff returns what dw_compare, diagnose returns.
quietly dw_profile_diff, current("`d'/dcur.dta") reference("`d'/dref.dta") idvars(id g) valuevars(v s t) numericvars(v t)
assert "`r(diag_columns)'" == "v s t" & "`r(diag_changed_2)'" == "A B" & r(n_changed_rows) == 4
matrix P = r(diag_magnitude)
assert mreldif(P, M) < 1e-12

display as result "PASS: dw_provenance_read, dw_provenance_diff, dw_save inputs(), dw_compare diagnose and dw_profile_diff."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
