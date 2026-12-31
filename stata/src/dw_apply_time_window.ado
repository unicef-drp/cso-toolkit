*! version 1.1 26DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_apply_time_window -- keep each country's latest observation if it falls
* in a window of years.
*
*   dw_apply_time_window , startyear(#) endyear(#)
*       [countrycol(<var>) timecol(<var>) by(<vars>) exemptions(<codes>) exclusions(<codes>)]
*
* Stata's dw_apply_time_window() (r/R/aggregate_data_v2.R,
* python/src/aggregate_data.py), on the data in memory:
*   - the countries in exclusions() are dropped first;
*   - within each country, and each combination of the by() variables, the
*     row with the latest year is kept (the first of tied rows, in data
*     order; a missing year ranks last) if that year, rounded down, is
*     within [startyear, endyear], bounds included;
*   - the countries in exemptions() keep their latest row whatever its year.
* Kept rows stay in their original order. countrycol() defaults to
* REF_AREA and timecol() to TIME_PERIOD; the year may be stored as text.
*
* One row is kept per group, so a warning names what is likely to drop rows
* of another series: a group with more than one value of an INDICATOR
* variable that by() does not hold, or a kept group with more than one row
* in its latest year.
*
* Returns r(N) (rows kept), r(N_in) (rows before) and r(warnings)
* ("indicators", "ties", both or empty).

cap program drop dw_apply_time_window
program define   dw_apply_time_window, rclass
    local n_before = 0$DW_WARN_N
    syntax , startyear(real) endyear(real) ///
        [countrycol(string) timecol(string) by(string) exemptions(string asis) exclusions(string asis)]
    if `"`countrycol'"' == "" local countrycol "REF_AREA"
    if `"`timecol'"' == ""    local timecol "TIME_PERIOD"
    local by : list uniq by
    local by : list by - countrycol
    foreach c in countrycol timecol {
        capture confirm variable ``c'', exact
        if _rc {
            quietly describe, varlist
            local present `"`r(varlist)'"'
            noi di as error `"{phang}[cso_toolkit.dw_apply_time_window] Column '``c''' (passed as \``c'\`) not found in data.{p_end}"'
            noi di as error `"{phang}  Data columns: `present'{p_end}"'
            noi di as error "{phang}  Fix: check the spelling and case of the column, or pass its name in `c'().{p_end}"
            error 111
        }
    }
    foreach b of local by {
        capture confirm variable `b', exact
        if _rc {
            quietly describe, varlist
            local present `"`r(varlist)'"'
            noi di as error `"{phang}[cso_toolkit.dw_apply_time_window] Column '`b'' (passed as \`by\`) not found in data.{p_end}"'
            noi di as error `"{phang}  Data columns: `present'{p_end}"'
            noi di as error "{phang}  Fix: check the spelling and case of the column, or pass its name in by().{p_end}"
            error 111
        }
    }
    if `: list timecol in by' {
        noi di as error "{phang}[cso_toolkit.dw_apply_time_window] by() names the time column '`timecol'': the latest row is chosen across years, so the years cannot also be groups.{p_end}"
        noi di as error "{phang}  Fix: leave `timecol' out of by().{p_end}"
        error 198
    }
    local keys `countrycol' `by'
    local n_in = _N
    local v = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local per : subinstr local keys " " "' x '", all
    if `v' noi di as txt "{pstd}dw_apply_time_window: selecting latest obs per '`per'' within [`startyear', `endyear']{p_end}"

    capture confirm string variable `countrycol'
    local cstr = (_rc == 0)
    tempvar order hit t key first top ntop
    quietly gen long `order' = _n
    * The exclusions go first, before any ranking.
    if `"`exclusions'"' != "" {
        quietly gen byte `hit' = 0
        foreach c of local exclusions {
            if `cstr' quietly replace `hit' = 1 if `countrycol' == `"`c'"'
            else      quietly replace `hit' = 1 if `countrycol' == real(`"`c'"')
        }
        quietly drop if `hit'
        drop `hit'
    }
    capture confirm string variable `timecol'
    if _rc == 0 quietly gen double `t' = real(`timecol')
    else        quietly gen double `t' = `timecol'
    * Latest first, ties in data order, a missing year last (R's rank of
    * -year with ties.method "first"), within each group.
    quietly gen double `key' = -`t'
    quietly bysort `keys' (`key' `order'): gen byte `first' = (_n == 1)
    * The rows that share the kept row's year (a missing year matches a
    * missing year): more than one, and data order picked the kept row.
    quietly by `keys': gen double `top' = `t'[1]
    quietly by `keys': egen long `ntop' = total(`t' == `top')
    quietly gen byte `hit' = !missing(`t') & floor(`t') >= `startyear' & floor(`t') <= `endyear'
    if `"`exemptions'"' != "" {
        foreach c of local exemptions {
            if `cstr' quietly replace `hit' = 1 if `countrycol' == `"`c'"'
            else      quietly replace `hit' = 1 if `countrycol' == real(`"`c'"')
        }
    }

    * The warning. The INDICATOR variable, when there is one and by() does
    * not hold it: a group with more than one of its values loses all but
    * one series.
    local warnings ""
    local parts ""
    capture confirm variable INDICATOR, exact
    local hasind = (_rc == 0) & !`: list posof "INDICATOR" in keys'
    if `hasind' {
        tempvar itag nind gtag cum
        quietly bysort `keys' INDICATOR: gen byte `itag' = (_n == 1) & !missing(INDICATOR)
        quietly by `keys': egen long `nind' = total(`itag')
        quietly by `keys': gen byte `gtag' = (_n == 1)
        quietly count if `gtag' & `nind' > 1
        local n_ind = r(N)
        if `n_ind' > 0 {
            sort `order'
            quietly gen long `cum' = sum(`nind' > 1)
            quietly count if `cum' == 0
            _dw_tw_example `keys', row(`=r(N) + 1')
            local warnings "indicators"
            local parts "`n_ind' group(s) hold more than one INDICATOR (for example `r(example)')"
        }
    }
    tempvar tie tcum
    quietly gen byte `tie' = `first' & `hit' & `ntop' > 1
    quietly count if `tie'
    local n_tie = r(N)
    if `n_tie' > 0 {
        sort `order'
        quietly gen long `tcum' = sum(`tie')
        quietly count if `tcum' == 0
        _dw_tw_example `keys', row(`=r(N) + 1')
        local warnings = strtrim("`warnings' ties")
        local tpart "`n_tie' kept group(s) have more than one row in their latest year, and only the first in data order was kept (for example `r(example)')"
        local parts = cond("`parts'" == "", "`tpart'", "`parts'; `tpart'")
    }
    if "`warnings'" != "" {
        local per = cond("`by'" == "", "`countrycol'", "combination of " + subinstr("`keys'", " ", ", ", .))
        _dw_warn AGGREGATE_ROWS_DROPPED, fn(dw_apply_time_window) ///
            message(`"Only one row is kept per `per', so rows of other series may have been dropped: `parts'."') ///
            why("the window keeps the latest row of each group, and by() says what a group is.") ///
            fix("name the variables that tell the series apart in by(), for example by(INDICATOR) or by(INDICATOR SEX).")
    }

    quietly keep if `first' & `hit'
    sort `order'
    if `v' noi di as txt "{pstd}dw_apply_time_window: kept `=_N' row(s) (`n_in' in){p_end}"
    quietly dw_warnings, from(`n_before')
    return add
    return scalar N = _N
    return scalar N_in = `n_in'
    return local warnings "`warnings'"
end

* The values of the group variables in one row, joined by "/", for the
* warning's example: r(example).
cap program drop _dw_tw_example
program define   _dw_tw_example, rclass
    syntax varlist, row(integer)
    local ex ""
    foreach k of local varlist {
        capture confirm string variable `k'
        if _rc == 0 local val = `k'[`row']
        else        local val = strofreal(`k'[`row'])
        if "`val'" == "." | "`val'" == "" local val "NA"
        local ex = cond("`ex'" == "", "`val'", "`ex'/`val'")
    }
    return local example "`ex'"
end
