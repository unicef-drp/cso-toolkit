*! test_dw_save_contract.do -- dw_save's isid contract and sidecar JSON.
*
* Mirrors r/tests/testthat/test-dw_io-save-roundtrip.R and
* python/tests/test_dw_io_mode_contract.py: ids that are duplicated or
* missing stop dw_save (r(459)) with the envelope, and no file or sidecar is
* written. A sidecar whose title(), sources() and metadata() hold quotes,
* backslashes, a tab and a newline is valid JSON that reads back to the same
* values (the hand-written escaping, #190). The file name gets ".dta" once,
* and a three-letter name is kept. The sidecar's "isid" lists the id
* variables, as R and Python write it, beside "idvars" and "datasignature"
* (step 4, decision 8, docs/qa-audit-2026-12-05/decisions.md).
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_save_contract.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
global dw_mode ""

program define _run, rclass
    * _run <logfile> <command>: run <command> under a text log; r(rc).
    gettoken lf 0 : 0
    quietly log using "`lf'", text replace name(_sg)
    capture noisily `0'
    local rc = _rc
    quietly log close _sg
    return scalar rc = `rc'
end

program define _log_has, rclass
    * _log_has <logfile> <text>: r(found) = 1 if the log holds <text>, with
    * the log's line wraps and runs of spaces read as one space.
    args lf text
    python: import sfi; t = " ".join(open(sfi.Macro.getLocal("lf"), encoding="utf-8", errors="replace").read().replace("> ", " ").split()); sfi.Macro.setLocal("found", "1" if " ".join(sfi.Macro.getLocal("text").split()) in t else "0")
    return local found "`found'"
end

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_save_contract_`stamp'"
capture mkdir "`d'"
local lf "`d'/run.log"

* 1. duplicated ids: r(459), the envelope, no file and no sidecar
clear
quietly set obs 3
gen id = cond(_n == 3, 2, _n)
gen v = _n
_run "`lf'" dw_save, filename(dupids) path("`d'") idvars(id)
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_save] idvars [id] do not uniquely identify the dataset"
assert "`r(found)'" == "1"
_log_has "`lf'" "Fix:"
assert "`r(found)'" == "1"
capture confirm file "`d'/dupids.dta"
assert _rc == 601
capture confirm file "`d'/dupids.dta.provenance.json"
assert _rc == 601

* 2. a missing id: the same
replace id = . in 3
_run "`lf'" dw_save, filename(dupids) path("`d'") idvars(id)
assert r(rc) == 459
capture confirm file "`d'/dupids.dta"
assert _rc == 601
capture confirm file "`d'/dupids.dta.provenance.json"
assert _rc == 601

* 2b. control: unique ids save the file and its sidecar
replace id = 3 in 3
_run "`lf'" dw_save, filename(dupids) path("`d'") idvars(id)
assert r(rc) == 0
confirm file "`d'/dupids.dta"
confirm file "`d'/dupids.dta.provenance.json"

* 3. quotes, backslashes, a tab and a newline survive the sidecar's JSON
local tab = char(9)
local nl  = char(10)
local title   `"say "hi" to C:\data\x`tab'end"'
local sources `"line one`nl'line "two""'
local note    `"a\b "c""'
_run "`lf'" dw_save, filename(escapes) path("`d'") idvars(id) ///
    title(`"`title'"') sources(`"`sources'"') metadata(`"note `note'"')
assert r(rc) == 0
python: import json, sfi; L = sfi.Macro.getLocal; m = json.load(open(L("d") + "/escapes.dta.provenance.json", encoding="utf-8"))["metadata"]; sfi.Macro.setLocal("ok", "1" if (m["title"], m["sources"], m["note"]) == (L("title"), L("sources"), L("note")) else "0"); print(repr((m["title"], m["sources"], m["note"])))
assert "`ok'" == "1"

* 4. the file name: ".dta" is added once, and a three-letter name is kept
*    (it was cut to nothing, and filename(gdp) wrote <path>/.dta)
foreach f in gdp gdp.dta abcd.dta {
    capture erase "`d'/`f'"
    capture erase "`d'/gdp.dta"
    capture erase "`d'/abcd.dta"
    capture erase "`d'/.dta"
    _run "`lf'" dw_save, filename(`f') path("`d'") idvars(id) nosidecar
    assert r(rc) == 0
    local want = cond(substr("`f'", 1, 1) == "g", "gdp.dta", "abcd.dta")
    confirm file "`d'/`want'"
    capture confirm file "`d'/.dta"
    assert _rc == 601
    capture confirm file "`d'/`want'.dta"
    assert _rc == 601
}

* 5. the sidecar's "isid": the id variables as a JSON array of names, as
*    R and Python write it; "idvars" and "datasignature" are kept. An
*    abbreviated idvars() is expanded.
clear
quietly set obs 3
gen id = _n
gen wave = 1
gen v = _n
foreach spec in "id" "id wave" "i wa" {
    _run "`lf'" dw_save, filename(isid) path("`d'") idvars(`spec')
    assert r(rc) == 0
    local want = cond("`spec'" == "id", "id", "id wave")
    python: import json, sfi; L = sfi.Macro.getLocal; j = json.load(open(L("d") + "/isid.dta.provenance.json", encoding="utf-8")); sfi.Macro.setLocal("ok", "1" if j.get("isid") == L("want").split() and j.get("idvars") == L("spec") and j.get("datasignature") else "0"); print(repr((j.get("isid"), j.get("idvars"))))
    assert "`ok'" == "1"
}

* 6. idvars() with an -isid- option (missok) writes the file and its
*    sidecar: only the names before the comma are expanded, and that is done
*    before anything is written (review of #319: -unab- ran after the save,
*    so the option stopped dw_save with the .dta written and no sidecar).
replace id = . in 3
capture erase "`d'/isid.dta"
capture erase "`d'/isid.dta.provenance.json"
_run "`lf'" dw_save, filename(isid) path("`d'") idvars(id, missok)
assert r(rc) == 0
confirm file "`d'/isid.dta"
python: import json, sfi; L = sfi.Macro.getLocal; j = json.load(open(L("d") + "/isid.dta.provenance.json", encoding="utf-8")); sfi.Macro.setLocal("ok", "1" if j.get("isid") == ["id"] else "0"); print(repr(j.get("isid")))
assert "`ok'" == "1"

display as result "PASS: dw_save writes nothing on bad ids, and its sidecar JSON keeps quotes, backslashes, tabs and newlines."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
