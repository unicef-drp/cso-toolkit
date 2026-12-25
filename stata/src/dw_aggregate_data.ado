*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_aggregate_data -- regional and global aggregates, first version.
*
*   dw_aggregate_data , value(<var>) weight(<var>) by(<vars>)
*       [method(mean|weighted_mean) noglobal popcoverage countrycoverage]
*
* Stata's dw_aggregate_data() (r/R/aggregate_data.R,
* python/src/aggregate_data.py), kept for code written against it; new
* code uses dw_aggregate_data_v2. Like -collapse-, it replaces the data in
* memory with one row per group of by() (rows with a missing by() value are
* dropped first), sorted by by(), plus a row for all groups together
* labelled World unless noglobal. With that row, the by() variables become
* text.
*
* method(mean) (the default) is the mean of the known values;
* method(weighted_mean) is sum(value x weight) / sum(weight) over the rows
* where both are known.
*
* The columns: by(), Aggregate, then with popcoverage Pop_Covered (the share
* of the weight on rows with a value; missing when there is no weight) and
* with countrycoverage Country_Coverage (the number of rows with a value).
* These differ from dw_aggregate_data_v2, as in R and Python.
* On error the data are left as they were.
*
* Returns r(N) (rows), r(method).

cap program drop dw_aggregate_data
program define   dw_aggregate_data, rclass
    syntax , value(string) weight(string) by(string) ///
        [method(string) noglobal popcoverage countrycoverage]
    if `"`method'"' == "" local method "mean"
    local fn "dw_aggregate_data"
    if !inlist(`"`method'"', "mean", "weighted_mean") {
        noi di as error `"{phang}[cso_toolkit.`fn'] \`method\` must be 'mean' or 'weighted_mean'; got '`method''.{p_end}"'
        noi di as error "{phang}  Fix: pass method(weighted_mean) (population-weighted, the common UNICEF default) or method(mean) (unweighted).{p_end}"
        error 198
    }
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
        noi di as error `"{phang}[cso_toolkit.`fn'] Missing required column(s): `missing'.{p_end}"'
        noi di as error `"{phang}  Data columns: `present'{p_end}"'
        noi di as error "{phang}  Fix: check column spelling / casing; pass the correct names in value(), weight(), and each variable of by().{p_end}"
        error 111
    }
    foreach c in `value' `weight' {
        capture confirm numeric variable `c', exact
        if _rc {
            noi di as error `"{phang}[cso_toolkit.`fn'] Column '`c'' is not numeric.{p_end}"'
            noi di as error "{phang}  Fix: -destring- it before aggregating.{p_end}"
            error 109
        }
    }
    local v = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    if `v' noi di as txt "{pstd}`fn': aggregating '`value'' by `by' (method=`method'){p_end}"

    preserve
    quietly {
        foreach b of local by {
            drop if missing(`b')
        }
        tempvar has wnn keep vw wk
        gen byte   `has'  = !missing(`value')
        gen double `wnn'  = cond(`has', `weight', 0)
        gen byte   `keep' = `has' & !missing(`weight')
        gen double `vw'   = cond(`keep', `value' * `weight', .)
        gen double `wk'   = cond(`keep', `weight', .)

        if "`global'" == "" {
            foreach s in v w wnn vw wk has {
                tempname G`s'
            }
            local src_v "`value'"
            local src_w "`weight'"
            local src_wnn "`wnn'"
            local src_vw "`vw'"
            local src_wk "`wk'"
            local src_has "`has'"
            foreach s in v w wnn vw wk has {
                summarize `src_`s'', meanonly
                scalar `G`s'' = cond(r(N) > 0, r(sum), 0)
            }
        }

        foreach s in v w wnn vw wk has {
            tempvar S`s'
        }
        bysort `by': egen double `Sv'   = total(`value')
        by `by':     egen double `Sw'   = total(`weight')
        by `by':     egen double `Swnn' = total(`wnn')
        by `by':     egen double `Svw'  = total(`vw')
        by `by':     egen double `Swk'  = total(`wk')
        by `by':     egen double `Shas' = total(`has')
        bysort `by': keep if _n == 1
        keep `by' `Sv' `Sw' `Swnn' `Svw' `Swk' `Shas'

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
                replace `b' = "World" in `n'
            }
            foreach s in v w wnn vw wk has {
                replace `S`s'' = `G`s'' in `n'
            }
        }

        gen double Aggregate = .
        if "`method'" == "mean"          replace Aggregate = `Sv' / `Shas'
        if "`method'" == "weighted_mean" replace Aggregate = cond(`Swk' == 0, ., `Svw' / `Swk')
        gen double Pop_Covered = `Swnn' / `Sw'
        gen double Country_Coverage = `Shas'

        local out "`by' Aggregate"
        if "`popcoverage'" != ""     local out "`out' Pop_Covered"
        if "`countrycoverage'" != "" local out "`out' Country_Coverage"
        keep `out'
        order `out'
    }
    restore, not
    if `v' noi di as txt "{pstd}`fn': produced `=_N' aggregated row(s), `=c(k)' column(s){p_end}"
    return scalar N = _N
    return local method "`method'"
end
