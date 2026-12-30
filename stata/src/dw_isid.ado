*! version 1.1 22DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! v1.1: the header's note on -isid, missok- corrected; dw_save and
*!       dw_compare now check their keys with dw_isid (#512); the message
*!       names the key without a leading space, "on key (id)", as R does
*! Author: João Pedro Azevedo

* dw_isid -- stop unless the keys identify every observation.
*
*   dw_isid <keys> [, where(<label>)]
*
* Stata's dw_isid() (r/R/dw_io.R, python/src/dw_io.py). It differs from
* Stata's own -isid- as R and Python do:
*   - one observation with a missing key is accepted; two with the same
*     missing key are duplicates (-isid- refuses any missing value unless
*     -missok-; with -missok- it gave the same result as dw_isid in a
*     Stata 17 run, #512);
*   - a key that is not a variable stops with the envelope, as do the
*     duplicates, with up to five of them listed;
*   - empty data passes.
* The keys may be abbreviated, as in any varlist. The sort order is kept.
* where() labels the message, e.g. with the file about to be written.
*
* Returns r(n_dup), the number of observations in duplicate groups (0).

cap program drop dw_isid
program define   dw_isid, rclass sortpreserve
    syntax anything(name=keys) [, WHERE(string)]
    if `"`where'"' == "" local where "<unknown>"
    local bad ""
    local vars ""
    foreach k of local keys {
        capture unab u : `k'
        if _rc local bad `"`bad' `k'"'
        else local vars `"`vars' `u'"'
    }
    local vars : list retokenize vars
    if `"`bad'"' != "" {
        quietly describe, varlist
        local present `"`r(varlist)'"'
        if wordcount(`"`present'"') > 10 {
            local first ""
            forvalues i = 1/10 {
                local first `"`first' `: word `i' of `present''"'
            }
            local present `"`first'..."'
        }
        noi di as error `"{phang}[cso_toolkit.dw_isid] (`where') keys not in data:`bad'.{p_end}"'
        noi di as error `"{phang}  The data's variables are: `present'{p_end}"'
        noi di as error "{phang}  Fix: check the spelling and case of the key variables, or drop the ones that do not exist.{p_end}"
        error 111
    }
    local n_dup 0
    if _N > 0 {
        tempvar g
        quietly bysort `vars': gen long `g' = _N
        quietly count if `g' > 1
        local n_dup = r(N)
        if `n_dup' > 0 {
            local fix "drop the duplicates (-duplicates drop `vars', force-, after checking them) or add the variable that tells them apart to the keys."
            _dw_warn KEYS_NOT_UNIQUE, fn(dw_isid) keeponly fix("`fix'") ///
                message(`"(`where') `n_dup' duplicate observation(s) on key (`vars')."')
            noi di as error `"{phang}[cso_toolkit.dw_isid] KEYS_NOT_UNIQUE: (`where') `n_dup' duplicate observation(s) on key (`vars').{p_end}"'
            noi di as error "{phang}  First duplicates:{p_end}"
            tempvar c
            quietly gen long `c' = sum(`g' > 1)
            noi list `vars' if `g' > 1 & `c' <= 5, noobs abbreviate(16) clean
            noi di as error "{phang}  Fix: `fix'{p_end}"
            error 459
        }
    }
    if ("$dw_verbose" != "0" | "$dw_debug" == "1") noi di as txt "{pstd}dw_isid: OK -- unique on [`=strtrim("`vars'")'] (`=_N' observations){p_end}"
    return scalar n_dup = `n_dup'
end
