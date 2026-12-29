*! version 1.0 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_pop -- country population from the cached World Bank fetch.
*
* Stata sibling of R/Python dw_pop(). Reads the cached World Bank
* total-population fetch (dw_api_fetch wb, fetchkey()), keeps the rows with
* a country code, a year and a number, and replaces the data in memory
* with REF_AREA, TIME_PERIOD and OBS_VALUE, sorted by country and year:
* each country's latest year by default, or the years in year().
*
*   dw_pop [, year(numlist) countries(codes) indicator(SP.POP.TOTL)
*             fetchkey(wb_population_sp_pop_totl)]
*
* The columns are found as R and Python find them: iso3c (else iso2c), date
* (else TIME_PERIOD), value (else OBS_VALUE, else the indicator code). A
* year or value that is not a number is dropped with its row.
*
* Stata reads the cache only. In R and Python a producer session with
* APIs allowed fetches a missing cache; in Stata a missing cache stops
* (from dw_api_fetch: 459 in a reviewer session, 198 in a producer one):
* fetch it in R or Python first. cachekey(), the name of fetchkey() before
* v0.21.0, stops with a message. Returns r(N).

cap program drop dw_pop
program define   dw_pop, rclass
    version 16
    syntax [, YEAR(numlist integer) COUNTries(string) INDicator(string) FETCHkey(string) CACHEkey(string) ]
    if `"`cachekey'"' != "" _dw_args renamed dw_pop cachekey() fetchkey()
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    if "`indicator'" == "" local indicator "SP.POP.TOTL"
    if "`fetchkey'" == "" local fetchkey "wb_population_sp_pop_totl"
    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_pop] population: indicator=`indicator'`=cond("`year'" == "", " (latest/country)", " year=`year'")'{p_end}"'

    quietly dw_api_fetch wb, fetchkey(`fetchkey')
    local vind = strtoname("`indicator'")
    local ciso ""
    local cdate ""
    local cval ""
    foreach c in iso3c iso2c {
        capture confirm variable `c', exact
        if !_rc & "`ciso'" == "" local ciso `c'
    }
    foreach c in date TIME_PERIOD {
        capture confirm variable `c', exact
        if !_rc & "`cdate'" == "" local cdate `c'
    }
    foreach c in value OBS_VALUE `vind' {
        capture confirm variable `c', exact
        if !_rc & "`cval'" == "" local cval `c'
    }
    if "`ciso'" == "" | "`cdate'" == "" | "`cval'" == "" {
        quietly ds
        noi di as error "{phang}[cso_toolkit.dw_pop] Unexpected wbstats response shape: missing one of (iso, date, value) columns.{p_end}"
        noi di as error `"{phang}  Got columns: `r(varlist)'{p_end}"'
        noi di as error "{phang}  Fix: replace the cache from R or Python (dw_pop(overwrite = TRUE)), or inspect the cache file directly.{p_end}"
        error 459
    }

    quietly {
        tempvar a t v
        capture confirm string variable `ciso'
        if _rc gen strL `a' = string(`ciso')
        else gen strL `a' = strtrim(`ciso')
        replace `a' = "" if `a' == "."
        capture confirm string variable `cdate'
        if _rc gen double `t' = `cdate'
        else gen double `t' = real(strtrim(`cdate'))
        replace `t' = int(`t')
        capture confirm string variable `cval'
        if _rc gen double `v' = `cval'
        else gen double `v' = real(strtrim(`cval'))
        keep `a' `t' `v'
        drop if `a' == "" | missing(`t') | missing(`v')
        rename (`a' `t' `v') (REF_AREA TIME_PERIOD OBS_VALUE)
        if `"`countries'"' != "" {
            gen byte __keep = 0
            foreach c of local countries {
                replace __keep = 1 if REF_AREA == `"`c'"'
            }
            keep if __keep
            drop __keep
        }
        if "`year'" != "" {
            gen byte __keep = 0
            foreach y of local year {
                replace __keep = 1 if TIME_PERIOD == `y'
            }
            keep if __keep
            drop __keep
        }
        else {
            bysort REF_AREA (TIME_PERIOD): keep if _n == _N
        }
        sort REF_AREA TIME_PERIOD, stable
        recast long TIME_PERIOD, force
        compress REF_AREA
    }
    if `verbose' noi di as txt "{phang}[cso_toolkit.dw_pop] returned `=_N' rows{p_end}"
    return scalar N = _N
end
