*! test_dw_save_contract.do -- dw_save's isid contract and sidecar JSON.
*
* Mirrors r/tests/testthat/test-dw_io-save-roundtrip.R and
* python/tests/test_dw_io_mode_contract.py: duplicated ids stop dw_save
* (r(459)) with dw_isid's envelope, and no file or sidecar is written. One
* missing id is accepted; two with the same missing id are duplicates
* (#512). idvars() takes -missok- (a no-op) and -sort- after a comma; any
* other option stops dw_save with r(198) and writes nothing. A sidecar whose title(), sources() and metadata() hold quotes,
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
run "`repo'/stata/tests/_helpers.do"
global dw_mode ""

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_save_contract_`stamp'"
capture mkdir "`d'"
local lf "`d'/run.log"

* ERR-01. duplicated ids: r(459), the envelope, no file and no sidecar
clear
quietly set obs 3
gen id = cond(_n == 3, 2, _n)
gen v = _n
_run "`lf'" dw_save, filename(dupids) path("`d'") idvars(id) overwrite
assert r(rc) == 459
* (the log wraps the long temp path mid-word, so the texts around it; the
*  message prints once: dw_save passes dw_isid's return code on with -exit-)
foreach t in "[cso_toolkit.dw_isid]" "2 duplicate observation(s) on key (id)." "Fix:" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
python: import sfi; t = open(sfi.Macro.getLocal("lf"), encoding="utf-8").read(); sfi.Macro.setLocal("n", str(t.count("something that should be true of your data is not")))
assert "`n'" == "1"
capture confirm file "`d'/dupids.dta"
assert _rc == 601
capture confirm file "`d'/dupids.dta.provenance.json"
assert _rc == 601

* ERR-02. two observations with the same missing id are duplicates: the same
replace id = . in 2/3
_run "`lf'" dw_save, filename(dupids) path("`d'") idvars(id) overwrite
assert r(rc) == 459
capture confirm file "`d'/dupids.dta"
assert _rc == 601
capture confirm file "`d'/dupids.dta.provenance.json"
assert _rc == 601

* EDGE-01. one missing id is accepted, as R and Python accept it, without
*     -missok- (#512: -isid- refused it)
replace id = 2 in 2
_run "`lf'" dw_save, filename(onemiss) path("`d'") idvars(id) overwrite
assert r(rc) == 0
confirm file "`d'/onemiss.dta"
confirm file "`d'/onemiss.dta.provenance.json"

* DET-01. control: unique ids save the file and its sidecar
replace id = 3 in 3
_run "`lf'" dw_save, filename(dupids) path("`d'") idvars(id) overwrite
assert r(rc) == 0
confirm file "`d'/dupids.dta"
confirm file "`d'/dupids.dta.provenance.json"

* EDGE-02. quotes, backslashes, a tab and a newline survive the sidecar's JSON
local tab = char(9)
local nl  = char(10)
local title   `"say "hi" to C:\data\x`tab'end"'
local sources `"line one`nl'line "two""'
local note    `"a\b "c""'
_run "`lf'" dw_save, filename(escapes) path("`d'") idvars(id) overwrite ///
    title(`"`title'"') sources(`"`sources'"') metadata(`"note `note'"')
assert r(rc) == 0
python: import json, sfi; L = sfi.Macro.getLocal; m = json.load(open(L("d") + "/escapes.dta.provenance.json", encoding="utf-8"))["metadata"]; sfi.Macro.setLocal("ok", "1" if (m["title"], m["sources"], m["note"]) == (L("title"), L("sources"), L("note")) else "0"); print(repr((m["title"], m["sources"], m["note"])))
assert "`ok'" == "1"

* DET-02. the file name: ".dta" is added once, and a three-letter name is kept
*    (it was cut to nothing, and filename(gdp) wrote <path>/.dta)
foreach f in gdp gdp.dta abcd.dta {
    capture erase "`d'/`f'"
    capture erase "`d'/gdp.dta"
    capture erase "`d'/abcd.dta"
    capture erase "`d'/.dta"
    _run "`lf'" dw_save, filename(`f') path("`d'") idvars(id) overwrite nosidecar
    assert r(rc) == 0
    local want = cond(substr("`f'", 1, 1) == "g", "gdp.dta", "abcd.dta")
    confirm file "`d'/`want'"
    capture confirm file "`d'/.dta"
    assert _rc == 601
    capture confirm file "`d'/`want'.dta"
    assert _rc == 601
}

* META-01. the sidecar's "isid": the id variables as a JSON array of names, as
*    R and Python write it; "idvars" and "datasignature" are kept. An
*    abbreviated idvars() is expanded.
clear
quietly set obs 3
gen id = _n
gen wave = 1
gen v = _n
foreach spec in "id" "id wave" "i wa" {
    _run "`lf'" dw_save, filename(isid) path("`d'") idvars(`spec') overwrite
    assert r(rc) == 0
    local want = cond("`spec'" == "id", "id", "id wave")
    python: import json, sfi; L = sfi.Macro.getLocal; j = json.load(open(L("d") + "/isid.dta.provenance.json", encoding="utf-8")); sfi.Macro.setLocal("ok", "1" if j.get("isid") == L("want").split() and j.get("idvars") == L("spec") and j.get("datasignature") else "0"); print(repr((j.get("isid"), j.get("idvars"))))
    assert "`ok'" == "1"
}

* DET-03. idvars() with an -isid- option (missok) writes the file and its
*    sidecar: only the names before the comma are expanded, and that is done
*    before anything is written (review of #319: -unab- ran after the save,
*    so the option stopped dw_save with the .dta written and no sidecar).
replace id = . in 3
capture erase "`d'/isid.dta"
capture erase "`d'/isid.dta.provenance.json"
_run "`lf'" dw_save, filename(isid) path("`d'") idvars(id, missok) overwrite
assert r(rc) == 0
confirm file "`d'/isid.dta"
python: import json, sfi; L = sfi.Macro.getLocal; j = json.load(open(L("d") + "/isid.dta.provenance.json", encoding="utf-8")); sfi.Macro.setLocal("ok", "1" if j.get("isid") == ["id"] else "0"); print(repr(j.get("isid")))
assert "`ok'" == "1"

* DATA-01. -sort- after the comma still sorts the saved file by the ids (#512)
clear
quietly set obs 3
gen id = 4 - _n
gen v = _n
capture erase "`d'/sorted.dta"
_run "`lf'" dw_save, filename(sorted) path("`d'") idvars(id, sort) overwrite nosidecar
assert r(rc) == 0
preserve
use "`d'/sorted.dta", clear
local by : sortedby
assert "`by'" == "id"
assert id[1] == 1 & id[3] == 3
restore

* ERR-03. any other option after the comma: r(198), the envelope, no file
capture erase "`d'/badopt.dta"
_run "`lf'" dw_save, filename(badopt) path("`d'") idvars(id, bogus) overwrite nosidecar
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_save] idvars() takes the id variables"
assert "`r(found)'" == "1"
capture confirm file "`d'/badopt.dta"
assert _rc == 601

* ERR-04. a producer's deposit is replaced in a script only with -overwrite-
* and -force- (#614): r(602) and the file as it was, then replaced
global dw_mode "producer"
global teamsWrkDataCanonical "`d'"
clear
quietly set obs 1
gen id = 1
capture erase "`d'/dep.dta"
quietly dw_save, filename(dep) path("`d'") idvars(id) nosidecar
quietly replace id = 2
_run "`lf'" dw_save, filename(dep) path("`d'") idvars(id) overwrite nosidecar
assert r(rc) == 602
foreach t in "Refusing to overwrite an existing producer deposit" "Why:" "Fix: pass -force-" {
    _log_has "`lf'" "`t'"
    assert "`r(found)'" == "1"
}
capture dw_save, filename(dep) path("`d'") idvars(id) force nosidecar
assert _rc == 602
preserve
use "`d'/dep.dta", clear
assert id == 1
restore
quietly dw_save, filename(dep) path("`d'") idvars(id) overwrite force nosidecar
use "`d'/dep.dta", clear
assert id == 2
global dw_mode ""
global teamsWrkDataCanonical ""

* Is a table without rows written with the names of its variables, as in R and Python?
clear
quietly set obs 1
gen str3 iso = "AAA"
gen v = 1
quietly drop in 1
quietly dw_save, filename(norows.csv) path("`d'") idvars(iso) nosidecar
mata: st_local("text", invtokens(cat("`d'/norows.csv")', "|"))
assert `"`text'"' == "iso,v"

display as result "PASS: dw_save writes nothing on bad ids, and its sidecar JSON keeps quotes, backslashes, tabs and newlines."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
