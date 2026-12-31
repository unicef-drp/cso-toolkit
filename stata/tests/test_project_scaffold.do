*! test_project_scaffold.do -- create_research_project,
*! create_official_stats_project, dw_create_sector_script, create_dw_sector_script.
*
* The parity cases project_scaffold, project_scaffold_guards and
* sector_scripts check the files, bytes, statuses and refusals across
* languages; this suite checks the rest:
*   the official-statistics edits without vendoring (tools/check.R's
*   unvendored CHECKS comment, OUTPUT_DIRS, DATA_DIRS, AUDIT_PATHS,
*   AUDIT_MODE; the deposit block in the profile; the embargo section of
*   AGENTS.md); no placeholder left; the files copied byte for byte;
*   from #571, check-record.yml's exempt step, tools/check.R's Stata
*   sidecar rule and contract-audit's list of unread files, the lintr job
*   running the lint check, and every action pinned to a commit SHA;
*   vendorfiles() (the three files tools/check.R needs added, a missing file
*   refused before anything is written); a default helper absent at an
*   older tag skipped and named; git (develop first, core.hooksPath, the
*   hook staged executable); a path that is a file, a folder where a file
*   belongs and a bad member handle refused; the sector do-file's profile
*   check, its error handler and a custom profile global.
* Everything is read from a local toolkit clone: no test touches the
* network. git must be on the PATH.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_project_scaffold.do

version 16
clear all
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
foreach g in dw_mode dw_verbose dw_debug projectFolder errorOccurred myProfile {
    global `g' ""
}
global dw_verbose "0"

local d = subinstr(c(tmpdir), "\", "/", .)
* A new folder per run (each batch Stata starts with the same random seed).
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_scaffold_`stamp'"
local lf "`d'/run.log"
_dw_files mkdir "`d'/tk/r/R"
local tpl "`repo'/templates"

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
// Every file under root (relative), recursively.
string colvector _t_walk(string scalar root, string scalar rel)
{
    string colvector F, D, out
    string scalar b
    real scalar i
    b = (rel == "" ? root : root + "/" + rel)
    F = dir(b, "files", "*")
    D = dir(b, "dirs", "*")
    out = J(0, 1, "")
    for (i = 1; i <= rows(F); i++) out = out \ (rel == "" ? F[i] : rel + "/" + F[i])
    for (i = 1; i <= rows(D); i++) out = out \ _t_walk(root, rel == "" ? D[i] : rel + "/" + D[i])
    return(out)
}
// Whether any file under root still holds one of the scaffold's placeholders
// (a workflow's GitHub expressions in double braces are not ours).
real scalar _t_placeholders(string scalar root)
{
    string colvector F
    real scalar i
    F = _t_walk(root, "")
    for (i = 1; i <= rows(F); i++) {
        if (ustrregexm(_t_get(root + "/" + F[i]), "[{][{](project_name|title|collaboration|date|input_manifest|sentinel|fn|deposit_block)[}][}]")) return(1)
    }
    return(0)
}
end

local nl = char(10)
local tk "`d'/tk"

*------------------------------------------------------------------
* The toolkit clone: v0.1.0 has the three helpers tools/check.R needs,
* v0.2.0 the whole default set.
*------------------------------------------------------------------
mata:
_t_put("`tk'/r/DESCRIPTION", "Package: csotoolkit`nl'Version: 0.2.0`nl'")
_t_put("`tk'/r/R/dw_io.R", "# dw_io.R at v0.1.0`nl'")
_t_put("`tk'/r/R/cso_toolkit_sync.R", "# cso_toolkit_sync.R at v0.1.0`nl'")
_t_put("`tk'/r/R/test_scripts.R", "# test_scripts.R at v0.1.0`nl'")
(void) _t_git("`tk'", "init --quiet")
(void) _t_git("`tk'", "add -A")
(void) _t_git("`tk'", "commit --quiet -m v0.1.0")
(void) _t_git("`tk'", "tag v0.1.0")
V = ("dw_io.R", "dw_api.R", "cso_toolkit_sync.R", "dw_provenance.R", "dw_deposit.R", "dw_project.R", "dw_publish.R", "dw_review.R", "test_scripts.R", "zzz.R", "profile_helpers.R", "create_sector_script.R")
for (i = 1; i <= cols(V); i++) _t_put("`tk'/r/R/" + V[i], "# " + V[i] + " at v0.2.0`nl'")
(void) _t_git("`tk'", "add -A")
(void) _t_git("`tk'", "commit --quiet -m v0.2.0")
(void) _t_git("`tk'", "tag v0.2.0")
st_local("sha1", _t_git("`tk'", "rev-list -n 1 v0.1.0"))
st_local("sha2", _t_git("`tk'", "rev-list -n 1 v0.2.0"))
end

*------------------------------------------------------------------
* Official statistics without vendoring: the edits and the copies.
*------------------------------------------------------------------
* DET-01. official statistics without vendoring: the edits made, no placeholder left, the templates copied byte for byte
local os "`d'/dw-nutrition"
create_official_stats_project "`os'", collaboration(single-producer) title("Nutrition indicators pipeline")
assert r(nwritten) == r(n) & r(noverwritten) == 0 & r(nunchanged) == 0
assert "`r(project)'" == "dw-nutrition"
assert "`r(pulled_version)'" == ""
mata: st_local("chk", _t_get("`os'/tools/check.R"))
mata: st_local("ok", strofreal(strpos(st_local("chk"), "  # contract-audit and vintage need the vendored toolkit (TOOLKIT_DIR):") > 0))
assert `ok'
foreach line in `"  OUTPUT_DIRS = "output outputs results wrk 013_wrkdata","' ///
    `"  DATA_DIRS   = "data inputs _apis _frozen 011_rawdata","' ///
    `"  AUDIT_PATHS = "01_dw_prep/012_codes","' `"  AUDIT_MODE  = "blocking","' {
    local line_ `"`line'"'
    mata: st_local("ok", strofreal(strpos(st_local("chk"), st_local("line_")) > 0))
    assert `ok'
}
mata: st_local("ok", strofreal(!strpos(_t_get("`os'/profile_dw-nutrition.R"), "deposit_block") & strpos(_t_get("`os'/profile_dw-nutrition.R"), _t_get("`tpl'/profile/deposit.R")) > 0))
assert `ok'
mata: st_local("ok", strofreal(strpos(_t_get("`os'/AGENTS.md"), _t_get("`tpl'/agents/AGENTS-official-stats.md")) > 0))
assert `ok'
mata: st_local("ok", strofreal(strpos(_t_get("`os'/README.md"), "Nutrition indicators pipeline") > 0))
assert `ok'
mata: st_local("ok", strofreal(_t_placeholders("`os'")))
assert `ok' == 0
* Copied byte for byte.
foreach pair in ".gitignore gitignore/official-stats.gitignore" ".githooks/pre-push hooks/pre-push" ///
    "tools/check tools/check" "CLAUDE.md agents/CLAUDE.md" ".claude/settings.json agents/settings.json" {
    gettoken a b : pair
    local b = strtrim("`b'")
    mata: st_local("ok", strofreal(_t_get("`os'/`a'") == _t_get("`tpl'/`b'")))
    assert `ok'
}
* No workflows but check-record.yml without workflows.
capture confirm file "`os'/.github/workflows/check-record.yml"
assert _rc == 0
capture confirm file "`os'/.github/workflows/ci-hygiene.yml"
assert _rc != 0
* DET-02. check-record.yml is copied unchanged with its exempt step, and tools/check.R reads a Stata sidecar (#571)
* #571, as the R and Python tests run them: check-record.yml is copied
* unchanged, and its exempt step turns globbing off before it reads
* EXEMPT_PATHS; the sidecars check of tools/check.R reads a Stata sidecar's
* sha256 when the key is there. (char(36) is $, which Stata would expand.)
mata: st_local("wf", _t_get("`os'/.github/workflows/check-record.yml"))
mata: st_local("ok", strofreal(st_local("wf") == _t_get("`tpl'/workflows/check-record.yml")))
assert `ok'
mata: st_local("ok", strofreal(strpos(st_local("wf"), "          set -f") > 0 & strpos(st_local("wf"), "          set -f") < strpos(st_local("wf"), "for pat in " + char(36) + "EXEMPT_PATHS")))
assert `ok'
local stata_sidecar `""datasignature"); hash_key <- "sha256""'
mata: st_local("ok", strofreal(strpos(_t_get("`os'/tools/check.R"), st_local("stata_sidecar")) > 0))
assert `ok'
* DET-03. contract-audit names the .py, .do and .ado files it does not read (#571)
mata: st_local("ok", strofreal(strpos(_t_get("`os'/tools/check.R"), "Python or Stata file(s) not audited: this audit reads .R files only") > 0))
assert `ok'
* DET-04. create_research_project: an advisory audit, its own source folders, the title and the model
* The research kind: advisory audit, its own source folders, the title.
local rs "`d'/paper"
create_research_project "`rs'", collaboration(multi-producer)
mata: st_local("ok", strofreal(strpos(_t_get("`rs'/tools/check.R"), `"  AUDIT_MODE  = "advisory","') > 0 & strpos(_t_get("`rs'/tests/testthat.R"), `"SOURCE_DIRS <- c("R/functions")"') > 0 & strpos(_t_get("`rs'/README.md"), "paper") > 0 & strpos(_t_get("`rs'/cso_project.yml"), "collaboration: multi-producer`nl'") > 0))
assert `ok'
mata: st_local("ok", strofreal(strpos(_t_get("`rs'/tools/check.R"), st_local("stata_sidecar")) > 0))
assert `ok'
* EDGE-01. dw_collaboration reads the project file the scaffold writes, backticks in its comments included
* Stata reads the project file it writes: the template's comments hold
* backticks, which once stopped dw_collaboration (and so dw_save) with r(198).
dw_collaboration, root("`rs'") reload
assert "`r(model)'" == "multi-producer"
dw_collaboration, root("`os'") reload
assert "`r(model)'" == "single-producer"
* DET-05. with workflows: the lintr job runs the local lint check (#571)
local wfp "`d'/paper_wf"
create_research_project "`wfp'", collaboration(single-producer) workflows
mata: st_local("ok", strofreal(strpos(_t_get("`wfp'/.github/workflows/ci-r-tests.yml"), "run: Rscript --no-init-file tools/check.R --only lint") > 0 & !strpos(_t_get("`wfp'/.github/workflows/ci-r-tests.yml"), "lint_dir")))
assert `ok'
* DET-06. every action in the workflows is pinned to a commit SHA, with its release in a comment (#571)
* _t_unpinned(): the number of uses: lines that are not, -1 when there are none.
mata:
real scalar _t_unpinned(string scalar d)
{
    string colvector f
    string rowvector l
    string scalar re
    real scalar i, j, bad, seen
    re = "uses: [A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40} # v?[0-9]+[.][0-9]+[.][0-9]+[ \t\r]*" + char(36)
    f = dir(d, "files", "*.yml")
    bad = 0
    seen = 0
    for (i = 1; i <= rows(f); i++) {
        l = ustrsplit(_t_get(d + "/" + f[i]), char(10))
        for (j = 1; j <= cols(l); j++) {
            if (strpos(l[j], "uses:")) {
                seen = seen + 1
                if (!ustrregexm(l[j], re)) bad = bad + 1
            }
        }
    }
    return(seen > 0 ? bad : -1)
}
end
mata: st_local("nfiles", strofreal(rows(dir("`wfp'/.github/workflows", "files", "*.yml"))))
assert `nfiles' == 5
mata: st_local("bad", strofreal(_t_unpinned("`wfp'/.github/workflows")))
assert `bad' == 0

*------------------------------------------------------------------
* vendorfiles(): the files named plus the three tools/check.R needs.
*------------------------------------------------------------------
* SYNC-01. vendorfiles(): the files named are vendored with the three tools/check.R needs, at the tag asked for
local vf "`d'/vf"
create_research_project "`vf'", collaboration(single-producer) vendorfiles(dw_api.R zzz.R) toolkitsource("`tk'") toolkitversion(0.2.0)
assert "`r(pulled_version)'" == "v0.2.0" & "`r(pulled_commit)'" == "`sha2'" & r(nvendored) == 5
mata: st_local("m", _t_get("`vf'/00_functions/R/.toolkit_manifest.yml"))
mata: st_local("ok", strofreal(strpos(st_local("m"), "vendored:`nl'  - dw_io.R`nl'  - cso_toolkit_sync.R`nl'  - test_scripts.R`nl'  - dw_api.R`nl'  - zzz.R`nl'`nl'") > 0))
assert `ok'
mata: st_local("ok", strofreal(_t_get("`vf'/00_functions/R/zzz.R") == "# zzz.R at v0.2.0`nl'"))
assert `ok'
mata: st_local("ok", strofreal(strpos(_t_get("`vf'/tools/check.R"), "contract-audit vintage tests") > 0))
assert `ok'
* ERR-01. vendorfiles() naming a file the tag does not have stops with 601 and writes nothing
* A file named that the tag does not have: refused, nothing written.
_run "`lf'" create_research_project "`d'/vf2", collaboration(single-producer) vendorfiles(nope.R) toolkitsource("`tk'")
assert r(rc) == 601
_log_has "`lf'" "[cso_toolkit.create_research_project] Not in r/R/ at v0.2.0"
assert r(found) == "1"
mata: st_local("ok", strofreal(!direxists("`d'/vf2")))
assert `ok'
* SYNC-02. the default set at an older tag: the helpers the tag lacks are skipped and named
* The default set at an older tag: the helpers it lacks are skipped and named.
global dw_verbose "1"
_run "`lf'" create_official_stats_project "`d'/old", collaboration(single-producer) vendor toolkitsource("`tk'") toolkitversion(v0.1.0)
global dw_verbose "0"
assert r(rc) == 0
* (the log wraps the list of names mid-word: the manifest says which ones)
_log_has "`lf'" "so not vendored:"
assert r(found) == "1"
mata: st_local("m", _t_get("`d'/old/00_functions/R/.toolkit_manifest.yml"))
mata: st_local("ok", strofreal(strpos(st_local("m"), `"pulled_commit: ""' + st_local("sha1") + `"""') > 0 & strpos(st_local("m"), "vendored:`nl'  - dw_io.R`nl'  - cso_toolkit_sync.R`nl'  - test_scripts.R`nl'`nl'") > 0))
assert `ok'
* SYNC-03. no tag given: the latest release of the clone is vendored
* No tag given: the clone's latest release.
create_research_project "`d'/latest", collaboration(single-producer) vendor toolkitsource("`tk'")
assert "`r(pulled_version)'" == "v0.2.0" & r(nvendored) == 10

* SYNC-04. vendorlayout(flat): the helpers and their manifest go to 00_functions/ itself, and the three files that name the folder say so
create_research_project "`d'/flat", collaboration(single-producer) vendorfiles(zzz.R) toolkitsource("`tk'") vendorlayout(flat)
mata: st_local("ok", strofreal(fileexists("`d'/flat/00_functions/zzz.R") & fileexists("`d'/flat/00_functions/.toolkit_manifest.yml") & !direxists("`d'/flat/00_functions/R")))
assert `ok'
mata: st_local("ok", strofreal(strpos(_t_get("`d'/flat/tools/check.R"), `"  TOOLKIT_DIR = "00_functions","') > 0 & strpos(_t_get("`d'/flat/tests/testthat.R"), `"TOOLKIT_DIR <- "00_functions"   #"') > 0 & strpos(_t_get("`d'/flat/profile_flat.R"), `"dwFunct <- file.path(rootFolder, "00_functions")     #"') > 0))
assert `ok'
mata: st_local("ok", strofreal(strpos(_t_get("`vf'/tools/check.R"), `"  TOOLKIT_DIR = "00_functions/R","') > 0 & strpos(_t_get("`vf'/tests/testthat.R"), `"TOOLKIT_DIR <- "00_functions/R" #"') > 0 & strpos(_t_get("`vf'/profile_vf.R"), `"dwFunct <- file.path(rootFolder, "00_functions/R")   #"') > 0))
assert `ok'
* ERR-02. vendorlayout() with another word stops with 198 and writes nothing
_run "`lf'" create_research_project "`d'/badlayout", collaboration(single-producer) vendorlayout(both)
assert r(rc) == 198
mata: st_local("ok", strofreal(!direxists("`d'/badlayout")))
assert `ok'

*------------------------------------------------------------------
* git: develop first, the hook path, the hook and the wrapper executable.
*------------------------------------------------------------------
* INT-01. git: the repository starts on develop, core.hooksPath is set, and the hook and the wrapper are staged executable
create_research_project "`d'/withgit", collaboration(single-producer) git
mata: st_local("head", _t_git("`d'/withgit", "symbolic-ref HEAD"))
assert "`head'" == "refs/heads/develop"
mata: st_local("hp", _t_git("`d'/withgit", "config core.hooksPath"))
assert "`hp'" == ".githooks"
mata: st_local("staged", _t_git("`d'/withgit", "ls-files -s -- .githooks/pre-push tools/check"))
* Two entries, both 100755.
mata: st_local("ok", strofreal((strlen(st_local("staged")) - strlen(subinstr(st_local("staged"), "100755 ", ""))) / 7 == 2 & !strpos(st_local("staged"), "100644")))
assert `ok'

*------------------------------------------------------------------
* Refusals before writing.
*------------------------------------------------------------------
* ERR-03. refused before anything is written: a path that is a file, a folder where a file belongs, a bad member handle, no path
mata: _t_put("`d'/afile", "x")
_run "`lf'" create_research_project "`d'/afile", collaboration(single-producer)
assert r(rc) == 602
_log_has "`lf'" "[cso_toolkit.create_research_project]"
assert r(found) == "1"
_dw_files mkdir "`d'/clash/README.md"
_run "`lf'" create_research_project "`d'/clash", collaboration(single-producer)
assert r(rc) == 602
_log_has "`lf'" "These paths are folders under"
assert r(found) == "1"
mata: st_local("ok", strofreal(rows(_t_walk("`d'/clash", "")) == 0))
assert `ok'
_run "`lf'" create_official_stats_project "`d'/bad", collaboration(single-producer) members(ann "b b" bob)
assert r(rc) == 198
_log_has "`lf'" "YAML: 'b b'"
assert r(found) == "1"
_run "`lf'" create_official_stats_project, collaboration(single-producer)
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.create_official_stats_project] The path must be one folder path."
assert r(found) == "1"

*------------------------------------------------------------------
* The sector do-file: the profile check, the error handler, a custom
* profile global, the refusals.
*------------------------------------------------------------------
* DET-07. the sector do-file: it stops when the profile is not loaded, catches an error in its block, and reads a custom profile global
create_dw_sector_script "Water and Sanitation" ws, projectroot("`d'/dw")
local ws "`r(path)'"
assert "`ws'" == "`d'/dw/01_dw_prep/012_codes/ws/00_run_ws.do"
* (run, not do: the log then holds the do-file's output, not its echo)
_run "`lf'" run "`ws'"
assert r(rc) == 198
_log_has "`lf'" `"[X] Project profile not loaded ("projectFolder" is not set). Please run"'
assert r(found) == "1"
* An error inside the sector block: caught, logged, $errorOccurred set.
mata: st_local("txt", _t_get("`ws'"))
mata: _t_put("`ws'", subinstr(st_local("txt"), "    * drop if missing(indicator)", "    error 459"))
_dw_files mkdir "`d'/pf"
global projectFolder "`d'/pf"
* (do: run would silence log_message; the echo shows r(`rc') unexpanded)
_run "`lf'" do "`ws'"
assert r(rc) == 0
assert "$errorOccurred" == "1"
_log_has "`lf'" "Error in Water and Sanitation module: r(459)"
assert r(found) == "1"
mata: st_local("ok", strofreal(direxists("`d'/pf/01_dw_prep/013_wrkdata/ws")))
assert `ok'
capture program drop log_message
global errorOccurred ""
global projectFolder ""
* A custom profile global: the check reads it.
dw_create_sector_script "Health" hl, basedir("`d'/gen") profilename(myProfile) profilefile(profile_health.do)
_run "`lf'" run "`r(path)'"
assert r(rc) == 198
_log_has "`lf'" `"("myProfile" is not set)"'
assert r(found) == "1"
capture program drop log_message
* ERR-04. dw_create_sector_script: a missing sector code stops with 198, an existing file with 602
* The sector's name and code are both needed.
_run "`lf'" dw_create_sector_script "Health", basedir("`d'/gen")
assert r(rc) == 198
_log_has "`lf'" "[cso_toolkit.dw_create_sector_script] Pass the sector's name, then its code"
assert r(found) == "1"
_run "`lf'" create_dw_sector_script "Water and Sanitation" ws, projectroot("`d'/dw")
assert r(rc) == 602
_log_has "`lf'" "[cso_toolkit.dw_create_sector_script] FILE_EXISTS: File already exists:"
assert r(found) == "1"

foreach g in dw_mode dw_verbose projectFolder errorOccurred myProfile {
    global `g' ""
}
display as result "PASS: create_research_project, create_official_stats_project, dw_create_sector_script, create_dw_sector_script."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
