*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_check_deposit -- check that local input files are deposited on Teams or Z:.
*
* Stata sibling of R's dw_check_deposit() (r/R/dw_deposit.R) and Python's
* (python/src/dw_deposit.py). For every file, which must lie under
* localroot(), looks for the file at the same relative path in the canonical
* deposit, <teamsroot>/<reldir> and <zroot>/<reldir>, and compares the two
* by size and SHA-256. A file passes when an identical copy exists on Teams
* or on Z:, and no copy that exists differs. Z: being unmounted is not a
* failure when Teams holds an identical copy.
*
* Mode contract: only reads the deposit; behaves identically in producer
* and reviewer sessions. Progress lines follow dw_verbosity.
*
* Parity case: conformance/cases/deposit_fetch_inputs.json (through
* dw_fetch_inputs).

cap program drop dw_check_deposit
program define   dw_check_deposit, rclass
    version 16
    syntax anything(name=paths id="paths") , LOCALroot(string) RELdir(string) ///
        [ TEAMSroot(string) Zroot(string) NOSTOP FRAME(name) ]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")

    _dw_deposit_dirs, reldir(`"`reldir'"') teamsroot(`"`teamsroot'"') zroot(`"`zroot'"')
    local tdir `"`r(teams)'"'
    local zdir `"`r(z)'"'
    if `debug' noi di as txt `"{pstd}dw_check_deposit: teams=`tdir' | z=`zdir'{p_end}"'
    if `"`tdir'"' == "" & `"`zdir'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_check_deposit] Cannot verify the inputs: neither the Teams deposit nor Z: is available.{p_end}"
        noi di as error "{phang}  The check needs \$teamsFolderCanonical (Teams) or \$dwZDrive with \$dw_z_available set (Z:).{p_end}"
        noi di as error "{phang}  Fix: run the consumer profile (it sets those globals), make sure the Teams folder is synced, or connect to Z: (VPN); then rerun.{p_end}"
        error 601
    }

    * Each path relative to localroot().
    local root = subinstr(`"`localroot'"', "\", "/", .)
    while length(`"`root'"') > 1 & substr(`"`root'"', -1, 1) == "/" {
        local root = substr(`"`root'"', 1, length(`"`root'"') - 1)
    }
    local win = c(os) == "Windows"
    local lroot = cond(`win', lower(`"`root'/"'), `"`root'/"')
    local outside ""
    local n_out 0
    local n 0
    foreach p of local paths {
        local pn = subinstr(`"`p'"', "\", "/", .)
        local pc = cond(`win', lower(`"`pn'"'), `"`pn'"')
        if substr(`"`pc'"', 1, length(`"`lroot'"')) != `"`lroot'"' {
            local ++n_out
            local outside `"`outside' `p'"'
            continue
        }
        local ++n
        local path`n' `"`pn'"'
        local rel`n' = substr(`"`pn'"', length(`"`lroot'"') + 1, .)
    }
    if `n_out' {
        noi di as error `"{phang}[cso_toolkit.dw_check_deposit] `n_out' path(s) are not under localroot() (`root'), so their deposit location is undefined:`outside'{p_end}"'
        noi di as error "{phang}  Fix: pass the files that live under localroot(), or set localroot() to the folder that mirrors reldir().{p_end}"
        error 198
    }

    local files ""
    local shas ""
    local teams ""
    local zs ""
    local oks ""
    local n_ok 0
    local n_missing 0
    local n_differs 0
    forvalues i = 1/`n' {
        quietly _dw_files size `"`path`i''"'
        local size = r(size)
        quietly _dw_sha256 using `"`path`i''"'
        local sha "`r(sha256)'"
        if "`sha'" == "" {
            noi di as error `"{phang}[cso_toolkit.dw_check_deposit] Could not hash `path`i''.{p_end}"'
            noi di as error "{phang}  Fix: check that the file exists and is not held by another program (antivirus, a sync client); then rerun.{p_end}"
            error 601
        }
        foreach side in teams z {
            local dir = cond("`side'" == "teams", `"`tdir'"', `"`zdir'"')
            if `"`dir'"' == "" local st_`side' "no access"
            else {
                _dw_deposit_compare `"`dir'/`rel`i''"' `"`path`i''"' `size' `sha'
                local st_`side' "`r(status)'"
            }
        }
        local deposited = "`st_teams'" == "match" | "`st_z'" == "match"
        local differs = "`st_teams'" == "differs" | "`st_z'" == "differs"
        local ok = `deposited' & !`differs'
        local n_ok = `n_ok' + `ok'
        if !`ok' & !`differs' local ++n_missing
        if `differs' local ++n_differs
        local f `"`rel`i''"'
        if strpos(`"`f'"', " ") local f `""`f'""'
        local files `"`files' `f'"'
        local shas "`shas' `sha'"
        local teams `"`teams' "`st_teams'""'
        local zs `"`zs' "`st_z'""'
        local oks "`oks' `ok'"
        local line`i' `"`rel`i''  teams: `st_teams'  z: `st_z'"'
    }

    if "`frame'" != "" {
        capture frame drop `frame'
        frame create `frame' strL file str64 sha256 str9 teams str9 z byte ok
        forvalues i = 1/`n' {
            local t : word `i' of `teams'
            local zz : word `i' of `zs'
            local o : word `i' of `oks'
            local h : word `i' of `shas'
            frame post `frame' (`"`rel`i''"') ("`h'") ("`t'") ("`zz'") (`o')
        }
    }

    local wt `"`tdir'"'
    if `"`wt'"' == "" local wt "(not available)"
    local wz `"`zdir'"'
    if `"`wz'"' == "" local wz "(not available)"
    local where `"Teams: `wt'  Z: `wz'"'
    if `n_ok' < `n' & "`nostop'" == "" {
        noi di as error "{phang}[cso_toolkit.dw_check_deposit] Deposit check failed for `=`n' - `n_ok'' of `n' input file(s).{p_end}"
        forvalues i = 1/`n' {
            noi di as error `"{phang2}`line`i''{p_end}"'
        }
        noi di as error `"{phang}  Deposit folders checked: `where'{p_end}"'
        noi di as error "{phang}  Each local input needs an identical copy (same SHA-256) on Teams or Z:, at the same relative path.{p_end}"
        if `n_missing' noi di as error "{phang}  Fix (missing): copy the file to the Teams deposit folder above (same relative path) and let OneDrive sync.{p_end}"
        if `n_differs' noi di as error "{phang}  Fix (differs): the local file and the deposited copy are not the same; decide which is correct and replace the other.{p_end}"
        error 459
    }
    if `verbose' {
        noi di as txt "{pstd}dw_check_deposit: `n_ok' of `n' input file(s) match a copy in the deposit.{p_end}"
        forvalues i = 1/`n' {
            noi di as txt `"{phang2}`line`i''{p_end}"'
        }
        noi di as txt `"{pstd}`where'{p_end}"'
    }

    foreach l in files shas teams zs oks {
        local `l' : list retokenize `l'
    }
    return scalar n = `n'
    return scalar n_ok = `n_ok'
    return local files `"`files'"'
    return local sha256 "`shas'"
    return local teams `"`teams'"'
    return local z `"`zs'"'
    return local ok "`oks'"
end
