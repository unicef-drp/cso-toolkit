*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* Internal (E2): dw_check_deposit, dw_fetch_inputs.
*
* The deposit folders: <teamsroot>/<reldir> and <zroot>/<reldir>, empty when
* the root is not set or does not exist. teamsroot() defaults to
* $teamsFolderCanonical; zroot() to $dwZDrive when $dw_z_available is set.
cap program drop _dw_deposit_dirs
program define _dw_deposit_dirs, rclass
    syntax , RELdir(string) [ TEAMSroot(string) Zroot(string) ]
    if `"`teamsroot'"' == "" local teamsroot `"$teamsFolderCanonical"'
    if `"`zroot'"' == "" {
        local za = lower("$dw_z_available")
        if inlist("`za'", "1", "true") local zroot `"$dwZDrive"'
    }
    local rd = subinstr(`"`reldir'"', "\", "/", .)
    foreach side in teams z {
        local r `"``side'root'"'
        local out ""
        if `"`r'"' != "" {
            mata: st_local("ok", strofreal(direxists(st_local("r"))))
            if `ok' {
                local r = subinstr(`"`r'"', "\", "/", .)
                while length(`"`r'"') > 1 & substr(`"`r'"', -1, 1) == "/" {
                    local r = substr(`"`r'"', 1, length(`"`r'"') - 1)
                }
                local out `"`r'/`rd'"'
            }
        }
        return local `side' `"`out'"'
    }
end
