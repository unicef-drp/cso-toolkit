*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_generate_agg_footnote -- the footnote of an aggregate.
*
*   dw_generate_agg_footnote , countrycoverage(#) totalcountries(#) popcoverage(#)
*       [startyear(#) endyear(#) exemptions(<codes>) exclusions(<codes>)]
*
* Stata's dw_generate_agg_footnote() (r/R/aggregate_data_v2.R,
* python/src/aggregate_data.py). The text is the same in all three:
*
*   [Based on latest estimates from <start> to <end>. ]<n>/<total> countries
*   (<pct> % population coverage)[. Exemptions: A, B][. Exclusions: C]
*
*   - <pct> is popcoverage() x 100 rounded half to even, as R's round()
*     and Python's round() do (Stata's round() goes half away from zero);
*   - the year prefix appears only when both years are given;
*   - each suffix appears only when its list is not empty.
*
* Returns r(footnote).

cap program drop dw_generate_agg_footnote
program define   dw_generate_agg_footnote, rclass
    syntax , countrycoverage(real) totalcountries(real) popcoverage(real) ///
        [startyear(string) endyear(string) exemptions(string asis) exclusions(string asis)]
    local v = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    if `v' noi di as txt "{pstd}dw_generate_agg_footnote: building footnote for `=strtrim(strofreal(`countrycoverage', "%24.15g"))'/`=strtrim(strofreal(`totalcountries', "%24.15g"))' countries{p_end}"

    * Half to even: a value exactly halfway goes to the even neighbour.
    tempname x f
    scalar `x' = `popcoverage' * 100
    scalar `f' = floor(`x')
    if `x' - `f' == 0.5 local pct = `f' + mod(`f', 2)
    else local pct = round(`x')
    local pct = strtrim(strofreal(`pct', "%24.15g"))
    local n   = strtrim(strofreal(`countrycoverage', "%24.15g"))
    local tot = strtrim(strofreal(`totalcountries', "%24.15g"))

    local text "`n'/`tot' countries (`pct' % population coverage)"
    if `"`startyear'"' != "" & `"`endyear'"' != "" {
        local text "Based on latest estimates from `startyear' to `endyear'. `text'"
    }
    foreach part in exemptions exclusions {
        local list ""
        foreach c of local `part' {
            local list = cond(`"`list'"' == "", `"`c'"', `"`list', `c'"')
        }
        if `"`list'"' != "" {
            local Part = proper("`part'")
            local text `"`text'. `Part': `list'"'
        }
    }
    if `v' noi di as txt `"{pstd}dw_generate_agg_footnote: footnote: `text'{p_end}"'
    return local footnote `"`text'"'
end
