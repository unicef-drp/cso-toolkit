*! test_dw_map_drive.do -- smoke test for dw_map_drive (Windows-only).
* Uses dryrun so nothing is actually mapped. Documented local gate (the
* toolkit has no Stata CI). Run from the repository root:
*     do stata/tests/test_dw_map_drive.do

version 15
clear all
run "stata/src/dw_load_config.ado"
run "stata/src/dw_map_drive.ado"
adopath ++ "`c(pwd)'/stata/src/"

* SMOKE-01. explicit letter + unc, dryrun -> no config needed. force keeps the test
*    machine-independent (dryrun never executes, so nothing is mapped).
dw_map_drive, letter(Y:) unc(\\host\share) dryrun force
assert "`r(status)'"=="dryrun"
assert "`r(letter)'"=="Y:"
assert `"`r(unc)'"'=="\\host\share"

* DET-01. config-driven dryrun: picks up dwZDrive + dwZDriveUNC via dw_load_config
tempfile cfg
tempname fh
file open `fh' using "`cfg'", write text replace
file write `fh' "dw_mode: reviewer"              _n
file write `fh' `"dwZDrive: "Z:/""'              _n
file write `fh' `"dwZDriveUNC: '\\srv\dwshare'"' _n
file close `fh'
global dwZDrive ""
global dwZDriveUNC ""
dw_map_drive, config("`cfg'") dryrun force
assert "`r(status)'"=="dryrun"
assert "`r(letter)'"=="Z:"
assert `"`r(unc)'"'=="\\srv\dwshare"

* ERR-01. no share configured -> envelope-shaped error 198
tempfile cfg2
file open `fh' using "`cfg2'", write text replace
file write `fh' "dw_mode: reviewer" _n
file write `fh' `"dwZDrive: "Z:/""' _n
file close `fh'
global dwZDrive ""
global dwZDriveUNC ""
cap dw_map_drive, config("`cfg2'") dryrun
assert _rc==198

* DET-02. the drive check finds a local disk, and no drive behind a letter that has none (#617)
if "`c(os)'" == "Windows" {
    _dw_drive_available "C:"
    assert r(available) == 1
    local free ""
    foreach l in Q R T U V W X Y P O N M {
        mata: st_local("there", strofreal(direxists("`l':/")))
        if "`there'" == "0" & "`free'" == "" local free "`l':"
    }
    if "`free'" != "" {
        _dw_drive_available "`free'"
        assert r(available) == 0
        * ERR-02. a share that is not there: the failure is a warning with a code (#602)
        dw_map_drive, letter("`free'") unc(\\127.0.0.1\cso_no_such_share)
        assert "`r(status)'" == "failed" & "`r(warning_codes)'" == "DRIVE_NOT_MAPPED"
    }
}

* EDGE-01. a drive that does not answer counts as not there once the time limit has passed (#617)
*    A command that takes 20 seconds, added to the letter, stands for the share.
if "`c(os)'" == "Windows" {
    timer clear 1
    timer on 1
    _dw_drive_available "C: >nul & ping -n 21 127.0.0.1" 1
    timer off 1
    assert r(available) == 0
    quietly timer list 1
    assert r(t1) < 10
}

display as result "PASS: dw_map_drive dryrun + config read + no-share error OK."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
