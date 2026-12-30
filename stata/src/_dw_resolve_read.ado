*! version 1.0 30DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_resolve_read -- where a file is read from, in the session's mode.
*
* Internal (dw_use, dw_unzip); .resolve_for_read() in R and _resolve_for_read()
* in Python.
*
*   _dw_resolve_read "<path>" "<name>" <1|0>
*
* A reviewer or a publisher reads the deposit first, then Z:, then a local
* copy. A producer, or a session without a mode, reads the path as given, then
* the same path in the deposit. The last argument is 0 to look no further than
* the path. Stops (601) when no place has the file. Returns r(path) and
* r(resolution): literal, teams_canonical, z_mirror or local_fallback.

cap program drop _dw_resolve_read
program define   _dw_resolve_read, rclass
    version 16
    args fullpath filename fb
    local resolved ""
    local resolution "literal"
    if inlist("$dw_mode", "reviewer", "publisher") {
        local who = cond("$dw_mode" == "publisher", "Publisher", "Reviewer")
        * Network-first: Teams canonical -> Z: drive -> repo-local.
        * If the caller passed a path that is ALREADY canonical or Z:,
        * skip the prefix-swap and accept the literal first so a
        * caller doing `dw_use, filename("...", path("$teamsWrkDataCanonical/..."))`
        * does not falsely hard-stop with `nofallback_canonical`.
        quietly dw_is_canonical `"`fullpath'"'
        if r(canonical) {
            local where = cond(`"`r(where)'"' == "Z: drive", "z_mirror", "teams_canonical")
            capture confirm file `"`fullpath'"'
            if _rc == 0 {
                local resolved `"`fullpath'"'
                local resolution "`where'"
            }
        }

        * The file's places in the deposit and on Z:, as dw_save finds them:
        * r(z) is empty when $dw_z_available is not set.
        _dw_places `"`fullpath'"'
        local teams_alt `"`r(teams)'"'
        local z_alt `"`r(z)'"'

        * 2a. Try Teams canonical
        if "`resolved'" == "" & `"`teams_alt'"' != "" {
            capture confirm file `"`teams_alt'"'
            if _rc == 0 {
                local resolved `"`teams_alt'"'
                local resolution "teams_canonical"
            }
        }

        * 2b. Try Z: drive mirror (derived from Teams canonical)
        if "`resolved'" == "" & `"`z_alt'"' != "" {
            capture confirm file `"`z_alt'"'
            if _rc == 0 {
                _dw_warn USE_Z_COPY, fn(dw_use) path(`"`z_alt'"') ///
                    message(`"The deposit does not have `filename', or cannot be reached: its copy on Z: was read, `z_alt'."') ///
                    why("the two shared stores should hold the same file, and only one has it.") ///
                    fix("check that Teams is in sync; if the file is not in the deposit, ask the producer to save it again.")
                local resolved `"`z_alt'"'
                local resolution "z_mirror"
            }
        }

        * 2c. Repo-local fallback with provenance warning
        if "`resolved'" == "" & `fb' == 1 {
            capture confirm file `"`fullpath'"'
            if _rc == 0 {
                _dw_warn USE_LOCAL_COPY, fn(dw_use) path(`"`fullpath'"') ///
                    message(`"`who'-mode canonical paths unavailable; falling back to repo-local copy at `fullpath'."') ///
                    why("nothing says that this copy is the deposited file, so a result made from it is not a review.") ///
                    fix("reconnect to Teams or Z: and run it again.")
                local resolved `"`fullpath'"'
                local resolution "local_fallback"
            }
        }

        * 2d. Hard-stop
        if "`resolved'" == "" {
            _dw_warn FILE_NOT_FOUND, fn(dw_use) rc(601) path(`"`fullpath'"') ///
                message("`who'-mode read: file `filename' not found on Teams, Z:, or in the repo.") ///
                fix("the producer has not deposited this artifact yet, or your network mount is missing. Contact the sector producer.")
        }
    }
    else {
        * Producer / unknown mode -- local-first with canonical fallback (v0.3.0)
        capture confirm file `"`fullpath'"'
        if _rc == 0 {
            local resolved `"`fullpath'"'
            local resolution "literal"
        }
        else if `fb' == 1 {
            * Try canonical equivalents
            foreach k in RawData WrkData Folder {
                if `"`resolved'"' != "" continue
                _dw_swap_root `"`fullpath'"' `"${teams`k'}"' `"${teams`k'Canonical}"'
                local alt `"`r(path)'"'
                if `"`alt'"' == "" continue
                capture confirm file `"`alt'"'
                if _rc == 0 {
                    local resolved `"`alt'"'
                    local resolution "teams_canonical"
                }
            }
        }
        if "`resolved'" == "" {
            _dw_warn FILE_NOT_FOUND, fn(dw_use) rc(601) path(`"`fullpath'"') ///
                message("File not found at literal path or under any configured canonical root: `fullpath'.") ///
                fix("confirm the file was produced by the upstream pipeline, or that team*Canonical globals are set to the right roots.")
        }
    }
    return local path `"`resolved'"'
    return local resolution "`resolution'"
end
