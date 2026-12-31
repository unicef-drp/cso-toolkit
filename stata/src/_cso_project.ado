*! version 1.0 14DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _cso_project -- the engine of create_research_project and
* create_official_stats_project.
*
* Internal (parity phase E7). The two commands parse their options and call
* this program with the kind first. It mirrors r/R/create_project.R and
* python/src/create_project.py: the same files with the same bytes, the same
* statuses (written, overwritten, unchanged), the same refusals before
* anything is written, and the same vendored helpers and manifest.
*
*   _cso_project research|official-stats <path> [, the commands' options]
*
* The templates are the cso-toolkit repository's templates/ folder: the one
* of the clone whose stata/src holds this file, else <toolkitsource()>/
* templates or <CSO_TOOLKIT_ROOT>/templates. (R and Python ship a copy
* inside their package; net install cannot carry a folder tree.) Vendoring
* reads a release tag of a clone through git, with the vendoring engine's
* helpers (_cso_vendor.ado), loaded once. Every file is written with
* Mata's fwrite, so its bytes are the template's.

cap program drop _cso_project
program define _cso_project, rclass
    version 16
    gettoken __kind 0 : 0
    syntax [anything(name=path)] [, COLLABoration(string) MEMbers(string asis) ///
        TItle(string) VENDor VENDORFiles(string) TOOLKITSource(string) ///
        TOOLKITVersion(string) WORKflows GIT OVERwrite VENDORLayout(string)]

    local __fn = cond("`__kind'" == "research", "create_research_project", "create_official_stats_project")
    if `"`vendorlayout'"' == "" local vendorlayout "language"
    local __npath : word count `path'
    local __path ""
    if `__npath' == 1 {
        gettoken __path : path
    }
    local __npath = `__npath'

    * The session, read here and handed to Mata in locals.
    local __envroot : env CSO_TOOLKIT_ROOT
    _dw_current_user __user
    if `"`__user'"' == "" local __user "unknown"
    local __today = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD")
    local __verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local __debug = ("$dw_debug" == "1")
    local __vendor = ("`vendor'" != "")
    local __workflows = ("`workflows'" != "")
    local __git = ("`git'" != "")
    local __overwrite = ("`overwrite'" != "")
    * The members one by one (a quoted name stays one name, to be refused).
    local __nmem : word count `members'
    forvalues i = 1/`__nmem' {
        local __mem`i' : word `i' of `members'
    }
    quietly findfile _cso_project.ado
    local __self `"`r(fn)'"'

    * The git, tag and blob helpers of the vendoring engine: load them once.
    capture mata: mata which _csov_main()
    if _rc {
        quietly findfile _cso_vendor.ado
        quietly run `"`r(fn)'"'
    }

    capture noisily mata: _csop_main()
    if _rc exit _rc

    foreach k of local __rm {
        return local `k' `"`macval(__m_`k')'"'
    }
    foreach k of local __rs {
        return scalar `k' = `__s_`k''
    }
end

capture mata: mata drop _csop_*()

mata:

// ---- the two kinds ---------------------------------------------------------

string rowvector _csop_vendor_set(string scalar kind)
{
    string rowvector v
    v = ("dw_io.R", "dw_api.R", "cso_toolkit_sync.R", "dw_provenance.R",
         "dw_deposit.R", "dw_project.R", "dw_publish.R", "dw_review.R",
         "test_scripts.R", "zzz.R")
    if (kind == "official-stats") v = v, ("profile_helpers.R", "create_sector_script.R")
    return(v)
}

// tools/check.R needs these three in TOOLKIT_DIR (contract-audit, vintage).
string rowvector _csop_required()
{
    return(("dw_io.R", "cso_toolkit_sync.R", "test_scripts.R"))
}

string rowvector _csop_workflows(string scalar kind)
{
    string rowvector w
    w = ("ci-hygiene.yml", "ci-contract-audit.yml", "ci-r-tests.yml")
    if (kind == "research") w = w, "ci-manuscript.yml"
    return(w)
}

// ---- template edits ------------------------------------------------------------

// Replace the first exact occurrence of old, or stop: the template and the
// scaffolder are out of step.
string scalar _csop_edit(string scalar s, string scalar old, string scalar repl,
                         string scalar what, string scalar fn)
{
    if (!strpos(s, old)) {
        _csov_fail(_csov_fname(fn) + "The shipped template " + what +
            " no longer contains the line this command edits:" + char(10) + "   " + old + char(10) +
            "  Fix: update the toolkit (or report it at https://github.com/unicef-drp/cso-toolkit/issues); " +
            "the template and the scaffolder are out of step.", 459)
    }
    return(subinstr(s, old, repl, 1))
}

// Fill the {{name}} placeholders, every occurrence.
string scalar _csop_fill(string scalar s, string rowvector k, string rowvector v)
{
    string scalar t
    real scalar i
    t = s
    for (i = 1; i <= cols(k); i++) t = subinstr(t, "{{" + k[i] + "}}", v[i])
    return(t)
}

// Replace the rest of the line that starts with key (after a line end).
string scalar _csop_setline(string scalar s, string scalar key, string scalar value)
{
    real scalar p, e
    p = strpos(s, key)
    if (!p) return(s)
    e = strpos(substr(s, p + strlen(key), .), char(10))
    if (!e) return(substr(s, 1, p - 1) + key + value)
    return(substr(s, 1, p - 1) + key + value + substr(s, p + strlen(key) + e - 1, .))
}

string scalar _csop_read(string scalar f, string scalar fn)
{
    string scalar s
    if (!_csov_readf(f, s)) {
        _csov_fail(_csov_fname(fn) + "Cannot read the template " + f + "." + char(10) +
            "  Fix: check the cso-toolkit clone the templates come from (its templates/ folder).", 601)
    }
    return(s)
}

// ---- locations ---------------------------------------------------------------------

// The root of the clone whose stata/src holds this file, or "".
string scalar _csop_self_clone()
{
    string scalar d
    d = subinstr(st_local("__self"), char(92), "/")
    d = _csov_parent(_csov_parent(_csov_parent(d)))
    if (d == "." | d == "") return("")
    return(d)
}

string scalar _csop_templates(string scalar src, string scalar fn)
{
    string rowvector cands
    real scalar i
    cands = J(1, 0, "")
    if (_csop_self_clone() != "") cands = cands, _csop_self_clone() + "/templates"
    if (src != "") cands = cands, src + "/templates"
    for (i = 1; i <= cols(cands); i++) {
        if (_csov_isfile(cands[i] + "/project/common/00_functions/README.md")) return(cands[i])
    }
    _csov_fail(_csov_fname(fn) + "The project templates were not found." + char(10) +
        "  Why: they are the cso-toolkit repository's templates/ folder, which net install does not copy." + char(10) +
        `"  Fix: put the stata/src folder of a cso-toolkit clone on the adopath, or pass toolkitsource("<clone>") "' +
        "(or set CSO_TOOLKIT_ROOT).", 601)
    return("")
}

// The folder's name, as R's basename(normalizePath(path)).
string scalar _csop_name(string scalar path)
{
    string scalar p, cur
    p = subinstr(path, char(92), "/")
    if (direxists(p)) {
        cur = pwd()
        chdir(p)
        p = subinstr(pwd(), char(92), "/")
        chdir(cur)
    }
    else p = _csov_abs(p)
    while (strlen(p) > 1 & substr(p, -1, 1) == "/") p = substr(p, 1, strlen(p) - 1)
    return(_csov_base(p))
}

// ---- the files -------------------------------------------------------------------------

void _csop_put(transmorphic F, string rowvector K, string scalar rel, string scalar bytes)
{
    asarray(F, rel, bytes)
    if (!_csov_in(rel, K)) K = K, rel
}

// rel -> bytes for every file of the project, in F; the paths, sorted, in K.
void _csop_files(string scalar kind, string scalar name, string scalar title,
                 string scalar collab, string rowvector members, string rowvector vfiles,
                 transmorphic B, string scalar tag, string scalar sha, string scalar tpl,
                 real scalar workflows, string scalar fn, transmorphic F, string rowvector K)
{
    string rowvector keys, vals, W, man
    string colvector L
    string scalar nl, today, base, s, prof, chk, proj, agents, mfst, tests, vdir
    real scalar i, j, flat
    string rowvector layers

    flat = (st_local("vendorlayout") == "flat")
    vdir = (flat ? "00_functions" : "00_functions/R")

    nl = char(10)
    today = st_local("__today")
    keys = ("project_name", "title", "collaboration", "date", "input_manifest", "sentinel", "fn")
    vals = (name, title, collab, today,
            (kind == "research" ? "data/input_manifest.csv" : "inputs/input_manifest.csv"),
            ustrregexra(name, "[^A-Za-z0-9_]+", "_"), fn)
    K = J(1, 0, "")

    // Skeleton files: common/ then the kind's own folder (same path wins).
    layers = ("common", kind)
    for (j = 1; j <= 2; j++) {
        base = tpl + "/project/" + layers[j]
        L = _csov_walk(base, "")
        for (i = 1; i <= rows(L); i++) {
            _csop_put(F, K, L[i], _csop_fill(_csop_read(base + "/" + L[i], fn), keys, vals))
        }
    }

    // profile_<project>.R: one template; official statistics add the deposit block.
    prof = _csop_edit(_csop_read(tpl + "/profile/profile.R", fn), "{{deposit_block}}" + nl,
                      (kind == "official-stats" ? _csop_read(tpl + "/profile/deposit.R", fn) : ""),
                      "profile/profile.R", fn)
    // The templates have one folder per language; the flat layout edits the
    // line of each file that names the vendored folder.
    s = `"dwFunct <- file.path(rootFolder, "00_functions/R")   #"'
    prof = _csop_edit(prof, s, (flat ? `"dwFunct <- file.path(rootFolder, "00_functions")     #"' : s),
                      "profile/profile.R", fn)
    _csop_put(F, K, "profile_" + name + ".R", _csop_fill(prof, keys, vals))

    _csop_put(F, K, ".gitignore", _csop_read(tpl + "/gitignore/" +
        (kind == "research" ? "research-project.gitignore" : "official-stats.gitignore"), fn))
    _csop_put(F, K, ".gitattributes", _csop_read(tpl + "/gitattributes/project.gitattributes", fn))
    _csop_put(F, K, ".githooks/pre-push", _csop_read(tpl + "/hooks/pre-push", fn))
    // Check records: the wrapper that also records, and the one workflow on by default.
    _csop_put(F, K, "tools/check", _csop_read(tpl + "/tools/check", fn))
    _csop_put(F, K, ".checks/README.md", _csop_read(tpl + "/checks/README.md", fn))
    _csop_put(F, K, ".github/workflows/check-record.yml", _csop_read(tpl + "/workflows/check-record.yml", fn))
    // AI coding agents: one instructions file, the decision log, the shared settings.
    agents = _csop_read(tpl + "/agents/AGENTS.md", fn)
    if (kind == "official-stats") agents = agents + _csop_read(tpl + "/agents/AGENTS-official-stats.md", fn)
    _csop_put(F, K, "AGENTS.md", _csop_fill(agents, keys, vals))
    _csop_put(F, K, "CLAUDE.md", _csop_read(tpl + "/agents/CLAUDE.md", fn))
    _csop_put(F, K, "decisions.md", _csop_read(tpl + "/agents/decisions.md", fn))
    _csop_put(F, K, ".claude/settings.json", _csop_read(tpl + "/agents/settings.json", fn))

    chk = _csop_read(tpl + "/tools/check.R", fn)
    if (kind == "official-stats") {
        // 013_wrkdata is embargoed like any output folder, 011_rawdata holds data.
        chk = _csop_edit(chk, `"  OUTPUT_DIRS = "","',
                         `"  OUTPUT_DIRS = "output outputs results wrk 013_wrkdata","', "tools/check.R", fn)
        chk = _csop_edit(chk, `"  DATA_DIRS   = "data inputs _apis _frozen","',
                         `"  DATA_DIRS   = "data inputs _apis _frozen 011_rawdata","', "tools/check.R", fn)
        chk = _csop_edit(chk, `"  AUDIT_PATHS = "R","', `"  AUDIT_PATHS = "01_dw_prep/012_codes","',
                         "tools/check.R", fn)
    }
    chk = _csop_edit(chk, `"  AUDIT_MODE  = "blocking","',
                     `"  AUDIT_MODE  = ""' + (kind == "research" ? "advisory" : "blocking") + `"","',
                     "tools/check.R", fn)
    if (!cols(vfiles)) {
        chk = _csop_edit(chk,
            `"  CHECKS      = "tracked-data large-files secret-scan sidecars contract-audit vintage tests","',
            "  # contract-audit and vintage need the vendored toolkit (TOOLKIT_DIR):" + nl +
            "  # add them back here once it is vendored (see 00_functions/README.md)." + nl +
            `"  CHECKS      = "tracked-data large-files secret-scan sidecars tests","', "tools/check.R", fn)
    }
    s = `"  TOOLKIT_DIR = "00_functions/R","'
    chk = _csop_edit(chk, s, (flat ? `"  TOOLKIT_DIR = "00_functions","' : s), "tools/check.R", fn)
    _csop_put(F, K, "tools/check.R", chk)

    tests = _csop_edit(_csop_read(tpl + "/testthat/tests/testthat.R", fn),
        `"SOURCE_DIRS <- c("R")"',
        (kind == "research" ? `"SOURCE_DIRS <- c("R/functions")"' : "SOURCE_DIRS <- character(0)"),
        "testthat/tests/testthat.R", fn)
    s = `"TOOLKIT_DIR <- "00_functions/R" #"'
    tests = _csop_edit(tests, s, (flat ? `"TOOLKIT_DIR <- "00_functions"   #"' : s),
                       "testthat/tests/testthat.R", fn)
    _csop_put(F, K, "tests/testthat.R", tests)
    _csop_put(F, K, "tests/testthat/helper-project.R",
              _csop_read(tpl + "/testthat/tests/testthat/helper-project.R", fn))

    proj = _csop_read(tpl + "/cso_project.yml", fn)
    // Each key line must be there (_csop_edit stops with the envelope if not).
    (void) _csop_edit(proj, nl + "collaboration: ", nl + "collaboration: ", "cso_project.yml", fn)
    (void) _csop_edit(proj, nl + "collaboration_since: ", nl + "collaboration_since: ", "cso_project.yml", fn)
    proj = _csop_setline(proj, nl + "collaboration: ", collab)
    proj = _csop_setline(proj, nl + "collaboration_since: ", today)
    if (cols(members)) {
        s = "members:" + nl
        for (i = 1; i <= cols(members); i++) s = s + "  - " + members[i] + nl
        proj = _csop_edit(proj, "# members:" + nl + "#   - jdoe" + nl + "#   - kbarnes" + nl, s,
                          "cso_project.yml", fn)
    }
    _csop_put(F, K, "cso_project.yml", proj)

    if (workflows) {
        W = _csop_workflows(kind)
        for (i = 1; i <= cols(W); i++) {
            _csop_put(F, K, ".github/workflows/" + W[i], _csop_read(tpl + "/workflows/" + W[i], fn))
        }
    }

    if (cols(vfiles)) {
        for (i = 1; i <= cols(vfiles); i++) _csop_put(F, K, vdir + "/" + vfiles[i], asarray(B, vfiles[i]))
        man = ("# .toolkit_manifest.yml -- the cso-toolkit vintage this repository vendors.",
               "# Written by " + fn + "(); fields: cso-toolkit templates/.toolkit_manifest.yml.",
               "# Update it every time you re-vendor, in the same pull request.",
               `"source: "unicef-drp/cso-toolkit""',
               `"pulled_version: ""' + tag + `"""',
               `"pulled_commit: ""' + sha + `"""',
               `"pulled_date: ""' + today + `"""',
               `"pulled_by: ""' + st_local("__user") + `"""',
               `"# target_version: ""' + tag + `""   # optional: warn when pulled_version is behind"',
               "",
               "# Files vendored from cso-toolkit/r/R/ at pulled_version into " + vdir + "/",
               "vendored:")
        for (i = 1; i <= cols(vfiles); i++) man = man, "  - " + vfiles[i]
        man = man, ("", "# Vendored files edited locally (cso_toolkit_pull() skips them).", "local_edits: []")
        mfst = _csov_join(man, nl) + nl
        _csop_put(F, K, vdir + "/.toolkit_manifest.yml", mfst)
    }
    K = _csov_sorted(K)
}

// ---- git ------------------------------------------------------------------------------------

void _csop_git1(string scalar root, string scalar args, string scalar fn)
{
    string rowvector L, E
    if (!_csov_git2(root, args, L, E)) {
        _csov_fail(_csov_fname(fn) + "The files were written, but @@git " + args + "@@ failed:" + char(10) +
            "   " + _csov_join(E, char(10) + "   ") + char(10) +
            "  Fix: run the git steps by hand (README.md > Quick start).", 459)
    }
}

// git init (develop first), the hook path, the hook's mode bit.
void _csop_git_setup(string scalar root, string scalar fn, real scalar verbose)
{
    if (!fileexists(root + "/.git") & !direxists(root + "/.git")) {
        _csop_git1(root, "init --quiet", fn)
        // Two trunks: work starts on develop; main is created at the first release.
        _csop_git1(root, "symbolic-ref HEAD refs/heads/develop", fn)
        if (verbose) _csov_say(_csov_fname(fn) + "git init: first branch develop")
    }
    _csop_git1(root, "config core.hooksPath .githooks", fn)
    // Stage the hook with its executable bit, so it runs on macOS and Linux clones too.
    _csop_git1(root, "add --chmod=+x -- .githooks/pre-push tools/check", fn)
    if (verbose) _csov_say(_csov_fname(fn) + "git: core.hooksPath = .githooks; .githooks/pre-push and " +
        "tools/check staged as executable")
}

// ---- entry ------------------------------------------------------------------------------------

void _csop_main()
{
    external string scalar _csov_fn
    external transmorphic _csov_B, _csov_R
    external string rowvector _csov_RN, _csov_T
    external string colvector _csov_W
    string scalar kind, fn, path, collab, title, name, src, tag, sha, b, tpl, root, t, cur, al
    string rowvector members, bad, vfiles, absent, optional, missing, kept, rel, K, st, conf, dirs
    real scalar verbose, debug, i, nw, no, nu, vendor
    transmorphic B, F

    kind = st_local("__kind")
    fn = st_local("__fn")
    _csov_fn = fn
    _csov_B = asarray_create()
    _csov_R = asarray_create()
    _csov_RN = J(1, 0, "")
    _csov_T = J(1, 5, "")
    _csov_W = J(0, 1, "")
    verbose = strtoreal(st_local("__verbose"))
    debug = strtoreal(st_local("__debug"))
    vendor = strtoreal(st_local("__vendor"))

    path = subinstr(st_local("__path"), char(92), "/")
    if (strtoreal(st_local("__npath")) != 1 | path == "") {
        _csov_fail(_csov_fname(fn) + "The path must be one folder path." + char(10) +
            `"  Fix: pass the folder of the new repository, e.g. "C:/GitHub/my-paper"."', 198)
    }
    if (fileexists(path) & !direxists(path)) {
        _csov_fail(_csov_fname(fn) + path + " is a file, not a folder." + char(10) +
            "  Fix: pass the folder of the new repository.", 602)
    }
    collab = st_local("collaboration")
    if (collab != "single-producer" & collab != "multi-producer") {
        _csov_fail(_csov_fname(fn) + `"collaboration() must be "single-producer" or "multi-producer"; "' +
            "it has no default." + char(10) +
            "  Why: how many people may produce results is a project decision, committed in " +
            "cso_project.yml, and the toolkit does not guess it (as dw_mode has no default)." + char(10) +
            "  Fix: pass collaboration(single-producer) (one producer, the others review) or " +
            "collaboration(multi-producer) (several co-authors produce).", 198)
    }
    if (!_csov_in(st_local("vendorlayout"), ("language", "flat"))) {
        _csov_fail(_csov_fname(fn) + "vendorlayout() must be language or flat." + char(10) +
            "  Fix: language (the default) puts the R helpers in 00_functions/R/, so that Python and " +
            "Stata copies can have their own folders beside it; flat puts them in 00_functions/.", 198)
    }
    members = J(1, 0, "")
    for (i = 1; i <= strtoreal(st_local("__nmem")); i++) members = members, st_local("__mem" + strofreal(i))
    bad = J(1, 0, "")
    for (i = 1; i <= cols(members); i++) {
        if (!ustrregexm(members[i], "^[A-Za-z0-9][A-Za-z0-9._-]*$")) bad = bad, "'" + members[i] + "'"
    }
    if (cols(bad)) {
        _csov_fail(_csov_fname(fn) + "Member handle(s) not usable as plain YAML: " + _csov_join(bad, ", ") +
            char(10) + "  Fix: pass user names or GitHub handles (letters, digits, '.', '_', '-').", 198)
    }
    name = _csop_name(path)
    title = st_local("title")
    if (title == "") title = name

    // The helpers to vendor: the kind's set, or the files named plus the three
    // tools/check.R needs.
    vfiles = J(1, 0, "")
    if (vendor) vfiles = _csop_vendor_set(kind)
    else if (st_local("vendorfiles") != "") vfiles = _csov_uniq((_csop_required(), tokens(st_local("vendorfiles"))))
    src = _csov_local(st_local("toolkitsource"))
    tag = ""
    sha = ""
    B = asarray_create()
    kept = J(1, 0, "")
    if (cols(vfiles)) {
        // No toolkitsource() and no CSO_TOOLKIT_ROOT: the clone these commands
        // were loaded from (as R falls back to its source checkout).
        if (src == "" & _csop_self_clone() != "") {
            if (_csov_isfile(_csop_self_clone() + "/r/R/dw_io.R")) src = _csop_self_clone()
        }
        al = "or leave out vendor and vendor by hand later"
        src = _csov_toolkit_source(src, fn, al)
        // Always a release tag, read from git history: never the working tree.
        rel = _csov_resolve_tag(src, st_local("toolkitversion"), fn, "toolkitversion")
        tag = rel[1]
        sha = rel[2]
        _csov_prefetch(src, (sha + ":r/R/") :+ vfiles)
        absent = J(1, 0, "")
        for (i = 1; i <= cols(vfiles); i++) {
            if (_csov_blob(src, sha, "r/R/" + vfiles[i], b)) asarray(B, vfiles[i], b)
            else absent = absent, vfiles[i]
        }
        // The default set may name helpers newer than an older tag: those are
        // skipped (and named). A file named, or one tools/check.R needs, must be there.
        optional = J(1, 0, "")
        missing = J(1, 0, "")
        for (i = 1; i <= cols(absent); i++) {
            if (vendor & !_csov_in(absent[i], _csop_required())) optional = optional, absent[i]
            else missing = missing, absent[i]
        }
        if (cols(missing)) {
            _csov_fail(_csov_fname(fn) + "Not in r/R/ at " + tag + " (" + substr(sha, 1, 7) + "): " +
                _csov_join(missing, ", ") + char(10) + "  Nothing was written." + char(10) +
                "  Fix: check the file names, or pass a toolkitversion() that has them.", 601)
        }
        if (cols(optional) & verbose) {
            _csov_say(_csov_fname(fn) + "not in " + tag + ", so not vendored: " + _csov_join(optional, ", ") +
                " (re-vendor from a later release to add them)")
        }
        for (i = 1; i <= cols(vfiles); i++) if (!_csov_in(vfiles[i], absent)) kept = kept, vfiles[i]
    }
    if (strtoreal(st_local("__git")) & !_csov_have_git()) {
        _csov_fail(_csov_fname(fn) + "git was asked for, but git is not on the PATH." + char(10) +
            "  Fix: install git, or leave out git and run git init yourself.", 459)
    }
    tpl = _csop_templates(src, fn)
    _csov_dbg(fn, debug, "templates: " + tpl + "; toolkit source: " + (src != "" ? src : "<none>") +
        (tag != "" ? " at " + tag + " (" + sha + ")" : ""))

    F = asarray_create()
    _csop_files(kind, name, title, collab, members, kept, B, tag, sha, tpl,
                strtoreal(st_local("__workflows")), fn, F, K)

    // Decide every file before writing any: never a half-written project.
    root = path
    while (strlen(root) > 1 & substr(root, -1, 1) == "/") root = substr(root, 1, strlen(root) - 1)
    dirs = J(1, 0, "")
    for (i = 1; i <= cols(K); i++) if (direxists(root + "/" + K[i])) dirs = dirs, K[i]
    if (cols(dirs)) {
        _csov_fail(_csov_fname(fn) + "These paths are folders under " + path +
            ", where the project needs files:" + char(10) + "   " + _csov_join(dirs, char(10) + "   ") + char(10) +
            "  Nothing was written." + char(10) + "  Fix: move the folders away, or choose another path.", 602)
    }
    st = J(1, cols(K), "")
    conf = J(1, 0, "")
    for (i = 1; i <= cols(K); i++) {
        if (!fileexists(root + "/" + K[i])) st[i] = "written"
        else {
            (void) _csov_readf(root + "/" + K[i], t)
            if (t == asarray(F, K[i])) st[i] = "unchanged"
            else {
                st[i] = "conflict"
                conf = conf, K[i]
            }
        }
    }
    if (cols(conf) & !strtoreal(st_local("__overwrite"))) {
        _csov_fail(_csov_fname(fn) + strofreal(cols(conf)) + " file(s) already exist under " + path +
            " with different content:" + char(10) + "   " + _csov_join(conf, char(10) + "   ") + char(10) +
            "  Nothing was written." + char(10) +
            "  Fix: choose an empty folder, move those files away, or pass overwrite to replace them.", 602)
    }
    for (i = 1; i <= cols(K); i++) {
        if (st[i] == "conflict") st[i] = "overwritten"
        if (st[i] == "unchanged") continue
        _csov_mkdirs(_csov_parent(root + "/" + K[i]))
        _csov_writef(root + "/" + K[i], asarray(F, K[i]))
    }
    if (c("os") != "Windows") {
        (void) _csov_run("chmod 755 " + _csov_q(root + "/.githooks/pre-push") + " " +
            _csov_q(root + "/tools/check"), "", _csov_tmpname(), _csov_tmpname())
    }
    if (strtoreal(st_local("__git"))) _csop_git_setup(root, fn, verbose)

    nw = no = nu = 0
    for (i = 1; i <= cols(K); i++) {
        _csov_ret("path" + strofreal(i), K[i])
        _csov_ret("status" + strofreal(i), st[i])
        nw = nw + (st[i] == "written")
        no = no + (st[i] == "overwritten")
        nu = nu + (st[i] == "unchanged")
    }
    _csov_rets("n", cols(K))
    _csov_rets("nwritten", nw)
    _csov_rets("noverwritten", no)
    _csov_rets("nunchanged", nu)
    _csov_ret("project", name)
    _csov_ret("templates", tpl)
    if (tag != "") {
        _csov_ret("pulled_version", tag)
        _csov_ret("pulled_commit", sha)
        _csov_rets("nvendored", cols(kept))
    }

    if (verbose) {
        cur = pwd()
        chdir(root)
        t = subinstr(pwd(), char(92), "/")
        chdir(cur)
        if (strlen(t) > 1 & substr(t, -1, 1) == "/") t = substr(t, 1, strlen(t) - 1)
        _csov_say(_csov_fname(fn) + kind + " project at " + t + ": " + strofreal(nw) + " file(s) written, " +
            strofreal(no) + " overwritten, " + strofreal(nu) + " unchanged")
        if (tag != "") {
            _csov_say(_csov_fname(fn) + "vendored " + strofreal(cols(kept)) + " helper(s) from cso-toolkit " +
                tag + " (commit " + substr(sha, 1, 7) + ")")
        }
        _csov_say(_csov_t(_csov_fname(fn) + "check records: run @@sh tools/check --record@@ before each push; " +
            "on GitHub require the status @@check-record@@ and up-to-date branches for develop and main " +
            "(handbook chapter 'Checks and CI')"))
        _csov_say(_csov_fname(fn) + "next: README.md > Quick start" +
            (cols(kept) ? "" : "; vendor the toolkit into 00_functions/" +
            (st_local("vendorlayout") == "flat" ? "" : "R/") + " (00_functions/README.md)"))
    }
    _csov_publish()
}

end
