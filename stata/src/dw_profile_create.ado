*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_profile_create -- write a project profile do-file for a CSO pipeline.
*
* Stata sibling of R/Python dw_profile_create(). Writes
* profile_<repo>.do, wired with the standard CSO blocks: a reproducibility
* seed, cross-platform user identification, the repository name and root,
* an optional Z: drive advisory, dw_load_config (the user's block of
* ~/.config/user_config.yml first, then top-level keys; dw_mode resolved as
* dw_mode_by_project for this repository, then dw_mode, with no default),
* the producer / reviewer block (the agent-session notice, $dw_apis_allowed
* and the dw_require_no_api guard), the collaboration model
* (dw_collaboration), a packages block and the profile sentinel
* $profile_<repo> (runs of - and . in <repo> become _).
*
*   dw_profile_create <repo> [, title() outputpath() nodwmode zdrivecheck
*       author() overwrite]
*
* dw_load_config always resolves dw_mode, so nodwmode leaves out only the
* producer / reviewer block. An existing file stops with error 602 unless
* overwrite is given (replace before v0.21.0; it stops). Returns r(path), the file written.

cap program drop dw_profile_create
program define   dw_profile_create, rclass
    version 16
    syntax anything(name=repo id="repository name") [, TItle(string) OUTputpath(string) ///
        noDWmode ZDRIVEcheck AUTHor(string) OVERWRITE REPLACE]
    if "`replace'" != "" _dw_args renamed dw_profile_create replace overwrite
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local repo `repo'
    if `"`title'"' == "" local title `"`repo'"'
    if `"`author'"' == "" {
        local author : env USERNAME
        foreach v in LOGNAME USER LNAME {
            if `"`author'"' == "" local author : env `v'
        }
        if `"`author'"' == "" local author `"`c(username)'"'
    }
    if `"`outputpath'"' == "" local outputpath "."
    local outputpath = subinstr(`"`outputpath'"', "\", "/", .)
    mata: st_local("hasdir", strofreal(direxists(st_local("outputpath"))))
    if !`hasdir' {
        capture mata: _dwpc_mkdirs(st_local("outputpath"))
        mata: st_local("hasdir", strofreal(direxists(st_local("outputpath"))))
        if !`hasdir' {
            noi di as error `"{phang}[cso_toolkit.dw_profile_create] Cannot create `outputpath'.{p_end}"'
            noi di as error "{phang}  Fix: check the folder's permissions, or pass a writable outputpath().{p_end}"
            error 603
        }
    }
    local path `"`outputpath'/profile_`repo'.do"'
    capture confirm file `"`path'"'
    if !_rc & "`overwrite'" == "" {
        noi di as error `"{phang}[cso_toolkit.dw_profile_create] File already exists: `path'{p_end}"'
        noi di as error "{phang}  Fix: pass overwrite to replace it, or delete the existing profile first.{p_end}"
        error 602
    }
    local sentinel = "profile_" + ustrregexra(`"`repo'"', "[-.]+", "_")
    local stamp = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD") + " " + substr(c(current_time), 1, 5)
    mata: _dwpc_write(st_local("path"), st_local("repo"), st_local("title"), st_local("author"), ///
        st_local("stamp"), st_local("sentinel"), "`dwmode'" == "", "`zdrivecheck'" != "")
    mata: st_local("full", subinstr(pathresolve(c("pwd"), st_local("path")), char(92), "/"))
    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_profile_create] Profile written: `full'{p_end}"'
    return local path `"`full'"'
end

capture mata: mata drop _dwpc_write()
capture mata: mata drop _dwpc_mkdirs()

mata:

void _dwpc_mkdirs(string scalar d)
{
    string rowvector parts
    string scalar acc
    real scalar i
    parts = tokens(d, "/")
    parts = select(parts, parts :!= "/")
    acc = (substr(d, 1, 1) == "/" ? "/" : "")
    for (i = 1; i <= cols(parts); i++) {
        acc = (acc == "" | acc == "/" ? acc : acc + "/") + parts[i]
        if (strpos(parts[i], ":") & i == 1) continue
        if (!direxists(acc)) (void) _mkdir(acc)
    }
}

void _dwpc_write(string scalar path, string scalar repo, string scalar title,
    string scalar author, string scalar stamp, string scalar sentinel,
    real scalar mode, real scalar zdrive)
{
    string colvector L
    string scalar q, b, fn
    real scalar fh, i
    q = char(34)
    b = char(96)
    fn = "profile_" + repo + ".do"
    L = J(0, 1, "")
    L = L \ "*===================================================================="
    L = L \ ("* Project: " + title)
    L = L \ ("* Script : " + fn)
    L = L \ "* Purpose: sets user-specific paths, loads the user configuration,"
    L = L \ "*          settles the producer / reviewer mode and prepares the"
    L = L \ "*          working environment for pipeline execution."
    L = L \ ("* Author : " + author)
    L = L \ ("* Created: " + stamp)
    L = L \ "* Toolkit: cso-toolkit (https://github.com/unicef-drp/cso-toolkit)"
    L = L \ "*===================================================================="
    L = L \ ""
    L = L \ "version 16"
    L = L \ "set varabbrev off"
    L = L \ ""
    L = L \ "* Reproducibility seed"
    L = L \ "set seed 12345"
    L = L \ ""
    L = L \ "* ----------------------------------------"
    L = L \ "* 1. User identification (cross-platform)"
    L = L \ "* ----------------------------------------"
    L = L \ "* USERNAME, then LOGNAME, USER, LNAME, then c(username): the order the"
    L = L \ "* toolkit records in sidecars."
    L = L \ "local USERNAME : env USERNAME"
    L = L \ "foreach v in LOGNAME USER LNAME {"
    L = L \ ("    if " + b + q + b + "USERNAME'" + q + "' == " + q + q + " local USERNAME : env " + b + "v'")
    L = L \ "}"
    L = L \ ("if " + b + q + b + "USERNAME'" + q + "' == " + q + q + " local USERNAME " + q + b + "c(username)'" + q)
    L = L \ ("global USERNAME " + b + q + b + "USERNAME'" + q + "'")
    L = L \ ""
    L = L \ "* ----------------------------------------"
    L = L \ "* 2. Repository name and root"
    L = L \ "* ----------------------------------------"
    L = L \ ("global repo_name " + q + repo + q)
    L = L \ "* The folder the profile is run from, unless rootFolder is set first."
    L = L \ "* Sector scripts build their input and output paths from projectFolder."
    L = L \ ("if " + q + "" + char(36) + "rootFolder" + q + " == " + q + q + " global rootFolder " + b + q + b + "c(pwd)'" + q + "'")
    L = L \ ("global projectFolder " + b + q + "" + char(36) + "rootFolder" + q + "'")
    L = L \ ""
    if (zdrive) {
        L = L \ "* ----------------------------------------"
        L = L \ "* 3. Z: drive -- non-blocking advisory"
        L = L \ "* ----------------------------------------"
        L = L \ "* The Z: drive is the legacy file-share mirror of canonical deposits."
        L = L \ "* Its absence does NOT stop execution: an advisory only."
        L = L \ ("global network_root " + q + "Z:/" + q)
        L = L \ "mata: st_global(" + q + "dw_z_available" + q + ", strofreal(direxists(st_global(" + q + "network_root" + q + "))))"
        L = L \ ("if " + q + "" + char(36) + "dw_z_available" + q + " != " + q + "1" + q + " di as text " + q + "[!] Network drive (Z:) not mounted - NON-BLOCKING" + q)
        L = L \ ""
    }
    L = L \ "* ----------------------------------------"
    L = L \ "* 4. User configuration (user_config.yml)"
    L = L \ "* ----------------------------------------"
    L = L \ "* ~/.config/user_config.yml serves every cso-toolkit project. Settings sit"
    L = L \ "* in a block named after the user; top-level keys are read as a fallback."
    L = L \ "* dw_load_config sets " + char(36) + "dw_mode and the team* globals, and stops when"
    L = L \ "* dw_mode is missing: dw_mode_by_project for this repository, then"
    L = L \ "* dw_mode, each from the user block first; no default."
    L = L \ ("dw_load_config, project(" + q + repo + q + ")")
    L = L \ ""
    if (mode) {
        L = L \ "* ----------------------------------------"
        L = L \ "* 5. Producer / reviewer mode (cso-toolkit contract)"
        L = L \ "* ----------------------------------------"
        L = L \ "* A producer may call live APIs and write the canonical deposit; a"
        L = L \ "* reviewer reads frozen caches and writes to the sandbox only."
        L = L \ ("global dw_apis_allowed = cond(" + q + "" + char(36) + "dw_mode" + q + " == " + q + "producer" + q + ", " + q + "true" + q + ", " + q + "false" + q + ")")
        L = L \ "* Agent sessions: Claude Code sets CLAUDE_CODE_CHILD_SESSION=1 in the"
        L = L \ "* commands it runs. An agent works as reviewer unless the person running"
        L = L \ "* the session chose producer (AGENTS.md); say so when it is a producer."
        L = L \ "local agent : env CLAUDE_CODE_CHILD_SESSION"
        L = L \ ("if " + q + "" + char(36) + "dw_mode" + q + " == " + q + "producer" + q + " & " + q + b + "agent'" + q + " == " + q + "1" + q + " {")
        L = L \ ("    di as text " + q + "[!] profile: a Claude Code session is running as producer for " + char(36) + "repo_name: it writes outputs and may call live APIs. Agents work as reviewer unless the person running the session chose producer (AGENTS.md)." + q)
        L = L \ "}"
        L = L \ "* A script about to make a live network call runs the guard first:"
        L = L \ ("*     dw_require_no_api, context(" + q + "<sector>/<script>" + q + ")")
        L = L \ "* It stops in reviewer mode and returns silently otherwise."
        L = L \ ""
    }
    L = L \ "* ----------------------------------------"
    L = L \ "* 6. Collaboration model (cso_project.yml, committed in the repo)"
    L = L \ "* ----------------------------------------"
    L = L \ "* dw_mode above is per person; how many people may PRODUCE is a project"
    L = L \ "* property set in cso_project.yml at the repository root (no file ="
    L = L \ "* single-producer). Resolve it once per session and show it."
    L = L \ ("dw_collaboration, root(" + b + q + "" + char(36) + "rootFolder" + q + "') reload")
    L = L \ ("di as text " + q + "[OK] Collaboration model: " + b + "r(model)'" + q)
    L = L \ ""
    L = L \ "* ----------------------------------------"
    L = L \ "* 7. Packages (extend as needed by the pipeline)"
    L = L \ "* ----------------------------------------"
    L = L \ "* The toolkit's ado files must be on the adopath: a vendored copy"
    L = L \ "* (adopath ++ <copy>) or net install."
    L = L \ "capture which dw_save"
    L = L \ "if _rc {"
    L = L \ ("    di as error " + q + "[X] cso-toolkit is not on the adopath: adopath ++ the stata/src folder of a copy, or net install it." + q)
    L = L \ "    exit 199"
    L = L \ "}"
    L = L \ ""
    L = L \ "* ----------------------------------------"
    L = L \ "* 8. Profile sentinel"
    L = L \ "* ----------------------------------------"
    L = L \ ("global " + sentinel + " 1")
    L = L \ ("di as text " + q + "[OK] " + fn + " loaded" + q)
    if (fileexists(path)) unlink(path)
    fh = fopen(path, "w")
    for (i = 1; i <= rows(L); i++) fwrite(fh, L[i] + char(10))
    fclose(fh)
}

end
