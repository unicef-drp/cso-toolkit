*! version 2.0 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo
*! v2.0: UN population by default, by age and sex, estimates or projections;
*!       source(wb) has the World Bank's total population, as before

* dw_pop -- population by country: a denominator for a rate, a weight for an
* average.
*
* Stata sibling of R/Python dw_pop(). Replaces the data in memory with
* REF_AREA, TIME_PERIOD, SEX and AGE when asked for, OBS_VALUE in persons and,
* for the UN, TYPE.
*
*   dw_pop [, source(un|wb) type(estimate projection) scenario(medium)
*             year(numlist) age(ranges) sex(F M _T) countries(codes) overwrite
*             indicator(SP.POP.TOTL) fetchkey(wb_population_sp_pop_totl)]
*
* The UN figures come from the UNICEF Data Warehouse through dw_api_fetch csv:
* a producer's session fetches and freezes them, a reviewer's reads the copy.
* The World Bank's are read from the frozen copy only: fetch them in R or
* Python. cachekey(), the name of fetchkey() before v0.21.0, stops with a
* message.
*
* Returns the options used, r(source) to r(countries), r(defaults) with the
* ones nobody set, the codes of its notes and warnings, and r(N).

cap program drop dw_pop
program define   dw_pop, rclass
    version 16
    local n_before = 0$DW_WARN_N
    syntax [, SOUrce(string) TYPe(string) SCENario(string) YEAR(numlist integer) AGE(string) SEX(string) ///
        COUNTries(string) INDicator(string) FETCHkey(string) CACHEkey(string) OVERwrite ]
    if `"`cachekey'"' != "" _dw_args renamed dw_pop cachekey() fetchkey()
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    _dw_pop_get, fn(dw_pop) source(`source') type(`type') scenario(`scenario') year(`year') age(`age') ///
        sex(`sex') countries(`countries') indicator(`indicator') fetchkey(`fetchkey') `overwrite'

    * What the call used: each option, and the ones nobody set
    local unnamed = (`"`source'"' == "")
    local un = !(`"`source'"' == "wb")
    local names "source type"
    if strpos(" `type' ", " projection ") local names "`names' scenario"
    local names = "`names' year" + cond(`un', " age sex", "") + " countries" + cond(`un', "", " indicator")
    local d_source    "un"
    local d_type      "estimate"
    local d_scenario  "medium"
    local d_year      = cond(`un', "latest estimate", "latest")
    local d_age       "all ages"
    local d_sex       "_T"
    local d_countries "all"
    local d_indicator "SP.POP.TOTL"
    local line ""
    local defaults ""
    foreach n of local names {
        local n_`n' = wordcount(`"``n''"')
        local show = subinstr(strtrim(stritrim(`"``n''"')), " ", ",", .)
        if `n_`n'' > 6 {
            if "`n'" == "year" {
                local ys : list sort year
                local show "`: word 1 of `ys'' to `: word `n_year' of `ys'' (`n_year' years)"
            }
            else local show "`n_`n'' values"
        }
        if `n_`n'' == 0 {
            local `n' `"`d_`n''"'
            local show `"`d_`n'' (default)"'
            local defaults "`defaults' `n'"
        }
        local line = cond(`"`line'"' == "", "", `"`line'; "') + `"`n'=`show'"'
    }
    _dw_warn POP_OPTIONS, fn(dw_pop) message("`line'.") ///
        why("The figures depend on these options, the ones left at their defaults included.") ///
        fix("Nothing to fix. Name an option in the call to choose another value.")
    if `unnamed' {
        _dw_warn POP_SOURCE_DEFAULT, fn(dw_pop) message("source() is not given, so the population is the UN's.") ///
            why("Before v0.25.0 it was the World Bank's, and the two differ for some countries.") ///
            fix("Pass source(un) to confirm, or source(wb) for the figures of before.")
    }
    if `verbose' noi di as txt "{phang}[cso_toolkit.dw_pop] returned `=_N' rows{p_end}"
    quietly dw_warnings, from(`n_before')
    return add
    foreach n of local names {
        return local `n' `"``n''"'
    }
    return local defaults = strtrim("`defaults'")
    return scalar N = _N
end
