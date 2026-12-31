*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo (port); original edukit_nestweight by Diana Goldemberg

* dw_nestweight -- move each stratum's weight onto its observed rows.
*
*   dw_nestweight <value> , by(<stratum>) [weight(<var>) newweight(<name>) only(<exp>)]
*
* Stata's dw_nestweight() (r/R/dw_nestweight.R, python/src/dw_nestweight.py),
* itself a port of the World Bank EduAnalyticsToolkit's edukit_nestweight
* (Diana Goldemberg, 2020). Within each level of by():
*
*     scale = (sum of the weights of all rows)
*           / (sum of the weights of the eligible rows)
*
* and the new weight is weight x scale on an eligible row, 0 elsewhere. A
* row is eligible when <value> is not missing, its weight is not missing,
* its stratum is not missing and, with only(), the expression is true. A
* stratum with no eligible weight, a missing stratum (warned) and a missing
* weight all give 0. Each stratum's total is kept.
*
* weight() defaults to a weight of 1 on every row; newweight() defaults to
* weight_adj, and an existing variable of that name is replaced, as in R
* and Python. <value> may be text (missing = ""), the weight must be
* numeric.
*
* Returns r(n_strata), r(n_eligible) and r(N).

cap program drop dw_nestweight
program define   dw_nestweight, rclass sortpreserve
    local n_before = 0$DW_WARN_N
    syntax anything(name=value) , by(string) ///
        [Weight(string) NEWweight(string) only(string asis)]
    if `"`newweight'"' == "" local newweight "weight_adj"
    confirm name `newweight'
    quietly describe, varlist
    local present `"`r(varlist)'"'
    if wordcount(`"`present'"') > 10 {
        local first ""
        forvalues i = 1/10 {
            local first `"`first' `: word `i' of `present''"'
        }
        local present `"`=strtrim(`"`first'"')'..."'
    }
    if wordcount(`"`value'"') != 1 {
        noi di as error "{phang}[cso_toolkit.dw_nestweight] \`value\` must be a single column name.{p_end}"
        noi di as error "{phang}  Fix: pass one variable, e.g. dw_nestweight stunting, by(stratum_id).{p_end}"
        error 198
    }
    if wordcount(`"`by'"') != 1 {
        noi di as error "{phang}[cso_toolkit.dw_nestweight] \`by\` must be a single column name (the stratum).{p_end}"
        noi di as error "{phang}  Fix: pass one variable, e.g. by(stratum_id).{p_end}"
        error 198
    }
    local what_value "spelling / casing on the value column."
    local what_by    "spelling / casing on the stratum column."
    local what_weight "spelling / casing, or leave weight() out to use unit weights."
    foreach a in value by weight {
        if "`a'" == "weight" & `"`weight'"' == "" continue
        capture confirm variable ``a'', exact
        if _rc {
            noi di as error `"{phang}[cso_toolkit.dw_nestweight] Column '``a''' (passed as \``a' =\`) not found in data.{p_end}"'
            noi di as error `"{phang}  Data columns: `present'{p_end}"'
            noi di as error "{phang}  Fix: check `what_`a''{p_end}"
            error 111
        }
    }
    if `"`weight'"' != "" {
        capture confirm numeric variable `weight'
        if _rc {
            noi di as error `"{phang}[cso_toolkit.dw_nestweight] Weight column '`weight'' is not numeric.{p_end}"'
            noi di as error "{phang}  Fix: clean the weight column upstream (drop non-numeric rows or -destring- it) before calling.{p_end}"
            error 109
        }
    }
    local vb = ("$dw_verbose" != "0" | "$dw_debug" == "1")

    tempvar w ok tot elig scale new
    if `"`weight'"' != "" quietly gen double `w' = `weight'
    else                  quietly gen double `w' = 1
    quietly count if missing(`by')
    if r(N) > 0 {
        _dw_warn NESTWEIGHT_MISSING_STRATUM, fn(dw_nestweight) ///
            message("`by' has `r(N)' NA stratum value(s); those rows get weight 0.") ///
            why("weights are shared out within a stratum, and these rows are in none.") ///
            fix("fill `by' for these rows, or drop them before the call; nothing to do if they should not count.")
    }
    quietly gen byte `ok' = !missing(`value') & !missing(`w') & !missing(`by')
    if `"`only'"' != "" {
        quietly replace `ok' = `ok' & ((`only') == 1)
    }
    quietly bysort `by': egen double `tot'  = total(`w')
    quietly by `by':     egen double `elig' = total(`w' * `ok')
    quietly gen double `scale' = cond(`elig' > 0, `tot' / `elig', 0)
    quietly replace `scale' = 0 if missing(`by') | missing(`scale')
    quietly gen double `new' = cond(`ok', `w' * `scale', 0)

    tempvar tag
    quietly by `by': gen byte `tag' = (_n == 1) & !missing(`by')
    quietly count if `tag'
    local n_strata = r(N)
    quietly count if `ok'
    local n_elig = r(N)

    capture confirm variable `newweight', exact
    if _rc == 0 drop `newweight'
    rename `new' `newweight'

    if `vb' {
        noi di as txt "{pstd}dw_nestweight: `n_strata' stratum levels; `n_elig'/`=_N' observations eligible{p_end}"
        capture confirm numeric variable `value'
        if _rc == 0 {
            quietly summarize `value' [aw = `w'] if !missing(`value') & `w' > 0 & !missing(`w')
            local m0 = r(mean)
            quietly summarize `value' [aw = `newweight'] if !missing(`value') & `newweight' > 0
            local m1 = r(mean)
            noi di as txt "{pstd}dw_nestweight: pooled mean of \``value'\`: weighted by \``=cond(`"`weight'"' == "", "(unit)", "`weight'")'\` `: di %9.0g `m0''; by \``newweight'\` (nestweighted) `: di %9.0g `m1''{p_end}"
        }
        else {
            noi di as txt "{pstd}dw_nestweight: (\``value'\` is text; pooled mean diagnostic skipped){p_end}"
        }
    }
    quietly dw_warnings, from(`n_before')
    return add
    return scalar n_strata = `n_strata'
    return scalar n_eligible = `n_elig'
    return scalar N = _N
end
