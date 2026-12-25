*! version 1.0 14DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_profile_review -- audit a profile do-file for the blocks the contract expects.
*
* Stata sibling of R/Python dw_profile_review(). Reads a profile do-file
* (as dw_profile_create writes it, or one written by hand) and runs the
* same ten presence checks, with Stata's commands in the patterns:
*
*   Profile sentinel object                 global profile_<repo> 1
*   Cross-platform user identification      : env USERNAME / : env USER
*   Reproducibility seed                    set seed            (warn)
*   user_config.yml load                    dw_load_config (or yaml read of user_config.yml)
*   User block in user_config.yml           dw_load_config reads it    (warn)
*   dw_mode (producer/reviewer) resolution  dw_mode, producer and reviewer
*   dw_require_no_api guard                 dw_require_no_api
*   Z: drive availability advisory          dw_z_available / network_root "Z:  (warn)
*   Collaboration model block               dw_collaboration, or no multi-producer cso_project.yml
*   Packages block                          adopath, which, net install, ssc install  (warn)
*
* Pattern-based, not parse-based, so a profile written before this helper
* passes when it holds the blocks. norequiredwmode turns a missing dw_mode
* block or guard into a warning; requirezdrive makes a missing Z: advisory
* a failure. A missing file stops with error 601.
*
*   dw_profile_review "<profile.do>" [, norequiredwmode requirezdrive]
*
* Returns r(n) (checks), r(check#), r(status#) (pass, warn or fail),
* r(detail#), and r(npass), r(nwarn), r(nfail).

cap program drop dw_profile_review
program define   dw_profile_review, rclass
    version 16
    syntax anything(name=path id="profile") [, noREQUIREDwmode REQUIREZdrive]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local path `path'
    local path = subinstr(`"`path'"', "\", "/", .)
    mata: st_local("isfile", strofreal(fileexists(st_local("path")) & !direxists(st_local("path"))))
    if !`isfile' {
        noi di as error `"{phang}[cso_toolkit.dw_profile_review] Profile file not found: `path'{p_end}"'
        noi di as error `"{phang}  Fix: pass the correct path; relative paths are resolved against `c(pwd)'.{p_end}"'
        error 601
    }
    mata: st_local("folder", subinstr(pathresolve(c("pwd"), st_local("path")), char(92), "/"))
    local folder = substr(`"`folder'"', 1, strrpos(`"`folder'"', "/") - 1)

    * The project's collaboration model, read with dw_collaboration without
    * changing the session's state.
    local model "single-producer"
    local pfile ""
    local g1 `"$dw_collaboration_model"'
    local g2 `"$dw_project_file"'
    local g3 `"$dw_session_start"'
    capture quietly dw_collaboration, root(`"`folder'"') refresh
    if _rc local model "invalid"
    else {
        local model `"`r(model)'"'
        local pfile `"`r(file)'"'
    }
    global dw_collaboration_model `"`g1'"'
    global dw_project_file `"`g2'"'
    global dw_session_start `"`g3'"'
    if "`model'" == "invalid" {
        * Name the file dw_collaboration could not read.
        local d `"`folder'"'
        forvalues i = 1/64 {
            capture confirm file `"`d'/cso_project.yml"'
            if !_rc {
                local pfile `"`d'/cso_project.yml"'
                continue, break
            }
            local slash = strrpos(`"`d'"', "/")
            if `slash' <= 1 continue, break
            local d = substr(`"`d'"', 1, `slash' - 1)
        }
    }

    local __bad 0
    mata: _dwpr_run(st_local("path"), "`requiredwmode'" == "", "`requirezdrive'" != "", ///
        st_local("model"), st_local("pfile"))
    if `__bad' {
        noi di as error `"{phang}[cso_toolkit.dw_profile_review] `path' is not UTF-8.{p_end}"'
        noi di as error "{phang}  Fix: re-save the profile as UTF-8.{p_end}"
        error 610
    }

    if `verbose' {
        mata: st_local("full", subinstr(pathresolve(c("pwd"), st_local("path")), char(92), "/"))
        noi di as txt _n `"Profile review: `full'"'
        noi di as txt "{hline 72}"
        forvalues i = 1/`__n' {
            local icon = cond("`__status`i''" == "pass", "[OK]", cond("`__status`i''" == "warn", "[!]", "[X]"))
            noi di as txt "`icon'" _col(7) "`__check`i''" _col(52) `"`__detail`i''"'
        }
        noi di as txt "{hline 72}"
        noi di as txt "`__npass' passed, `__nwarn' warnings, `__nfail' failures."
    }

    return scalar n = `__n'
    return scalar npass = `__npass'
    return scalar nwarn = `__nwarn'
    return scalar nfail = `__nfail'
    forvalues i = `__n'(-1)1 {
        return local check`i' : copy local __check`i'
        return local status`i' : copy local __status`i'
        return local detail`i' : copy local __detail`i'
    }
end

capture mata: mata drop _dwpr_run()

mata:

void _dwpr_run(string scalar path, real scalar reqmode, real scalar reqz,
    string scalar model, string scalar pfile)
{
    real scalar fh, n, i, ok, np, nw, nf
    string scalar src, pre, lvl, s
    string matrix C
    fh = fopen(path, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fseek(fh, 0, -1)
    src = (n > 0 ? fread(fh, n) : "")
    fclose(fh)
    if (ustrinvalidcnt(src) > 0) {
        st_local("__bad", "1")
        return
    }
    pre = "(?m)^\s*(?:(?:quietly|qui|noisily|noi|capture|cap)\b\s*:?\s*)*"
    C = J(0, 3, "")

    // 1. Profile sentinel
    ok = ustrregexm(src, "(?m)^\s*global\s+profile_[A-Za-z0-9_]+\s+(?:=\s*)?" + char(34) + "?(?:1|true)\b")
    s = (ok ? "Found: " + strtrim(ustrregexs(0)) : "")
    C = C \ ("Profile sentinel object", (ok ? "pass" : "fail"),
        (ok ? s : "Missing global profile_<repo> 1 sentinel -- sector scripts cannot verify the profile was run."))

    // 2. Cross-platform user identification
    ok = ustrregexm(src, ":\s*env\s+(?:USERNAME|USER)\b")
    C = C \ ("Cross-platform user identification", (ok ? "pass" : "fail"),
        (ok ? "Reads USERNAME / USER with : env." :
              "Profile never reads USERNAME / USER -- Mac/Linux/Windows paths may break."))

    // 3. Reproducibility seed
    ok = ustrregexm(src, pre + "set\s+seed\s")
    C = C \ ("Reproducibility seed", (ok ? "pass" : "warn"),
        (ok ? "A set seed call is present." : "No set seed -- reruns are not bit-reproducible."))

    // 4. user_config.yml load
    ok = ustrregexm(src, "\bdw_load_config\b") |
        (ustrregexm(src, "user_config\.ya?ml") & ustrregexm(src, "\byaml\s+read\b"))
    C = C \ ("user_config.yml load", (ok ? "pass" : "fail"),
        (ok ? "Loads user_config.yml with dw_load_config." :
              "Profile never reads user_config.yml -- per-user paths and dw_mode cannot resolve."))

    // 4b. The user's block: dw_load_config reads it first, then top-level keys.
    ok = ustrregexm(src, "\bdw_load_config\b")
    C = C \ ("User block in user_config.yml", (ok ? "pass" : "warn"),
        (ok ? "dw_load_config reads the settings under the user's name, then top-level keys." :
              "Does not read the user's block -- with the user_config.yml template (settings nested under the user name) dw_mode and the paths do not resolve. Call dw_load_config (dw_profile_create emits it)."))

    // 5. dw_mode resolution
    lvl = (reqmode ? "fail" : "warn")
    ok = ustrregexm(src, "dw_mode") & ustrregexm(src, "producer") & ustrregexm(src, "reviewer")
    C = C \ ("dw_mode (producer/reviewer) resolution", (ok ? "pass" : lvl),
        (ok ? "dw_mode resolved against producer / reviewer." :
              "dw_mode block missing -- the dw_use / dw_save route-by-mode contract will not engage."))

    // 6. dw_require_no_api guard
    ok = ustrregexm(src, "dw_require_no_api")
    C = C \ ("dw_require_no_api guard", (ok ? "pass" : lvl),
        (ok ? "dw_require_no_api is named or invoked." :
              "dw_require_no_api not named -- reviewer mode cannot enforce the no-API rule."))

    // 7. Z: drive advisory
    ok = ustrregexm(src, "dw_z_available") | ustrregexm(src, "network_root\s*=?\s*" + char(34) + "Z:")
    C = C \ ("Z: drive availability advisory", (ok ? "pass" : (reqz ? "fail" : "warn")),
        (ok ? "Z: drive availability is checked." :
              "Z: drive advisory not present -- runs without the legacy mirror will be silent."))

    // 8. Collaboration model block
    if (ustrregexm(src, pre + "dw_collaboration\b")) {
        C = C \ ("Collaboration model block", "pass", "Resolves the collaboration model with dw_collaboration.")
    }
    else if (model == "multi-producer") {
        C = C \ ("Collaboration model block", "warn", pfile +
            " sets multi-producer but the profile never calls dw_collaboration -- add the block dw_profile_create emits so every session shows the model at load.")
    }
    else if (model == "invalid") {
        C = C \ ("Collaboration model block", "warn", pfile +
            " cannot be read -- run dw_collaboration to see the error.")
    }
    else {
        C = C \ ("Collaboration model block", "pass",
            "Single-producer project (no multi-producer cso_project.yml); the block is optional.")
    }

    // 9. Packages block
    ok = ustrregexm(src, pre + "(?:adopath|which|net\s+install|ssc\s+install)\b")
    C = C \ ("Packages block", (ok ? "pass" : "warn"),
        (ok ? "A packages block (adopath / which / net install) is present." :
              "No adopath, which or net install -- the pipeline likely fails on its first toolkit command."))

    np = nw = nf = 0
    for (i = 1; i <= rows(C); i++) {
        st_local("__check" + strofreal(i), C[i, 1])
        st_local("__status" + strofreal(i), C[i, 2])
        st_local("__detail" + strofreal(i), C[i, 3])
        np = np + (C[i, 2] == "pass")
        nw = nw + (C[i, 2] == "warn")
        nf = nf + (C[i, 2] == "fail")
    }
    st_local("__n", strofreal(rows(C)))
    st_local("__npass", strofreal(np))
    st_local("__nwarn", strofreal(nw))
    st_local("__nfail", strofreal(nf))
}

end
