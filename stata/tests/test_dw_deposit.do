*! test_dw_deposit.do -- dw_check_deposit, dw_fetch_inputs, dw_stage and _dw_files.
*
* The parity cases deposit_fetch_inputs, stage_lifecycle and
* stage_canonical_target check the manifest and the staging lifecycle across
* languages; this suite checks the rest: each dw_check_deposit status and its
* refusals, nostop and frame(); dw_fetch_inputs' nocopy, .gitkeep
* placeholders, a second run, Z: preferred, Teams and Z: disagreeing, and
* r(inputs) feeding dw_save, inputs(); dw_stage outside reviewer mode, a
* staged copy without a sidecar, a sidecar of another type, an input found
* nowhere and staging from Teams; and the _dw_files helpers.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_deposit.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
global dw_mode ""
global dw_verbose "0"
global dw_debug ""
foreach g in teamsFolderCanonical dwZDrive dw_z_available teamsRawData teamsWrkData ///
    teamsFolder teamsRawDataCanonical teamsWrkDataCanonical {
    global `g' ""
}

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_deposit_`stamp'"
capture mkdir "`d'"
local lf "`d'/run.log"

capture program drop _put
program define _put
    * _put <file> <line> [<line> ...]: write the lines, LF-terminated.
    gettoken f 0 : 0
    tempname fh
    capture erase `"`f'"'
    file open `fh' using `"`f'"', write text
    foreach l of local 0 {
        file write `fh' `"`l'"' _n
    }
    file close `fh'
end

* A deposit: Teams holds a.csv, sub/b.csv, c.csv and README.md; Z: holds a
* copy of a.csv and a different c.csv.
local T "`d'/teams"
local Z "`d'/z"
foreach f in "`T'/in/sub" "`Z'/in" "`d'/local" {
    _dw_files mkdir "`f'"
}
_put "`T'/in/a.csv" "id,v" "AFG,1"
_put "`T'/in/sub/b.csv" "id,v" "ALB,2"
_put "`T'/in/c.csv" "id" "1"
_put "`T'/in/README.md" "not an input"
_put "`Z'/in/a.csv" "id,v" "AFG,1"
_put "`Z'/in/c.csv" "id" "2"

*------------------------------------------------------------------
* DISC-01. _dw_files
*------------------------------------------------------------------
_put "`T'/in/sub/.gitkeep"
_dw_files list "`T'/in"
assert `"`r(files)'"' == "README.md a.csv c.csv sub/b.csv" & r(n) == 4
_dw_files list "`T'/in", pattern("\.csv$")
assert `"`r(files)'"' == "a.csv c.csv sub/b.csv"
_dw_files dirs "`T'/in"
assert `"`r(dirs)'"' == "sub"
* The size Stata's own -checksum- reads (text mode may write CRLF on Windows).
quietly checksum "`T'/in/a.csv"
local len = r(filelen)
_dw_files size "`T'/in/a.csv"
assert r(size) == `len' & `len' >= 11
_dw_files size "`T'/in/absent.csv"
assert r(size) == .
_dw_files mtime "`T'/in/a.csv"
assert ustrregexm("`r(mtime)'", "^[0-9]{4}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9][+-][0-9][0-9][0-9][0-9]$")
erase "`T'/in/sub/.gitkeep"

*------------------------------------------------------------------
* DET-01. dw_check_deposit: each status, nostop, frame(), refusals
*------------------------------------------------------------------
copy "`T'/in/a.csv" "`d'/local/a.csv"
_dw_files mkdir "`d'/local/sub"
copy "`T'/in/sub/b.csv" "`d'/local/sub/b.csv"
* Teams matches and Z: is not mounted: a pass.
dw_check_deposit "`d'/local/a.csv" "`d'/local/sub/b.csv", localroot("`d'/local") reldir(in) teamsroot("`T'")
assert r(n) == 2 & r(n_ok) == 2 & `"`r(files)'"' == "a.csv sub/b.csv"
local t1 : word 1 of `r(teams)'
local z1 : word 1 of `r(z)'
assert "`t1'" == "match" & "`z1'" == "no access"
* With Z: as well, and the frame.
capture frame drop rep
dw_check_deposit "`d'/local/a.csv", localroot("`d'/local") reldir(in) teamsroot("`T'") zroot("`Z'") frame(rep)
local z1 : word 1 of `r(z)'
assert "`z1'" == "match"
frame rep {
    confirm variable file sha256 teams z ok
    assert _N == 1 & file == "a.csv" & ok == 1 & strlen(sha256) == 64
}
* Z: alone may vouch for a file Teams lacks.
_put "`Z'/in/zonly.csv" "id" "9"
copy "`Z'/in/zonly.csv" "`d'/local/zonly.csv"
dw_check_deposit "`d'/local/zonly.csv", localroot("`d'/local") reldir(in) teamsroot("`T'") zroot("`Z'")
local t1 : word 1 of `r(teams)'
local z1 : word 1 of `r(z)'
assert r(n_ok) == 1 & "`t1'" == "missing" & "`z1'" == "match"
erase "`Z'/in/zonly.csv"
* A file on neither side: missing everywhere.
dw_check_deposit "`d'/local/zonly.csv", localroot("`d'/local") reldir(in) teamsroot("`T'") zroot("`Z'") nostop
local t1 : word 1 of `r(teams)'
local z1 : word 1 of `r(z)'
assert r(n_ok) == 0 & "`t1'" == "missing" & "`z1'" == "missing"
erase "`d'/local/zonly.csv"
* ERR-01. dw_check_deposit: a local file that differs from the deposit stops with 459 unless nostop; a path outside localroot() and a missing deposit stop
* A local file that differs from Teams: stops, unless nostop.
_put "`d'/local/c.csv" "id" "1"
_run "`lf'" dw_check_deposit "`d'/local/c.csv", localroot("`d'/local") reldir(in) teamsroot("`T'") zroot("`Z'")
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_check_deposit]"
assert r(found) == "1"
dw_check_deposit "`d'/local/c.csv", localroot("`d'/local") reldir(in) teamsroot("`T'") zroot("`Z'") nostop
local t1 : word 1 of `r(teams)'
local z1 : word 1 of `r(z)'
assert "`t1'" == "match" & "`z1'" == "differs" & "`r(ok)'" == "0"
erase "`d'/local/c.csv"
* Refusals: a path outside localroot(), no deposit at all.
_run "`lf'" dw_check_deposit "`T'/in/a.csv", localroot("`d'/local") reldir(in) teamsroot("`T'")
assert r(rc) == 198
_run "`lf'" dw_check_deposit "`d'/local/a.csv", localroot("`d'/local") reldir(in) teamsroot("`d'/absent")
assert r(rc) == 601
_log_has "`lf'" "[cso_toolkit.dw_check_deposit] Cannot verify the inputs"
assert r(found) == "1"

*------------------------------------------------------------------
* DET-02. dw_fetch_inputs
*------------------------------------------------------------------
* nocopy: read in place, nothing copied; Teams only (c.csv excluded).
local L "`d'/fetch1"
quietly dw_fetch_inputs, localroot("`L'") reldir(in) pattern("^[ab]\.csv$") teamsroot("`T'") nocopy nogitkeep
assert r(n) == 2 & `"`r(files)'"' == "a.csv sub/b.csv"
local o1 : word 1 of `r(origin)'
local p1 : word 1 of `r(paths)'
assert "`o1'" == "read from Teams" & "`p1'" == "`T'/in/a.csv"
capture confirm file "`L'/a.csv"
assert _rc != 0
capture confirm file "`L'/.gitkeep"
assert _rc != 0
* Copy, with placeholders; Z: preferred for a.csv.
local L "`d'/fetch2"
capture frame drop man
quietly dw_fetch_inputs, localroot("`L'") reldir(in) pattern("^[ab]\.csv$") teamsroot("`T'") zroot("`Z'") frame(man)
local o1 : word 1 of `r(origin)'
local o2 : word 2 of `r(origin)'
assert "`o1'" == "copied from Z:" & "`o2'" == "copied from Teams"
local in `"`r(inputs)'"'
confirm file "`L'/a.csv"
confirm file "`L'/sub/b.csv"
confirm file "`L'/.gitkeep"
confirm file "`L'/sub/.gitkeep"
frame man {
    confirm variable file path sha256 origin teams z
    assert _N == 2
}
* A second run finds the inputs locally.
quietly dw_fetch_inputs, localroot("`L'") reldir(in) pattern("^[ab]\.csv$") teamsroot("`T'") zroot("`Z'")
local o1 : word 1 of `r(origin)'
assert "`o1'" == "local"
* META-01. r(inputs) of dw_fetch_inputs is the input record dw_save, inputs() writes in the sidecar
* r(inputs) is what dw_save, inputs() records.
clear
quietly set obs 1
gen k = 1
quietly dw_save, filename(out.csv) path("`d'") idvars(k) overwrite inputs(`in')
quietly _dw_json using "`d'/out.csv.provenance.json", keys(metadata.inputs metadata.inputs[1].file metadata.inputs[2].file metadata.inputs[1].sha256)
assert "`r(v1)'" == "2" & "`r(v2)'" == "a.csv" & "`r(v3)'" == "sub/b.csv" & strlen("`r(v4)'") == 64
* ERR-02. dw_fetch_inputs: Teams and Z: disagreeing stops with 459 before copying; no input anywhere stops with 601
* Teams and Z: disagree on c.csv: stop before copying.
_run "`lf'" dw_fetch_inputs, localroot("`d'/fetch3") reldir(in) pattern("^c\.csv$") teamsroot("`T'") zroot("`Z'")
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_fetch_inputs]"
assert r(found) == "1"
capture confirm file "`d'/fetch3/c.csv"
assert _rc != 0
* No input anywhere.
_run "`lf'" dw_fetch_inputs, localroot("`d'/fetch4") reldir(in) pattern("^none\.csv$") teamsroot("`T'")
assert r(rc) == 601

*------------------------------------------------------------------
* DET-03. dw_stage
*------------------------------------------------------------------
* Outside reviewer mode: the path, untouched.
dw_stage "`T'/in/a.csv"
assert "`r(path)'" == "`T'/in/a.csv" & "`r(status)'" == "not_reviewer"
local SB "`d'/sandbox"
_dw_files mkdir "`SB'"
global dw_mode "reviewer"
global teamsRawData "`SB'"
global teamsWrkData "`SB'"
global teamsFolder "`SB'"
global teamsRawDataCanonical "`T'"
global teamsWrkDataCanonical "`T'"
global teamsFolderCanonical "`T'"
global dwZDrive "`Z'"
global dw_z_available "1"
* Z: lacks sub/b.csv: staged from Teams.
dw_stage "`T'/in/sub/b.csv"
assert "`r(status)'" == "staged" & "`r(source_root)'" == "teams"
local sbp "`r(path)'"
dw_stage "`sbp'"
assert "`r(status)'" == "verified" & r(upstream_changed) == 0
* ERR-03. dw_stage: a staged copy without its sidecar (601), a sidecar of another type (459) and an input found nowhere (601) stop
* A staged copy whose sidecar was removed.
copy "`sbp'.staged.json" "`d'/keep.json"
erase "`sbp'.staged.json"
_run "`lf'" dw_stage "`sbp'"
assert r(rc) == 601
_log_has "`lf'" "[cso_toolkit.dw_stage]"
assert r(found) == "1"
* A sidecar of another type.
_put "`sbp'.staged.json" `"{"type": "dw_save", "sha256": "x"}"'
_run "`lf'" dw_stage "`sbp'"
assert r(rc) == 459
* An input found nowhere.
_run "`lf'" dw_stage "`SB'/in/none.csv"
assert r(rc) == 601

foreach g in dw_mode teamsFolderCanonical dwZDrive dw_z_available teamsRawData teamsWrkData ///
    teamsFolder teamsRawDataCanonical teamsWrkDataCanonical dw_verbose {
    global `g' ""
}
display as result "PASS: dw_check_deposit, dw_fetch_inputs, dw_stage and _dw_files."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
