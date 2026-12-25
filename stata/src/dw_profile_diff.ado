*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_profile_diff -- profile where a dw_compare mismatch comes from.
*
* Stata sibling of R's dw_profile_diff() (r/R/dw_io.R) and Python's
* (python/src/dw_io.py), lifted from DW-Production's .dw_diff_profile()
* (#111). R and Python profile the frames dw_compare() returned; Stata's
* dw_compare returns no frames, so this command takes the same files and
* options as dw_compare and runs it with -diagnose-. It returns the profile
* (r(diag_*)) with dw_compare's counts.
*
* Mode contract: read-only; behaves identically in producer and reviewer
* sessions.
*
* Parity case: conformance/cases/compare_diagnose.json.

cap program drop dw_profile_diff
program define   dw_profile_diff, rclass
    version 16
    syntax , CURrent(string) REFerence(string) IDvars(string) ///
        [ VALuevars(string) TOL(real 1e-8) NUMericvars(string) TOP(integer 5) ///
          REPort(string) LABel(string) ]
    local opts current(`"`current'"') reference(`"`reference'"') idvars(`idvars') tol(`tol') top(`top')
    if "`valuevars'" != "" local opts `"`opts' valuevars(`valuevars')"'
    if "`numericvars'" != "" local opts `"`opts' numericvars(`numericvars')"'
    if `"`report'"' != "" local opts `"`opts' report(`"`report'"')"'
    if "`label'" == "" local label "dw_profile_diff"
    dw_compare, `opts' label(`label') diagnose
    return add
end
