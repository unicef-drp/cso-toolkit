*! version 1.1 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_merge -- a left join that checks the keys' cardinality.
*
*   dw_merge {m:1|1:1|1:m|m:m} <keys> using "<file>"
*
* Stata's dw_merge() (r/R/dw_io.R, python/src/dw_io.py), which differs from
* Stata's -merge- as R and Python do:
*   - every observation in memory is kept, in its order, and joined to every
*     using observation with the same keys (a left join: using
*     observations that match nothing are dropped, and m:m is the full
*     pairing, as -joinby- gives, not -merge m:m-'s by-order pairing);
*   - when a side's duplicates contradict the declared cardinality (the
*     side marked 1 has duplicates, or the side marked m has none), it
*     warns and still joins; -merge- stops;
*   - no _merge variable is left behind.
* The using file is read with dw_use (any format it reads) unless it is a
* .dta. A variable in both files that is not a key comes back twice, as
* <name>_x (the data in memory) and <name>_y (the using file), as in R and
* Python; until v0.21.0 only the value in memory was kept (#614).
*
* Returns r(warnings) ("left", "right", both or empty), r(how), r(N).

cap program drop dw_merge
program define   dw_merge, rclass
    local n_before = 0$DW_WARN_N
    syntax anything(name=spec) using/
    gettoken how keys : spec
    if !inlist(`"`how'"', "m:1", "1:1", "1:m", "m:m") {
        noi di as error `"{phang}[cso_toolkit.dw_merge] Unknown cardinality "`how'".{p_end}"'
        noi di as error "{phang}  Fix: dw_merge m:1|1:1|1:m|m:m <keys> using <file>.{p_end}"
        error 198
    }
    if `"`keys'"' == "" {
        noi di as error "{phang}[cso_toolkit.dw_merge] No key variables given.{p_end}"
        noi di as error "{phang}  Fix: dw_merge `how' <keys> using <file>.{p_end}"
        error 198
    }
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    capture unab by : `keys'
    if _rc {
        noi di as error `"{phang}[cso_toolkit.dw_merge] Key variables not in the data in memory: `keys'.{p_end}"'
        noi di as error "{phang}  Fix: check the spelling of the keys.{p_end}"
        error 111
    }
    * Each side's order first (the duplicate check sorts), then: is a side
    * duplicated on the keys?
    tempvar g order rorder mrg
    quietly describe, varlist
    local leftvars `"`r(varlist)'"'
    quietly gen long `order' = _n
    quietly bysort `by': gen long `g' = _N
    quietly count if `g' > 1
    local left_dup = r(N) > 0
    drop `g'
    sort `order'

    * Read the using file into a temporary .dta.
    tempfile right
    preserve
    local ulc = lower(`"`using'"')
    if substr(`"`ulc'"', -4, 4) == ".dta" {
        quietly use `"`using'"', clear
        _dw_run_list input `"`using'"'
    }
    else quietly dw_use, filename(`"`using'"')
    capture unab rby : `by'
    if _rc | `"`rby'"' != `"`by'"' {
        noi di as error `"{phang}[cso_toolkit.dw_merge] Key variables not all in `using': `by'.{p_end}"'
        noi di as error "{phang}  Fix: check the keys, or rename them in one of the files to match.{p_end}"
        error 111
    }
    * The variables in both files that are not keys: _x and _y.
    quietly describe, varlist
    local rightvars "`r(varlist)'"
    local both : list leftvars & rightvars
    local both : list both - by
    local taken : list leftvars | rightvars
    foreach v of local both {
        foreach s in x y {
            local new "`v'_`s'"
            local clash : list new in taken
            if ustrlen("`new'") > 32 | `clash' {
                noi di as error "{phang}[cso_toolkit.dw_merge] The variable `v' is in both files, and it cannot become `new'.{p_end}"
                noi di as error "{phang}  Why: `=cond(`clash', "a variable `new' is already there", "a name holds at most 32 characters")'.{p_end}"
                noi di as error "{phang}  Fix: rename or drop `v' in one of the files first.{p_end}"
                error 110
            }
        }
        rename `v' `v'_y
    }
    quietly gen long `rorder' = _n
    quietly bysort `by': gen long `g' = _N
    quietly count if `g' > 1
    local right_dup = r(N) > 0
    drop `g'
    quietly save `"`right'"'
    restore
    foreach v of local both {
        rename `v' `v'_x
        local leftvars : subinstr local leftvars "`v'" "`v'_x", word
    }

    local warnings ""
    local x_exp = inlist("`how'", "m:1", "m:m")
    local y_exp = inlist("`how'", "1:m", "m:m")
    if `left_dup' != `x_exp' {
        local warnings "left"
        _dw_warn MERGE_HOW_DIFFERS, fn(dw_merge) ///
            message("left-side duplicates on (`by') do not match how='`how'': the left side has `=cond(`left_dup', "repeated", "no repeated")' keys.") ///
            why("`=cond(`left_dup', "a key that is repeated where one row is expected multiplies the rows of the result.", "the merge is not of the kind that how() names; the result is right, the description is not.")'") ///
            fix("check that by() names every key variable; or pass the how() that describes the data.")
    }
    if `right_dup' != `y_exp' {
        local warnings = strtrim("`warnings' right")
        _dw_warn MERGE_HOW_DIFFERS, fn(dw_merge) ///
            message("right-side duplicates on (`by') do not match how='`how'': the right side has `=cond(`right_dup', "repeated", "no repeated")' keys.") ///
            why("`=cond(`right_dup', "a key that is repeated where one row is expected multiplies the rows of the result.", "the merge is not of the kind that how() names; the result is right, the description is not.")'") ///
            fix("check that by() names every key variable; or pass the how() that describes the data.")
    }
    if `verbose' noi di as txt "{pstd}dw_merge: merge `how' on [`by']{p_end}"
    capture noisily joinby `by' using `"`right'"', unmatched(master) _merge(`mrg')
    if _rc {
        local rc = _rc
        noi di as error "{phang}[cso_toolkit.dw_merge] The join failed (Stata error `rc').{p_end}"
        noi di as error "{phang}  Why: most often a key is a string in one file and numeric in the other.{p_end}"
        noi di as error "{phang}  Fix: make each key the same type in both files (-destring- or -tostring-).{p_end}"
        error `rc'
    }
    sort `order' `rorder'
    drop `order' `rorder' `mrg'
    order `leftvars'
    if `verbose' noi di as txt "{pstd}dw_merge: result `=_N' x `=c(k)'{p_end}"
    return local warnings "`warnings'"
    return local how "`how'"
    return scalar N = _N
    quietly dw_warnings, from(`n_before')
    return add
end
