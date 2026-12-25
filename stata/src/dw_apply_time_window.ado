*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_apply_time_window -- keep each country's latest observation if it falls
* in a window of years.
*
*   dw_apply_time_window , startyear(#) endyear(#)
*       [countrycol(<var>) timecol(<var>) exemptions(<codes>) exclusions(<codes>)]
*
* Stata's dw_apply_time_window() (r/R/aggregate_data_v2.R,
* python/src/aggregate_data.py), on the data in memory:
*   - the countries in exclusions() are dropped first;
*   - within each country the row with the latest year is kept (the first
*     of tied rows, in data order; a missing year ranks last) if that year,
*     rounded down, is within [startyear, endyear], bounds included;
*   - the countries in exemptions() keep their latest row whatever its year.
* Kept rows stay in their original order. countrycol() defaults to
* REF_AREA and timecol() to TIME_PERIOD; the year may be stored as text.
*
* Returns r(N) (rows kept) and r(N_in) (rows before).

cap program drop dw_apply_time_window
program define   dw_apply_time_window, rclass
    syntax , startyear(real) endyear(real) ///
        [countrycol(string) timecol(string) exemptions(string asis) exclusions(string asis)]
    if `"`countrycol'"' == "" local countrycol "REF_AREA"
    if `"`timecol'"' == ""    local timecol "TIME_PERIOD"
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
    local n_in = _N
    local v = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    if `v' noi di as txt "{pstd}dw_apply_time_window: selecting latest obs per '`countrycol'' within [`startyear', `endyear']{p_end}"

    capture confirm string variable `countrycol'
    local cstr = (_rc == 0)
    tempvar order hit t key first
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
    * -year with ties.method "first").
    quietly gen double `key' = -`t'
    quietly bysort `countrycol' (`key' `order'): gen byte `first' = (_n == 1)
    quietly gen byte `hit' = !missing(`t') & floor(`t') >= `startyear' & floor(`t') <= `endyear'
    if `"`exemptions'"' != "" {
        foreach c of local exemptions {
            if `cstr' quietly replace `hit' = 1 if `countrycol' == `"`c'"'
            else      quietly replace `hit' = 1 if `countrycol' == real(`"`c'"')
        }
    }
    quietly keep if `first' & `hit'
    sort `order'
    if `v' noi di as txt "{pstd}dw_apply_time_window: kept `=_N' row(s) (`n_in' in){p_end}"
    return scalar N = _N
    return scalar N_in = `n_in'
end
