*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_fetch_inputs -- fetch pipeline inputs from the canonical deposit and verify them.
*
* Stata sibling of R's dw_fetch_inputs() (r/R/dw_deposit.R) and Python's
* (python/src/dw_deposit.py). Some pipelines keep their raw inputs out of
* Git, in a local, gitignored folder; reproducibility then rests on the copy
* deposited in the canonical store, <teamsroot>/<reldir> on Teams and
* <zroot>/<reldir> on Z:. dw_fetch_inputs
*   1. lists the input files (matching pattern(), on the file name) locally,
*      on Teams and on Z:;
*   2. stops when Teams and Z: hold different versions of a file;
*   3. copies every input that is only in the deposit into localroot()
*      (from Z: when it has it, else Teams), checking the copy's SHA-256;
*      with -nocopy- reads it in place instead;
*   4. puts a .gitkeep in localroot() and in each of its subfolders;
*   5. checks every local input against the deposit (dw_check_deposit).
* The manifest (file, path, sha256, origin, teams, z) comes back in r() and,
* with frame(), as a frame; r(inputs) is the file/SHA-256 pairs that
* dw_save's inputs() records in the output's sidecar.
*
* Mode contract: only reads the deposit and writes under localroot(); it
* behaves identically in producer and reviewer sessions. Progress lines
* follow dw_verbosity.
*
* Parity case: conformance/cases/deposit_fetch_inputs.json.

cap program drop dw_fetch_inputs
program define   dw_fetch_inputs, rclass
    version 16
    syntax , LOCALroot(string) RELdir(string) ///
        [ PATtern(string asis) NOCOPY NOGITKEEP TEAMSroot(string) Zroot(string) FRAME(name) ]
    local pattern `pattern'
    if "`nocopy'" == "" _dw_mode, fn(dw_fetch_inputs) notpublisher("copies no inputs")
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    local root = subinstr(`"`localroot'"', "\", "/", .)
    while length(`"`root'"') > 1 & substr(`"`root'"', -1, 1) == "/" {
        local root = substr(`"`root'"', 1, length(`"`root'"') - 1)
    }

    _dw_deposit_dirs, reldir(`"`reldir'"') teamsroot(`"`teamsroot'"') zroot(`"`zroot'"')
    local tdir `"`r(teams)'"'
    local zdir `"`r(z)'"'
    if `debug' noi di as txt `"{pstd}dw_fetch_inputs: local=`root' | teams=`tdir' | z=`zdir' | copy=`=("`nocopy'" == "")'{p_end}"'
    local wt `"`tdir'"'
    if `"`wt'"' == "" local wt "(not available)"
    local wz `"`zdir'"'
    if `"`wz'"' == "" local wz "(not available)"

    foreach s in local teams z {
        local dir = cond("`s'" == "local", `"`root'"', cond("`s'" == "teams", `"`tdir'"', `"`zdir'"'))
        local `s'_rel ""
        if `"`dir'"' != "" {
            quietly _dw_files list `"`dir'"', pattern(`"`pattern'"')
            local `s'_rel ""
            local found `"`r(files)'"'
            foreach f of local found {
                * The earlier copies of a frozen fetch (dw_api_fetch, overwrite)
                * are never inputs.
                if strpos(`"/`f'"', "/_superseded/") continue
                * Nor is a record that a read left beside an input.
                if substr(`"`f'"', -16, .) == ".provenance.json" {
                    capture quietly _dw_json using `"`dir'/`f'"'
                    if "`r(top)'" == "read" continue
                }
                if strpos(`"`f'"', " ") local `s'_rel `"``s'_rel' "`f'""'
                else local `s'_rel `"``s'_rel' `f'"'
            }
        }
    }
    if `"`local_rel'`teams_rel'`z_rel'"' == "" {
        local m ""
        if `"`pattern'"' != "" local m `" matching '`pattern''"'
        local fix "deposit the input files in the Teams folder above (same relative layout as the local folder) and rerun."
        if `"`tdir'`zdir'"' == "" local fix "deposit the input files in the Teams folder (same relative layout as the local folder); the deposit is not reachable either, so also run the consumer profile, sync Teams, or connect to Z:."
        _dw_warn FILE_NOT_FOUND, fn(dw_fetch_inputs) rc(601) ///
            message(`"No input files`m' were found locally or in the deposit."') ///
            d1(`"Local: `root'  Teams: `wt'  Z: `wz'"') fix("`fix'")
    }

    * Teams and Z: must agree wherever both hold a file.
    local both : list teams_rel & z_rel
    foreach f of local both {
        quietly _dw_files size `"`tdir'/`f'"'
        local ts = r(size)
        quietly _dw_sha256 using `"`tdir'/`f'"'
        local th "`r(sha256)'"
        _dw_deposit_compare `"`zdir'/`f'"' `"`tdir'/`f'"' `ts' "`th'"
        if "`r(status)'" != "match" {
            _dw_warn FILE_DIFFERS, fn(dw_fetch_inputs) rc(459) path(`"`tdir'/`f'"') ///
                message(`"Teams and Z: hold different versions of '`f''."') ///
                d1(`"Teams: `tdir'/`f'  Z: `zdir'/`f'"') ///
                d2("The deposit must have one version of each input before any run uses it.") ///
                fix("decide which version is correct, replace the other, and rerun.")
        }
    }

    local dep : list z_rel | teams_rel
    local deposit_only : list dep - local_rel
    local deposit_only : list sort deposit_only
    local copied ""
    local n_in 0
    local n_dep : word count `deposit_only'
    if `n_dep' & "`nocopy'" == "" {
        if `verbose' noi di as txt `"{pstd}dw_fetch_inputs: copying `n_dep' input file(s) from the deposit into `root'{p_end}"'
        foreach f of local deposit_only {
            local inz : list f in z_rel
            local src = cond(`inz', `"`zdir'/`f'"', `"`tdir'/`f'"')
            local mir = cond(`inz', "Z:", "Teams")
            _dw_fetch_copy `"`src'"' `"`root'/`f'"'
            if `verbose' noi di as txt `"{pstd}  copied `f' (from `mir'){p_end}"'
            if strpos(`"`f'"', " ") local copied `"`copied' "`f'""'
            else local copied `"`copied' `f'"'
        }
        local local_rel `"`local_rel' `copied'"'
    }
    else if `n_dep' {
        if `verbose' noi di as txt "{pstd}dw_fetch_inputs: nocopy: reading `n_dep' input file(s) in place from the deposit{p_end}"
        foreach f of local deposit_only {
            local inz : list f in z_rel
            local src = cond(`inz', `"`zdir'/`f'"', `"`tdir'/`f'"')
            local mir = cond(`inz', "Z:", "Teams")
            quietly _dw_files size `"`src'"'
            local size = r(size)
            quietly _dw_sha256 using `"`src'"'
            local sha "`r(sha256)'"
            local ++n_in
            local in_f`n_in' `"`f'"'
            local in_p`n_in' `"`src'"'
            local in_h`n_in' "`sha'"
            local in_o`n_in' "read from `mir'"
            foreach side in teams z {
                local dir = cond("`side'" == "teams", `"`tdir'"', `"`zdir'"')
                if `"`dir'"' == "" local in_`side'`n_in' "no access"
                else {
                    _dw_deposit_compare `"`dir'/`f'"' `"`src'"' `size' `sha'
                    local in_`side'`n_in' "`r(status)'"
                }
            }
        }
    }

    if "`nogitkeep'" == "" {
        local subs ""
        foreach dir in root tdir zdir {
            if `"``dir''"' != "" {
                quietly _dw_files dirs `"``dir''"'
                local subs `"`subs' `r(dirs)'"'
            }
        }
        local subs : list uniq subs
        local nkeep 0
        foreach s in "" `subs' {
            if strpos(`"/`s'/"', "/_superseded/") continue
            local fd = cond(`"`s'"' == "", `"`root'"', `"`root'/`s'"')
            quietly _dw_files mkdir `"`fd'"'
            capture confirm file `"`fd'/.gitkeep"'
            if _rc {
                tempname kh
                file open `kh' using `"`fd'/.gitkeep"', write binary
                file close `kh'
                local ++nkeep
            }
        }
        if `debug' noi di as txt `"{pstd}dw_fetch_inputs: gitkeep: `nkeep' placeholder(s) created under `root'{p_end}"'
    }

    * The manifest: the local inputs (checked against the deposit) and the
    * ones read in place, sorted by file.
    local n 0
    local local_rel : list retokenize local_rel
    if `"`local_rel'"' != "" {
        local lp ""
        foreach f of local local_rel {
            local lp `"`lp' "`root'/`f'""'
        }
        dw_check_deposit `lp', localroot(`"`root'"') reldir(`"`reldir'"') ///
            teamsroot(`"`teamsroot'"') zroot(`"`zroot'"')
        local c_files `"`r(files)'"'
        local c_sha "`r(sha256)'"
        local c_teams `"`r(teams)'"'
        local c_z `"`r(z)'"'
        local i 0
        foreach f of local c_files {
            local ++i
            local ++n
            local m_f`n' `"`f'"'
            local m_p`n' `"`root'/`f'"'
            local m_h`n' : word `i' of `c_sha'
            local m_t`n' : word `i' of `c_teams'
            local m_z`n' : word `i' of `c_z'
            local wascopied : list f in copied
            if `wascopied' {
                local inz : list f in z_rel
                local m_o`n' = cond(`inz', "copied from Z:", "copied from Teams")
            }
            else local m_o`n' "local"
        }
    }
    forvalues j = 1/`n_in' {
        local ++n
        local m_f`n' `"`in_f`j''"'
        local m_p`n' `"`in_p`j''"'
        local m_h`n' "`in_h`j''"
        local m_o`n' "`in_o`j''"
        local m_t`n' "`in_teams`j''"
        local m_z`n' "`in_z`j''"
    }

    * Sort by file name (byte order, as Python's sorted()).
    mata: st_local("order", invtokens(strofreal(order(_dwfi_names(`n'), 1)')))
    local files ""
    local paths ""
    local shas ""
    local origins ""
    local teams ""
    local zs ""
    local inputs ""
    if "`frame'" != "" {
        capture frame drop `frame'
        frame create `frame' strL file strL path str64 sha256 strL origin str9 teams str9 z
    }
    foreach k of local order {
        local f `"`m_f`k''"'
        if strpos(`"`f'"', " ") local f `""`f'""'
        local files `"`files' `f'"'
        local paths `"`paths' "`m_p`k''""'
        local shas "`shas' `m_h`k''"
        local origins `"`origins' "`m_o`k''""'
        local teams `"`teams' "`m_t`k''""'
        local zs `"`zs' "`m_z`k''""'
        local inputs `"`inputs' `f' `m_h`k''"'
        if "`frame'" != "" {
            frame post `frame' (`"`m_f`k''"') (`"`m_p`k''"') ("`m_h`k''") ("`m_o`k''") ("`m_t`k''") ("`m_z`k''")
        }
    }
    foreach l in files paths shas origins teams zs inputs {
        local `l' : list retokenize `l'
    }
    return scalar n = `n'
    return local files `"`files'"'
    return local paths `"`paths'"'
    return local sha256 "`shas'"
    return local origin `"`origins'"'
    return local teams `"`teams'"'
    return local z `"`zs'"'
    return local inputs `"`inputs'"'
end

* Copy a deposit file to its local place and check the copy's SHA-256: to a
* temporary file first, then onto the target, twice at most (as R and
* Python). Stata has no rename, so the checked temporary file is copied onto
* the target, which is checked again.
cap program drop _dw_fetch_copy
program define _dw_fetch_copy
    args src dest
    mata: st_local("dd", pathgetparent(st_local("dest")))
    quietly _dw_files mkdir `"`dd'"'
    local tmp `"`dest'.dw_fetch.tmp"'
    quietly _dw_sha256 using `"`src'"'
    local want "`r(sha256)'"
    local done 0
    forvalues attempt = 1/2 {
        if `done' continue
        capture erase `"`tmp'"'
        capture copy `"`src'"' `"`tmp'"', replace
        if _rc continue
        quietly _dw_sha256 using `"`tmp'"'
        if "`r(sha256)'" != "`want'" | "`want'" == "" continue
        capture copy `"`tmp'"' `"`dest'"', replace
        if _rc continue
        quietly _dw_sha256 using `"`dest'"'
        if "`r(sha256)'" == "`want'" local done 1
    }
    capture erase `"`tmp'"'
    if !`done' {
        mata: st_local("base", pathbasename(st_local("dest")))
        _dw_warn COPY_DAMAGED, fn(dw_fetch_inputs) rc(693) path(`"`dest'"') ///
            message(`"Could not copy '`base'' from the deposit."') ///
            d1(`"Source: `src'  Target: `dest'"') ///
            d2("The copy failed or its SHA-256 did not match the source, twice.") ///
            fix("make sure the source is fully synced (OneDrive) or Z: is reachable, and that the target folder is writable; then rerun.")
    }
end

capture mata: mata drop _dwfi_names()
mata:
/* The manifest's file names m_f1 ... m_fn, from the caller's locals. */
string colvector _dwfi_names(real scalar n)
{
    string colvector v
    real scalar i
    v = J(n, 1, "")
    for (i = 1; i <= n; i++) v[i] = st_local("m_f" + strofreal(i))
    return(v)
}
end
