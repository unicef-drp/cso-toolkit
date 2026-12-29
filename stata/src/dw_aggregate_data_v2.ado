*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_aggregate_data_v2 -- regional and global aggregates.
*
*   dw_aggregate_data_v2 , value(<var>) weight(<var>) by(<vars>)
*       [method(<m>) countryid(<var>) noglobal globallabel(<text>)
*        coveragethreshold(#) nopopcoverage nocountrycoverage
*        totalpopulation numberaffected novalidate]
*
* Stata's dw_aggregate_data_v2() (r/R/aggregate_data_v2.R,
* python/src/aggregate_data.py). Like -collapse-, it replaces the data in
* memory with one row per group of by() (rows with a missing by() value are
* dropped first), sorted by by(), plus a row for all groups together
* labelled globallabel() (default WORLD) unless noglobal. With that row, the
* by() variables become text.
*
* method():
*   weighted_mean (default)  sum(value x weight) / sum(weight), over the
*                            rows where both are known
*   mean                     the mean of the known values
*   sum                      sum(value) / sum(weight) x 100
*   total                    sum(value): additive counts (0 when none known)
*   proportion               sum(value / 100 x weight) / sum(weight of the
*                            rows with a value) x 100
*
* The columns, in order: by(), Aggregate, Pop_Covered (the share of the
* weight on rows with a value; 0 when there is no weight), Country_Coverage
* and Total_Countries (distinct countryid() values with a value, and in
* all; the row count when countryid() is not a variable), then with
* totalpopulation Total_Population and Data_Population, and with
* numberaffected and method(proportion) Number_Affected.
* nopopcoverage and nocountrycoverage drop their columns.
* coveragethreshold(#) blanks Aggregate where Pop_Covered < #.
* countryid() defaults to REF_AREA. novalidate skips the column and
* threshold checks (and the warning for a countryid() that is not a
* variable); the method is always checked.
*
* A sum with no weight gives missing, where R gives NaN or Inf. On error
* the data are left as they were.
*
* Returns r(N) (rows), r(method).

cap program drop dw_aggregate_data_v2
program define   dw_aggregate_data_v2, rclass
    local n_before = 0$DW_WARN_N
    syntax , value(string) weight(string) by(string) ///
        [method(string) countryid(string) noglobal globallabel(string asis) ///
         coveragethreshold(string) nopopcoverage nocountrycoverage ///
         totalpopulation numberaffected novalidate]
    if `"`method'"' == ""      local method "weighted_mean"
    if `"`countryid'"' == ""   local countryid "REF_AREA"
    if `"`globallabel'"' == "" local globallabel "WORLD"
    local fn "dw_aggregate_data_v2"

    if "`validate'" == "" {
        local missing ""
        foreach c in `value' `weight' `by' {
            capture confirm variable `c', exact
            if _rc & !strpos(" `missing' ", " `c' ") local missing "`missing' `c'"
        }
        if "`missing'" != "" {
            quietly describe, varlist
            local present `"`r(varlist)'"'
            if wordcount(`"`present'"') > 10 {
                local first ""
                forvalues i = 1/10 {
                    local first `"`first' `: word `i' of `present''"'
                }
                local present `"`=strtrim(`"`first'"')'..."'
            }
            local missing = subinstr(strtrim("`missing'"), " ", ", ", .)
            noi di as error `"{phang}[cso_toolkit.`fn'] Missing required column(s): `missing'{p_end}"'
            noi di as error `"{phang}  Data columns: `present'{p_end}"'
            noi di as error "{phang}  Fix: check column spelling / casing for value(), weight(), and each variable of by().{p_end}"
            error 111
        }
        if "`countrycoverage'" == "" {
            capture confirm variable `countryid', exact
            if _rc {
                _dw_warn AGGREGATE_NO_COUNTRY_COLUMN, fn(`fn') ///
                    message("country_id column '`countryid'' not found. Country coverage will use row count instead, which may overcount when a country has multiple rows.") ///
                    why("the countries behind each aggregate are counted from this column.") ///
                    fix("name the variable that holds the country codes in countryid(), or give nocountrycoverage.")
            }
        }
        if `"`coveragethreshold'"' != "" {
            capture confirm number `coveragethreshold'
            local bad = _rc
            if !`bad' local bad = (`coveragethreshold' < 0 | `coveragethreshold' > 1)
            if `bad' {
                noi di as error `"{phang}[cso_toolkit.`fn'] \`coverage_threshold\` must be between 0 and 1; got `coveragethreshold'.{p_end}"'
                noi di as error "{phang}  Fix: pass a fraction in [0, 1]; common UNICEF default is 0.5 (50% population coverage required).{p_end}"
                error 198
            }
        }
    }
    if !inlist(`"`method'"', "weighted_mean", "mean", "sum", "proportion", "total") {
        noi di as error `"{phang}[cso_toolkit.`fn'] \`method\` must be one of ('weighted_mean', 'mean', 'sum', 'proportion', 'total'); got '`method''.{p_end}"'
        noi di as error "{phang}  Fix: pick the aggregation method that matches the indicator semantics -- weighted_mean for rates, total for additive counts (sum returns a population-weighted rate), proportion for indicators expressed as percentages.{p_end}"
        error 198
    }
    foreach c in `value' `weight' {
        capture confirm numeric variable `c', exact
        if _rc {
            capture confirm variable `c', exact
            if _rc error 111
            noi di as error `"{phang}[cso_toolkit.`fn'] Column '`c'' is not numeric.{p_end}"'
            noi di as error "{phang}  Fix: -destring- it before aggregating.{p_end}"
            error 109
        }
    }
    local v = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    if `v' noi di as txt "{pstd}`fn': aggregating '`value'' by [`by'] (method=`method'){p_end}"

    capture confirm variable `countryid', exact
    local hascty = (_rc == 0)

    preserve
    quietly {
        foreach b of local by {
            drop if missing(`b')
        }
        tempvar has wnn na keep vw wk q t1 t2 one
        gen byte   `has' = !missing(`value')
        gen double `wnn' = cond(`has', `weight', 0)
        gen double `na'  = cond(`has', `value' / 100 * `weight', .)
        gen byte   `keep' = `has' & !missing(`weight')
        gen double `vw'  = cond(`keep', `value' * `weight', .)
        gen double `wk'  = cond(`keep', `weight', .)
        gen byte   `one' = 1
        if `hascty' gen byte `q' = `has' & !missing(`countryid')

        * The row for all groups, worked out before the groups replace the data.
        if "`global'" == "" {
            foreach s in v w wnn na vw wk one has {
                tempname G`s'
            }
            local src_v "`value'"
            local src_w "`weight'"
            local src_wnn "`wnn'"
            local src_na "`na'"
            local src_vw "`vw'"
            local src_wk "`wk'"
            local src_one "`one'"
            local src_has "`has'"
            foreach s in v w wnn na vw wk one has {
                summarize `src_`s'', meanonly
                scalar `G`s'' = cond(r(N) > 0, r(sum), 0)
            }
            tempname Gcc Gtc
            if `hascty' {
                tempvar g1 g2
                bysort `countryid' `q': gen byte `g1' = (_n == 1) & `q'
                bysort `countryid':     gen byte `g2' = (_n == 1) & !missing(`countryid')
                count if `g1'
                scalar `Gcc' = r(N)
                count if `g2'
                scalar `Gtc' = r(N)
                drop `g1' `g2'
            }
            else {
                scalar `Gcc' = _N
                scalar `Gtc' = _N
            }
        }

        * By group.
        foreach s in v w wnn na vw wk one has {
            tempvar S`s'
        }
        bysort `by': egen double `Sv'   = total(`value')
        by `by':     egen double `Sw'   = total(`weight')
        by `by':     egen double `Swnn' = total(`wnn')
        by `by':     egen double `Sna'  = total(`na')
        by `by':     egen double `Svw'  = total(`vw')
        by `by':     egen double `Swk'  = total(`wk')
        by `by':     egen double `Sone' = total(`one')
        by `by':     egen double `Shas' = total(`has')
        tempvar Scc Stc
        if `hascty' {
            bysort `by' `countryid' `q': gen byte `t1' = (_n == 1) & `q'
            bysort `by' `countryid':     gen byte `t2' = (_n == 1) & !missing(`countryid')
            bysort `by': egen double `Scc' = total(`t1')
            by `by':     egen double `Stc' = total(`t2')
        }
        else {
            gen double `Scc' = `Sone'
            gen double `Stc' = `Sone'
        }
        bysort `by': keep if _n == 1
        keep `by' `Sv' `Sw' `Swnn' `Sna' `Svw' `Swk' `Sone' `Shas' `Scc' `Stc'

        if "`global'" == "" {
            foreach b of local by {
                capture confirm string variable `b'
                if _rc {
                    tempvar s
                    gen `s' = strtrim(strofreal(`b', "%24.15g"))
                    drop `b'
                    rename `s' `b'
                }
            }
            local n = _N + 1
            set obs `n'
            foreach b of local by {
                replace `b' = `"`globallabel'"' in `n'
            }
            foreach s in v w wnn na vw wk one has {
                replace `S`s'' = `G`s'' in `n'
            }
            replace `Scc' = `Gcc' in `n'
            replace `Stc' = `Gtc' in `n'
        }

        gen double Aggregate = .
        if "`method'" == "mean"          replace Aggregate = `Sv' / `Shas'
        if "`method'" == "weighted_mean" replace Aggregate = cond(`Swk' == 0, ., `Svw' / `Swk')
        if "`method'" == "sum"           replace Aggregate = cond(`Sw' == 0, ., `Sv' / `Sw' * 100)
        if "`method'" == "total"         replace Aggregate = `Sv'
        if "`method'" == "proportion"    replace Aggregate = cond(`Swnn' > 0, `Sna' / `Swnn' * 100, .)
        gen double Pop_Covered = cond(`Sw' > 0, `Swnn' / `Sw', 0)
        if `"`coveragethreshold'"' != "" {
            replace Aggregate = . if !(Pop_Covered >= `coveragethreshold')
        }
        gen double Country_Coverage = `Scc'
        gen double Total_Countries  = `Stc'
        gen double Total_Population = `Sw'
        gen double Data_Population  = `Swnn'
        gen double Number_Affected  = `Sna'

        local out "`by' Aggregate"
        if "`popcoverage'" == ""     local out "`out' Pop_Covered"
        if "`countrycoverage'" == "" local out "`out' Country_Coverage Total_Countries"
        if "`totalpopulation'" != "" local out "`out' Total_Population Data_Population"
        if "`numberaffected'" != "" & "`method'" == "proportion" local out "`out' Number_Affected"
        keep `out'
        order `out'
    }
    restore, not
    if `v' noi di as txt "{pstd}`fn': produced `=_N' x `=c(k)' aggregate row(s){p_end}"
    quietly dw_warnings, from(`n_before')
    return add
    return scalar N = _N
    return local method "`method'"
end
