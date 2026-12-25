*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_verbosity -- set the session's verbose and debug switches.
*
*   dw_verbosity [, verbose|noverbose debug|nodebug]
*
* Stata's dw_verbosity() (r/R/dw_io.R, python/src/dw_io.py). The switches
* are the globals $dw_verbose and $dw_debug ("1" or "0"); a switch not
* given is left as it was. Unset, verbose is on and debug off. The command
* returns the effective settings, where debug implies verbose: after
* -dw_verbosity, noverbose debug-, $dw_verbose is "0" but r(verbose) is 1.
*
* dw_save, dw_use and the other dw_* commands print their progress lines
* only when verbose is on. Errors and warnings always print.

cap program drop dw_verbosity
program define   dw_verbosity, rclass
    * Two passes: declared side by side, Stata takes -noverbose- as turning
    * -verbose- off and sets no macro, so "off" could not be told from
    * "not given". The first pass sees the no- forms, the second the others.
    local zero `"`0'"'
    syntax [, noVERbose noDEBug]
    local v_off = ("`verbose'" == "noverbose")
    local d_off = ("`debug'" == "nodebug")
    local 0 `"`zero'"'
    syntax [, VERbose DEBug]
    local v_on = ("`verbose'" == "verbose")
    local d_on = ("`debug'" == "debug")
    if (`v_on' & `v_off') | (`d_on' & `d_off') {
        noi di as error "{phang}[cso_toolkit.dw_verbosity] A switch was both turned on and off.{p_end}"
        noi di as error "{phang}  Fix: pass verbose or noverbose, and debug or nodebug, not both of a pair.{p_end}"
        error 198
    }
    if `v_on' global dw_verbose "1"
    if `v_off' global dw_verbose "0"
    if `d_on' global dw_debug "1"
    if `d_off' global dw_debug "0"
    local d = ("$dw_debug" == "1")
    local v = ("$dw_verbose" != "0" | `d')
    if `v' noi di as txt "{pstd}dw_verbosity: verbose=`v' | debug=`d'{p_end}"
    return scalar verbose = `v'
    return scalar debug = `d'
end
