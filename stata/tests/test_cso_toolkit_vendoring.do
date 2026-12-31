*! test_cso_toolkit_vendoring.do -- cso_toolkit_check, _diff, _pull, _sync, _update.
*
* The parity cases version_compare, vendor_check_target,
* vendor_package_folder, vendor_update_path and vendor_update_command check
* the statuses, actions, bytes, manifests and refusals across languages; this
* suite checks the rest:
*   a manifest with comments, a flow list, a pulled_at key and CRLF line
*   endings (the pull keeps all four); a files: block whose missing line takes
*   the padding of the first; the release notes flagged by a BREAKING line;
*   the tag-moved warning; the noquiet box; a missing manifest; README.md
*   mapped to r/R/ and the refusal when it cannot be mapped; an update dry
*   run.
* Everything is read from a local upstream repository through
* toolkitsource(): no test touches the network. git must be on the PATH.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_cso_toolkit_vendoring.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug dw_apis_allowed dwFunct {
    global `g' ""
}
global dw_verbose "0"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_vendoring_`stamp'"
local lf "`d'/run.log"
foreach s in up/r/R c1/00_functions c2/00_functions c3/00_functions empty {
    _dw_files mkdir "`d'/`s'"
}

mata:
string scalar _t_q(string scalar s) return(char(34) + s + char(34))
void _t_put(string scalar f, string scalar text)
{
    real scalar fh
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    fwrite(fh, text)
    fclose(fh)
}
string scalar _t_get(string scalar f)
{
    real scalar fh
    string scalar s, x
    fh = fopen(f, "r")
    s = ""
    while ((x = fread(fh, 65536)) != J(0, 0, "")) s = s + x
    fclose(fh)
    return(s)
}
// git -C <dir> <args> with a fixed identity; stops on failure. A shell that
// left no status file did not start: try twice more.
string scalar _t_git(string scalar dir, string scalar args)
{
    string scalar o, st, cmd
    real scalar i
    o = st_tempfilename()
    st = st_tempfilename()
    cmd = "git -C " + _t_q(dir) + " -c user.name=suite -c user.email=suite@example.org" +
        " -c core.autocrlf=false -c commit.gpgsign=false -c tag.gpgsign=false " + args
    for (i = 1; i <= 3; i++) {
        stata("quietly shell " + cmd + " >" + _t_q(o) + " 2>&1 && echo __OK__>" + _t_q(st) +
            " || echo __FAIL__>" + _t_q(st))
        if (fileexists(st)) break
    }
    if (!fileexists(st) ? 1 : !strpos(_t_get(st), "__OK__")) {
        errprintf("git %s failed in %s\n", args, dir)
        if (fileexists(o)) errprintf("%s\n", _t_get(o))
        exit(459)
    }
    return(ustrregexra(_t_get(o), "\s+$", ""))
}
end

local nl = char(10)
local cr = char(13)
local up "`d'/up"
local s `"toolkitsource("`up'")"'

*------------------------------------------------------------------
* The upstream repository: v0.1.0, then v0.2.0 (a.R and b.R change,
* README.md stays, NEWS.md flags a BREAKING line).
*------------------------------------------------------------------
mata:
_t_put("`up'/r/DESCRIPTION", "Package: csotoolkit`nl'Version: 0.0.1`nl'")
_t_put("`up'/r/R/a.R", "# a at v0.1.0`nl'")
_t_put("`up'/r/R/b.R", "# b at v0.1.0`nl'")
_t_put("`up'/r/R/README.md", "# the helpers`nl'")
_t_put("`up'/NEWS.md", "# NEWS`nl'`nl'## v0.1.0 (2026-01-01)`nl'`nl'### Added`nl'`nl'- first release`nl'")
(void) _t_git("`up'", "init --quiet")
(void) _t_git("`up'", "add -A")
(void) _t_git("`up'", "commit --quiet -m v0.1.0")
(void) _t_git("`up'", "tag v0.1.0")
_t_put("`up'/r/R/a.R", "# a at v0.2.0`nl'")
_t_put("`up'/r/R/b.R", "# b at v0.2.0`nl'")
_t_put("`up'/NEWS.md", "# NEWS`nl'`nl'## v0.2.0 (2026-02-01)`nl'`nl'### Fixed`nl'`nl'- BREAKING: b.R drops an argument`nl'`nl'### Added`nl'`nl'- a.R learns a trick`nl'`nl'## v0.1.0 (2026-01-01)`nl'`nl'### Added`nl'`nl'- first release`nl'")
(void) _t_git("`up'", "add -A")
(void) _t_git("`up'", "commit --quiet -m v0.2.0")
(void) _t_git("`up'", "tag v0.2.0")
st_local("sha2", _t_git("`up'", "rev-list -n 1 v0.2.0"))
end

*------------------------------------------------------------------
* DET-01. Versions: _cso_version_behind
*------------------------------------------------------------------
_cso_version_behind v0.1.0 v0.2.0
assert r(behind) == 1
_cso_version_behind v0.10.0 v0.9.0
assert r(behind) == 0
_cso_version_behind 0.2.0 v0.2.0
assert r(behind) == 0
_cso_version_behind main v0.2.0
assert r(behind) == .

*------------------------------------------------------------------
* EDGE-01. No manifest: check and diff return nothing, pull stops with 601
*------------------------------------------------------------------
global dwFunct "`d'/empty"
global dw_apis_allowed "true"
cso_toolkit_check
assert r(n) == .
cso_toolkit_diff v0.2.0, `s'
assert r(n) == .
_run "`lf'" cso_toolkit_pull v0.2.0, noconfirm `s'
assert r(rc) == 601
_log_has "`lf'" "[cso_toolkit.cso_toolkit_pull] No manifest; cannot refresh."
assert r(found) == "1"

*------------------------------------------------------------------
* SYNC-01. A manifest with comments, a flow list, pulled_at and CRLF endings
*------------------------------------------------------------------
local c1 "`d'/c1/00_functions"
mata:
_t_put("`c1'/a.R", "# a at v0.1.0`nl'")
_t_put("`c1'/b.R", "# b at v0.1.0`nl'")
_t_put("`c1'/.toolkit_manifest.yml", "# Vendoring manifest`cr'`nl'source: " + _t_q("unicef-drp/cso-toolkit") + "`cr'`nl'pulled_version: v0.1.0   # the pin`cr'`nl'pulled_at: " + _t_q("2026-01-02") + "`cr'`nl'vendored: [a.R, b.R]   # flow list`cr'`nl'")
(void) _t_git("`d'/c1", "init --quiet")
(void) _t_git("`d'/c1", "add -A")
(void) _t_git("`d'/c1", "commit --quiet -m vendor")
end
global dwFunct "`c1'"
cso_toolkit_diff v0.2.0, `s'
assert r(n) == 2
assert "`r(file1)'" == "a.R" & "`r(file2)'" == "b.R"
assert "`r(status1)'" == "changed" & "`r(status2)'" == "changed"
* diff has no action column (pull has)
assert "`r(action1)'" == ""
assert "`r(pulled_version)'" == "v0.1.0" & "`r(target_version)'" == "v0.2.0"
assert "`r(target_commit)'" == "`sha2'"

* The pull writes the release's bytes and re-pins the manifest line by line:
* comments, the flow list and pulled_at stay, and so do the CRLF endings.
local user : env USERNAME
if "`user'" == "" local user : env LOGNAME
if "`user'" == "" local user : env USER
if "`user'" == "" local user "`c(username)'"
local today = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD")
cso_toolkit_pull v0.2.0, noconfirm `s'
assert "`r(action1)'" == "updated" & "`r(action2)'" == "updated"
mata: st_local("ok", strofreal(_t_get("`c1'/a.R") == "# a at v0.2.0`nl'" & _t_get("`c1'/b.R") == "# b at v0.2.0`nl'"))
assert `ok'
mata: st_local("ok", strofreal(_t_get("`c1'/.toolkit_manifest.yml") == "# Vendoring manifest`cr'`nl'source: " + _t_q("unicef-drp/cso-toolkit") + "`cr'`nl'pulled_version: " + _t_q("v0.2.0") + "   # the pin`cr'`nl'pulled_commit: " + _t_q("`sha2'") + "`cr'`nl'pulled_at: " + _t_q("`today'") + "`cr'`nl'pulled_by: " + _t_q(st_local("user")) + "`cr'`nl'vendored: [a.R, b.R]   # flow list`cr'`nl'"))
assert `ok'

* SYNC-02. the same tag pulled again writes nothing; a tag moved upstream warns and leaves the files
* Pulling the same tag again writes nothing; once the tag has moved upstream,
* it warns that the tag no longer points at pulled_commit.
mata: (void) _t_git("`d'/c1", "add -A"); (void) _t_git("`d'/c1", "commit --quiet -m pull")
cso_toolkit_pull v0.2.0, noconfirm `s'
assert "`r(action1)'" == "none" & r(nwarnings) == .
mata:
_t_put("`up'/r/R/a.R", "# a at v0.2.0, re-tagged`nl'")
(void) _t_git("`up'", "add -A")
(void) _t_git("`up'", "commit --quiet -m retag")
(void) _t_git("`up'", "tag -f v0.2.0")
end
cso_toolkit_pull v0.2.0, noconfirm `s'
assert r(nwarnings) == 1
assert strpos(`"`r(warning1)'"', "[cso_toolkit.cso_toolkit_pull] SYNC_TAG_MOVED: Tag v0.2.0 now points to") == 1 & "`r(warning_codes)'" == "SYNC_TAG_MOVED"
mata: st_local("ok", strofreal(_t_get("`c1'/a.R") == "# a at v0.2.0`nl'"))
assert `ok'
mata:
(void) _t_git("`up'", "tag -f v0.2.0 " + st_local("sha2"))
end

*------------------------------------------------------------------
* SYNC-03. A files: block: the hashes follow the files, and a missing line takes
*    the indent and key padding of the first
*------------------------------------------------------------------
local c2 "`d'/c2/00_functions"
local z = 64 * "0"
mata:
_t_put("`c2'/a.R", "# a at v0.1.0`nl'")
_t_put("`c2'/b.R", "# b at v0.1.0`nl'")
_t_put("`c2'/.toolkit_manifest.yml", "source: " + _t_q("unicef-drp/cso-toolkit") + "`nl'pulled_version: " + _t_q("v0.1.0") + "`nl'pulled_date: " + _t_q("2026-01-02") + "`nl'pulled_by: " + _t_q("someone") + "`nl'`nl'vendored:`nl'  - a.R`nl'  - b.R`nl'`nl'files:`nl'    a.R  :  " + _t_q("`z'") + "   # hash`nl'")
(void) _t_git("`d'/c2", "init --quiet")
(void) _t_git("`d'/c2", "add -A")
(void) _t_git("`d'/c2", "commit --quiet -m vendor")
end
global dwFunct "`c2'"
cso_toolkit_pull v0.2.0, noconfirm `s'
local ha "`r(sha256_target1)'"
local hb "`r(sha256_target2)'"
assert strlen("`ha'") == 64 & strlen("`hb'") == 64
mata: st_local("m", _t_get("`c2'/.toolkit_manifest.yml"))
assert strpos(`"`m'"', `"`nl'files:`nl'    a.R  :  "`ha'"   # hash`nl'    b.R  :  "`hb'"`nl'"') > 0
assert strpos(`"`m'"', `"pulled_date: "`today'""') > 0 & strpos(`"`m'"', "pulled_at") == 0

*------------------------------------------------------------------
* SYNC-04. Release notes: sync prints the sections after the pin, and a line
*    saying BREAKING is flagged
*------------------------------------------------------------------
local c3 "`d'/c3/00_functions"
mata:
_t_put("`c3'/a.R", "# a at v0.1.0`nl'")
_t_put("`c3'/README.md", "# the helpers`nl'")
_t_put("`c3'/.toolkit_manifest.yml", "source: " + _t_q("unicef-drp/cso-toolkit") + "`nl'pulled_version: " + _t_q("v0.1.0") + "`nl'target_version: " + _t_q("v0.2.0") + "`nl'vendored:`nl'  - a.R`nl'  - README.md`nl'")
(void) _t_git("`d'/c3", "init --quiet")
(void) _t_git("`d'/c3", "add -A")
(void) _t_git("`d'/c3", "commit --quiet -m vendor")
end
global dwFunct "`c3'"
cso_toolkit_sync, dryrun `s'
assert "`r(target_version)'" == "v0.2.0"
* README.md maps to r/R/ when the other vendored files are all R.
assert "`r(file2)'" == "README.md" & "`r(status2)'" == "unchanged"
assert "`r(action1)'" == "would_update"
local flagged 0
local first ""
forvalues i = 1/`r(nnews)' {
    if `i' == 1 local first `"`r(news`i')'"'
    if `"`r(news`i')'"' == "!! - BREAKING: b.R drops an argument" local flagged 1
}
assert `flagged'
assert `"`first'"' == "   ## v0.2.0 (2026-02-01)"
mata: st_local("ok", strofreal(_t_get("`c3'/a.R") == "# a at v0.1.0`nl'"))
assert `ok'

* ERR-01. a README.md that cannot be mapped (R and Python files listed) stops diff with 198
* With R and Python files listed, README.md cannot be mapped: 198.
mata: _t_put("`c3'/.toolkit_manifest.yml", "source: " + _t_q("unicef-drp/cso-toolkit") + "`nl'pulled_version: " + _t_q("v0.1.0") + "`nl'vendored:`nl'  - a.R`nl'  - p.py`nl'  - README.md`nl'")
_run "`lf'" cso_toolkit_diff v0.2.0, `s'
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.cso_toolkit_diff] Cannot tell which README.md the vendored copy"
assert r(found) == "1"

*------------------------------------------------------------------
* SYNC-05. check: the noquiet box when the pin is behind its target (reviewer
*    mode, so nothing polls the network)
*------------------------------------------------------------------
mata: _t_put("`c3'/.toolkit_manifest.yml", "source: " + _t_q("unicef-drp/cso-toolkit") + "`nl'pulled_version: " + _t_q("v0.1.0") + "`nl'vendored:`nl'  - a.R`nl'")
global dw_apis_allowed "false"
_run "`lf'" cso_toolkit_check v0.2.0, noquiet
assert r(rc) == 0
_log_has "`lf'" "cso-toolkit is BEHIND its target version"
assert r(found) == "1"
_log_has "`lf'" "Producer mode is needed to update (reviewer mode only warns):"
assert r(found) == "1"
cso_toolkit_check v0.2.0
assert r(nwarnings) == 1
assert strpos(`"`r(warning1)'"', "[cso_toolkit.cso_toolkit_check] SYNC_BEHIND_TARGET: The vendored cso-toolkit (v0.1.0) is behind its target version v0.2.0") == 1
* ERR-02. pull in reviewer mode stops with 459
* Reviewer mode never writes: pull stops with 459.
_run "`lf'" cso_toolkit_pull v0.2.0, noconfirm `s'
assert r(rc) == 459

*------------------------------------------------------------------
* SYNC-06. update, dry run: what would change, and nothing written
*------------------------------------------------------------------
global dw_apis_allowed "true"
local c3r "`d'/c3"
mata: (void) _t_git("`c3r'", "checkout --quiet -- 00_functions"); (void) _t_git("`c3r'", "branch -M main")
mata: st_local("head", _t_git("`c3r'", "rev-parse HEAD"))
mata: st_local("before", _t_get("`c3'/a.R") + _t_get("`c3'/.toolkit_manifest.yml"))
cso_toolkit_update v0.2.0, dryrun `s'
assert "`r(from)'" == "v0.1.0" & "`r(to)'" == "v0.2.0" & r(up_to_date) == .
assert "`r(file1)'" == "a.R" & "`r(action1)'" == "would_update"
mata: st_local("ok", strofreal(_t_get("`c3'/a.R") + _t_get("`c3'/.toolkit_manifest.yml") == st_local("before")))
assert `ok'
mata: st_local("ok", strofreal(_t_git("`c3r'", "rev-parse HEAD") == st_local("head") & _t_git("`c3r'", "branch --format=%(refname:short)") == "main"))
assert `ok'
* At the target already: nothing to do.
global dwFunct "`c1'"
cso_toolkit_update v0.2.0, dryrun `s'
assert r(up_to_date) == 1

foreach g in dw_mode dw_verbose dw_apis_allowed dwFunct {
    global `g' ""
}
display as result "PASS: cso_toolkit_check, _diff, _pull, _sync, _update."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
