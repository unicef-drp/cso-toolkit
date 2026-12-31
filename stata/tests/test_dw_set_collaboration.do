*! test_dw_set_collaboration.do -- dw_set_collaboration.
*
* The parity case collab_project_file checks the file's bytes, the first
* baseline, a second call, discovery and the refusals across languages;
* this suite checks the rest: members kept and replaced,
* collaboration_since kept or reset, other keys kept, a CRLF sidecar, a
* sidecar already baselined, one that does not parse, an empty object, a
* sidecar under .git, nobaseline, r(updated) and the session globals.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_dw_set_collaboration.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug dw_collaboration_model dw_project_file dw_session_start rootFolder {
    global `g' ""
}
global dw_verbose "0"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_setcollab_`stamp'"
local lf "`d'/run.log"
foreach s in .git out/sub .git/objects {
    _dw_files mkdir "`d'/`s'"
}

mata:
void _t_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
string scalar _t_bytes(string scalar f)
{
    real scalar fh, n
    string scalar b
    fh = fopen(f, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fseek(fh, 0, -1)
    b = (n > 0 ? fread(fh, n) : "")
    fclose(fh)
    return(b)
}
end

local nl = char(10)
local cr = char(13)
* A sidecar with CRLF line endings, one already baselined, one that does
* not parse, an empty object, and one under .git.
mata: _t_put("`d'/out/a.csv.provenance.json", "{" + char(13) + char(10) + `"  "path": "a.csv","' + char(13) + char(10) + `"  "sha256": "aaa""' + char(13) + char(10) + "}" + char(13) + char(10))
mata: _t_put("`d'/out/sub/b.csv.provenance.json", `"{"path": "b.csv", "baseline": {"collaboration": "single-producer"}}"' + char(10))
mata: _t_put("`d'/out/c.csv.provenance.json", "{not json" + char(10))
mata: _t_put("`d'/out/e.csv.provenance.json", "{}" + char(10))
mata: _t_put("`d'/.git/objects/g.provenance.json", `"{"path": "g"}"' + char(10))
* An existing file with an extra key and a member list.
mata: _t_put("`d'/cso_project.yml", "schema: cso_project/1" + char(10) + "collaboration: single-producer" + char(10) + "collaboration_since: 2020-01-01" + char(10) + "members:" + char(10) + "  - zoe" + char(10) + "notes: keep me" + char(10) + "review:" + char(10) + "  every: week" + char(10))

*------------------------------------------------------------------
* DET-01. A new model: file rewritten, members kept, other keys kept
*------------------------------------------------------------------
dw_set_collaboration multi-producer, root("`d'")
assert r(project_file_changed) == 1 & "`r(collaboration)'" == "multi-producer"
assert r(sidecars_found) == 4 & r(sidecars_updated) == 2
assert `"`r(updated)'"' == "out/a.csv.provenance.json out/e.csv.provenance.json"
assert "$dw_collaboration_model" == "multi-producer" & `"$dw_project_file"' == "`d'/cso_project.yml"
assert "$dw_session_start" != ""
mata: st_local("y", _t_bytes("`d'/cso_project.yml"))
local today = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD")
assert strpos(`"`y'"', "collaboration: multi-producer`nl'collaboration_since: `today'`nl'members:`nl'  - zoe`nl'notes: keep me`nl'review:`nl'  every: week`nl'")
assert !strpos(`"`y'"', "`cr'")
* META-01. the baseline written to the sidecars: a CRLF sidecar keeps CRLF and every field; baselined, unparsable and .git ones are untouched
* The CRLF sidecar keeps CRLF and every field; the others are untouched.
mata: st_local("a", _t_bytes("`d'/out/a.csv.provenance.json"))
assert strpos(`"`a'"', `""sha256": "aaa",`cr'`nl'  "baseline": {`cr'`nl'    "collaboration": "multi-producer","')
quietly _dw_json using "`d'/out/a.csv.provenance.json", keys(path sha256 baseline.by)
assert "`r(v1)'" == "a.csv" & "`r(v2)'" == "aaa" & "`r(v3)'" != ""
quietly _dw_json using "`d'/out/e.csv.provenance.json", keys(baseline.collaboration)
assert "`r(v1)'" == "multi-producer"
mata: st_local("b", _t_bytes("`d'/out/sub/b.csv.provenance.json"))
assert strpos(`"`b'"', "single-producer") & !strpos(`"`b'"', "multi-producer")
mata: st_local("c", _t_bytes("`d'/out/c.csv.provenance.json"))
assert `"`c'"' == "{not json`nl'"
mata: st_local("g", _t_bytes("`d'/.git/objects/g.provenance.json"))
assert !strpos(`"`g'"', "baseline")
capture confirm file "`d'/out/a.csv.provenance.json.tmp"
assert _rc != 0

*------------------------------------------------------------------
* DET-02. The same model: unchanged; new members: rewritten, since kept
*------------------------------------------------------------------
dw_set_collaboration multi-producer, root("`d'")
assert r(project_file_changed) == 0 & r(sidecars_updated) == 0
mata: _t_put("`d'/cso_project.yml", subinstr(_t_bytes("`d'/cso_project.yml"), "`today'", "2024-05-06"))
dw_set_collaboration multi-producer, root("`d'") members(ann bob)
assert r(project_file_changed) == 1
mata: st_local("y", _t_bytes("`d'/cso_project.yml"))
assert strpos(`"`y'"', "collaboration_since: 2024-05-06`nl'members:`nl'  - ann`nl'  - bob`nl'notes: keep me`nl'")
dw_set_collaboration multi-producer, root("`d'") members(ann  bob)
assert r(project_file_changed) == 0
* Back to single-producer: since is reset, nothing re-baselined.
dw_set_collaboration single-producer, root("`d'")
assert r(project_file_changed) == 1 & r(sidecars_updated) == 0
mata: st_local("y", _t_bytes("`d'/cso_project.yml"))
assert strpos(`"`y'"', "collaboration: single-producer`nl'collaboration_since: `today'`nl'")
dw_collaboration, root("`d'/out/sub")
assert "`r(model)'" == "single-producer"

*------------------------------------------------------------------
* DET-03. nobaseline; $rootFolder as the default root
*------------------------------------------------------------------
mata: _t_put("`d'/out/f.csv.provenance.json", `"{"path": "f.csv"}"' + char(10))
global rootFolder "`d'"
dw_set_collaboration multi-producer, nobaseline
assert r(project_file_changed) == 1 & r(sidecars_found) == 5 & r(sidecars_updated) == 0
mata: st_local("f", _t_bytes("`d'/out/f.csv.provenance.json"))
assert !strpos(`"`f'"', "baseline")
global rootFolder ""

*------------------------------------------------------------------
* META-02. A record that cannot be replaced is left as it was, with a warning (#602)
*------------------------------------------------------------------
if "`c(os)'" == "Windows" {
    local ro = subinstr("`d'/out/f.csv.provenance.json", "/", "\", .)
    quietly shell attrib +R "`ro'"
    dw_set_collaboration multi-producer, root("`d'")
    local wc "`r(warning_codes)'"
    local nu = r(sidecars_updated)
    quietly shell attrib -R "`ro'"
    assert "`wc'" == "PROJECT_RECORD_NOT_UPDATED" & `nu' == 0
    mata: st_local("f2", _t_bytes("`d'/out/f.csv.provenance.json"))
    assert `"`f2'"' == `"`f'"'
}

*------------------------------------------------------------------
* ERR-01. Refusals
*------------------------------------------------------------------
_run "`lf'" dw_set_collaboration solo, root("`d'")
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_set_collaboration] Unknown collaboration model 'solo'"
assert r(found) == "1"
_run "`lf'" dw_set_collaboration multi-producer, root("`d'/absent")
assert r(rc) == 601
global dw_mode "reviewer"
_run "`lf'" dw_set_collaboration single-producer, root("`d'")
assert r(rc) == 459
_log_has "`lf'" "[cso_toolkit.dw_set_collaboration] WRITE_NOT_ALLOWED: Reviewer mode cannot change"
assert r(found) == "1"

foreach g in dw_mode dw_verbose dw_collaboration_model dw_project_file dw_session_start {
    global `g' ""
}
display as result "PASS: dw_set_collaboration."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
