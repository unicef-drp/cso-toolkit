*! version 1.0 12JUL2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo
*!
*! dw_map_drive -- map the configured network drive (default Z:) from the
*! user config. Reads the mount letter (dwZDrive) and share (dwZDriveUNC) via
*! dw_load_config, then maps the drive with `net use` when it is not already
*! available. Windows-only. Safe by default: never touches an existing mapping
*! unless -force- is given. The toolkit counterpart of datalib's mapzdrive,
*! kept under the dw_* prefix (onboarding is shared across the CSO estate).
*!
*! Examples:
*!   dw_map_drive                                 // read config, map Z: if not present
*!   dw_map_drive, dryrun                         // show the net use command, no change
*!   dw_map_drive, discover                       // print the UNC of the current Z: map
*!   dw_map_drive, letter(Y:) unc(\\host\share)   // explicit, no config needed

capture program drop dw_map_drive
program define dw_map_drive, rclass
    version 15
    local n_before = 0$DW_WARN_N
    syntax [, LETTER(string) UNC(string) CONFIG(string) ///
              PERSISTENT(string) FORCE DRYrun DISCover]

    if ("`c(os)'"!="Windows") {
        di as error `"{p}[cso_toolkit.dw_map_drive] Maps a Windows network drive; this session is `c(os)'.{p_end}"'
        error 198
    }

    * ---- discover: report an existing letter's remote, then exit ----------
    if ("`discover'"!="") {
        if (`"`letter'"'=="") local letter "Z:"
        local letter = upper(substr(`"`letter'"',1,1)) + ":"
        _dw_mzremote "`letter'"
        if (`"`r(remote)'"'=="") di as txt "No mapping found on `letter'."
        else {
            di as result "`letter' is mapped to: `r(remote)'"
            di as txt    `"  -> add to user_config.yml:  dwZDriveUNC: '`r(remote)''"'
        }
        return local letter "`letter'"
        return local unc    `"`r(remote)'"'
        exit
    }

    * ---- resolve letter + unc (explicit options override the config) ------
    if (`"`letter'"'=="" | `"`unc'"'=="") {
        * dw_load_config sets ${dwZDrive}/${dwZDriveUNC} as it parses, before its
        * dw_mode check -- so `capture` lets drive mapping work without a mode.
        capture dw_load_config, filepath(`"`config'"')
        if (`"`letter'"'=="") local letter "${dwZDrive}"
        if (`"`unc'"'=="")    local unc    "${dwZDriveUNC}"
    }
    if (`"`letter'"'=="") local letter "Z:"
    local letter = upper(substr(`"`letter'"',1,1)) + ":"     // normalise to "X:"

    if (`"`unc'"'=="") {
        di as error `"{p}[cso_toolkit.dw_map_drive] No share to map.{p_end}"'
        di as error `"{p}  Fix: set 'dwZDriveUNC' in your user_config.yml, or pass unc(). If `letter' is already mapped, run  {bf:dw_map_drive, discover}  to read its UNC.{p_end}"'
        error 198
    }
    if (`"`persistent'"'=="") local persistent "yes"

    * ---- current state ----------------------------------------------------
    _dw_drive_available "`letter'"
    local avail = r(available)
    _dw_mzremote "`letter'"
    local current `"`r(remote)'"'

    if ("`avail'"=="1") {
        if (`"`current'"'==`"`unc'"' | `"`current'"'=="") {
            di as result `"`letter' already mapped — nothing to do."'
            return local status "already-mapped"
            return local letter "`letter'"
            return local unc `"`unc'"'
            exit
        }
        else if ("`force'"=="") {
            di as error `"{p}[cso_toolkit.dw_map_drive] `letter' is mapped to a different share (`current'). Re-run with -force- to remap it to `unc'.{p_end}"'
            error 198
        }
    }

    * ---- build + (optionally) run ----------------------------------------
    local delcmd `"net use `letter' /delete /y"'
    local mapcmd `"net use `letter' "`unc'" /persistent:`persistent'"'

    if ("`dryrun'"!="") {
        if ("`avail'"=="1" & "`force'"!="") di as txt `"[dryrun] `delcmd'"'
        di as txt `"[dryrun] `mapcmd'"'
        return local status "dryrun"
        return local letter "`letter'"
        return local unc `"`unc'"'
        exit
    }

    tempfile out
    if ("`avail'"=="1" & "`force'"!="") qui shell `delcmd' > "`out'" 2>&1
    qui shell `mapcmd' > "`out'" 2>&1

    * A share just mapped over a slow connection gets longer to answer
    _dw_drive_available "`letter'" 15
    local ok = r(available)
    if ("`ok'"=="1") {
        di as result `"Mapped `letter' -> `unc' (persistent: `persistent')."'
        return local status "mapped"
    }
    else {
        di as text "net use said:"
        type "`out'"
        _dw_warn DRIVE_NOT_MAPPED, fn(dw_map_drive) ///
            message(`"Failed to map `letter' -> `unc'. What net use said is above."') ///
            why("Windows could not reach the share, or was refused.") ///
            fix("check the share name and that you are on the network (VPN), then run again.")
        return local status "failed"
    }
    quietly dw_warnings, from(`n_before')
    return add
    return local letter "`letter'"
    return local unc `"`unc'"'
end

* Whether a drive letter has a drive behind it, answered within a time limit
* (seconds; 3 unless given). direxists() on a letter that is mapped to a share
* that cannot be reached (Z: off the VPN) can wait for the whole network
* timeout, so the letter is asked with `vol` in a process that Stata does not
* wait for (#617). No answer in time counts as no drive.
capture program drop _dw_drive_available
program define _dw_drive_available, rclass
    version 15
    args letter seconds
    if ("`seconds'"=="") local seconds 3
    tempfile answer
    winexec cmd /c "(vol `letter' >nul 2>&1 && (echo yes)>"`answer'" || (echo no)>"`answer'")"
    local said ""
    tempname fh
    forvalues i = 1/`=10*`seconds'' {
        capture file open `fh' using "`answer'", read text
        if (_rc==0) {
            capture file read `fh' said
            capture file close `fh'
        }
        local said = trim("`said'")
        if ("`said'"!="") continue, break
        sleep 100
    }
    return scalar available = ("`said'"=="yes")
end

capture program drop _dw_mzremote
program define _dw_mzremote, rclass
    version 15
    args letter
    tempfile out
    qui shell net use "`letter'" > "`out'" 2>&1
    tempname fh
    file open `fh' using "`out'", read text
    local remote ""
    file read `fh' line
    while (r(eof)==0) {
        local raw = subinstr(`"`macval(line)'"', char(13), "", .)
        local p = strpos(`"`macval(raw)'"', "Remote name")
        if (`p'>0) {
            local st = `p' + strlen("Remote name")
            local remote = trim(substr(`"`macval(raw)'"', `st', strlen(`"`macval(raw)'"')))
        }
        file read `fh' line
    }
    file close `fh'
    return local remote `"`macval(remote)'"'
end
