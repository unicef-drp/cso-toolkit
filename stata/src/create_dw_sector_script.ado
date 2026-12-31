*! version 1.0 14DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* create_dw_sector_script -- dw_create_sector_script with DW-Production's
* conventions.
*
*   create_dw_sector_script "<sector name>" <code> [, projectroot(<folder>) overwrite]
*
* Stata's create_dw_sector_script() (r/R/create_sector_script.R,
* python/src/create_sector_script.py): the do-file lands at
* <projectroot>/01_dw_prep/012_codes/<code>/00_run_<code>.do, its input is
* $projectFolder/01_dw_prep/011_rawdata/<code> and its output
* $projectFolder/01_dw_prep/013_wrkdata/<code>. See help create_dw_sector_script.

cap program drop create_dw_sector_script
program define create_dw_sector_script, rclass
    version 16
    syntax [anything(name=args)] [, PROJECTroot(string) OVERwrite]

    if `"`projectroot'"' == "" local projectroot "."
    local projectroot = subinstr(`"`projectroot'"', "\", "/", .)
    local __verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    if `__verbose' {
        gettoken __name __rest : args
        gettoken __code : __rest
        di as txt `"[cso_toolkit.create_dw_sector_script] scaffolding DW-Production sector '`__code'' under `projectroot'"'
    }
    if "$dw_debug" == "1" {
        di as txt `"[cso_toolkit.create_dw_sector_script:debug] base_dir=`projectroot'/01_dw_prep/012_codes"'
    }
    dw_create_sector_script `args', basedir(`"`projectroot'/01_dw_prep/012_codes"') ///
        profilename(projectFolder) profilefile(profile_DW-Production.do) ///
        inputsubpath(01_dw_prep 011_rawdata) outputsubpath(01_dw_prep 013_wrkdata) `overwrite'
    return add
end
