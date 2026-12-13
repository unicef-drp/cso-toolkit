*! version 1.0 13DEC2026 cso-toolkit cso-toolkit@unicef.org
*! Author: João Pedro Azevedo

* dw_aggregate_groupings -- group aggregates appended to a country table.
*
*   dw_aggregate_groupings , value(<var>) weight(<var>)
*       [method(<m>) groupings(<codes>) by(<vars>) ref(<commit>)]
*
* Stata's dw_aggregate_groupings() (r/R/dw_aggregate_groupings.R,
* python/src/dw_groupings.py). On the country rows in memory (REF_AREA an
* ISO3 code):
*   1. the map of groups and countries comes from dw_groupings (every
*      grouping, or those in groupings(); the release at ref());
*   2. each country row is joined to the groups it belongs to; codes in no
*      group are named in a warning and left out of the aggregates;
*   3. dw_aggregate_data_v2 aggregates value() by group and by(), with
*      weight() and method() (default weighted_mean), no world row;
*   4. the group rows are appended to the country rows: the group code in
*      REF_AREA, the aggregate in value(), and Pop_Covered,
*      Country_Coverage and Total_Countries as new columns (missing on the
*      country rows).
* by() defaults to INDICATOR TIME_PERIOD.
*
* weight() names a column of the data. R and Python also take
* weight = "population", which fetches World Bank population with dw_pop;
* Stata has no dw_pop, so weight(population) uses a variable of that name
* and stops when there is none: merge the population first.
* A group code that belongs to two groupings of the release stops: pass the
* one grouping to aggregate to. On error the data are left as they were.
*
* Returns r(N) (rows), r(n_groups) (group rows appended).

cap program drop dw_aggregate_groupings
program define   dw_aggregate_groupings, rclass
    syntax , value(string) weight(string) ///
        [method(string) groupings(string asis) by(string) ref(string)]
    local fn "dw_aggregate_groupings"
    if `"`method'"' == "" local method "weighted_mean"
    if `"`by'"' == ""     local by "INDICATOR TIME_PERIOD"
    local v = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local scope = cond(`"`groupings'"' == "", "every grouping", `"`groupings'"')
    local scope_any = cond(`"`groupings'"' == "", "any grouping", `"grouping(s) `groupings'"')
    if `v' noi di as txt "{pstd}`fn': aggregating value=`value' | groupings=`scope' | method=`method'{p_end}"

    quietly describe, varlist
    local present `"`r(varlist)'"'
    local first10 ""
    forvalues i = 1/`=min(10, wordcount(`"`present'"'))' {
        local first10 = cond(`"`first10'"' == "", "`: word `i' of `present''", "`first10', `: word `i' of `present''")
    }
    local missing ""
    foreach c in REF_AREA `value' `by' {
        capture confirm variable `c', exact
        if _rc & !strpos(" `missing' ", " `c' ") local missing "`missing' `c'"
    }
    if "`missing'" != "" {
        local missing = subinstr(strtrim("`missing'"), " ", ", ", .)
        noi di as error "{phang}[cso_toolkit.`fn'] Missing required column(s): `missing'{p_end}"
        noi di as error "{phang}  Data columns: `first10'{p_end}"
        noi di as error "{phang}  Fix: ensure your data have REF_AREA (ISO3), the variable named in value(), and every variable listed in by().{p_end}"
        error 111
    }
    local reserved "Aggregate Pop_Covered Country_Coverage Total_Countries Total_Population Data_Population Number_Affected"
    if strpos(" `reserved' ", " `value' ") {
        noi di as error `"{phang}[cso_toolkit.`fn'] \`value = "`value'"\` collides with an dw_aggregate_data_v2 metadata column.{p_end}"'
        noi di as error "{phang}  Reserved names: `=subinstr("`reserved'", " ", ", ", .)'{p_end}"
        noi di as error "{phang}  Fix: rename the value variable before calling dw_aggregate_groupings, then pass the new name in value().{p_end}"
        error 198
    }
    capture confirm variable `weight', exact
    if _rc {
        if "`weight'" == "population" {
            noi di as error "{phang}[cso_toolkit.`fn'] weight(population) needs a variable named population: Stata has no dw_pop to fetch World Bank population.{p_end}"
            noi di as error "{phang}  Fix: merge a population variable onto the data (R or Python dw_pop() gives one) and pass its name in weight().{p_end}"
        }
        else {
            noi di as error "{phang}[cso_toolkit.`fn'] Weight column '`weight'' not in data.{p_end}"
            noi di as error "{phang}  Available: `first10'{p_end}"
            noi di as error "{phang}  Fix: name an existing variable in weight() (merge a population variable first if you need one).{p_end}"
        }
        error 111
    }

    * --- 1. Map of groups and countries ----------------------------------
    tempfile data map joined regional
    quietly save `data'
    preserve
    local gopt = cond(`"`groupings'"' == "", "", `"groupings(`groupings')"')
    local ropt = cond(`"`ref'"' == "", "", `"ref(`ref')"')
    if `v' dw_groupings, `gopt' `ropt'
    else {
        local oldv "$dw_verbose"
        global dw_verbose "0"
        capture noisily dw_groupings, `gopt' `ropt'
        local rc = _rc
        global dw_verbose "`oldv'"
        if `rc' exit `rc'
    }
    quietly {
        tempvar t n
        bysort GROUP GROUPING: gen byte `t' = _n == 1
        by GROUP: egen long `n' = total(`t')
        levelsof GROUP if `n' > 1, local(shared) clean
    }
    if `"`shared'"' != "" {
        local ns : word count `shared'
        local s10 ""
        forvalues i = 1/`=min(10, `ns')' {
            local s10 = cond("`s10'" == "", "`: word `i' of `shared''", "`s10', `: word `i' of `shared''")
        }
        noi di as error "{phang}[cso_toolkit.`fn'] `ns' group code(s) belong to more than one grouping of this release: `s10'{p_end}"
        noi di as error "{phang}  One code would then stand for two sets of countries.{p_end}"
        noi di as error "{phang}  Fix: pass groupings() with the one grouping to aggregate to.{p_end}"
        error 459
    }
    quietly {
        keep REF_AREA GROUP
        bysort REF_AREA GROUP: keep if _n == 1
        save `map'

        * --- 2. Join the data to the map -----------------------------------
        use `data', clear
        capture confirm variable GROUP, exact
        local hadgroup = (_rc == 0)
        if `hadgroup' rename GROUP _dw_user_GROUP
        joinby REF_AREA using `map', unmatched(master) _merge(_dw_m)
        levelsof REF_AREA if _dw_m == 1, local(unmapped) clean
        drop if _dw_m == 1
        drop _dw_m
    }
    if `"`unmapped'"' != "" {
        local nu : word count `unmapped'
        local u10 ""
        forvalues i = 1/`=min(10, `nu')' {
            local u10 = cond("`u10'" == "", "`: word `i' of `unmapped''", "`u10', `: word `i' of `unmapped''")
        }
        noi di as txt "{phang}[cso_toolkit.`fn'] Warning: `nu' country code(s) in no group of `scope_any' -- excluded from the group aggregates: `u10'{p_end}"
        noi di as txt "{phang}  Fix: if they belong to a group, check the codes (ISO3) or the map (dw_groupings); otherwise nothing to do -- they stay in the output as country rows.{p_end}"
    }

    * --- 3. Aggregate per group -------------------------------------------
    local oldv "$dw_verbose"
    global dw_verbose "0"
    capture noisily dw_aggregate_data_v2, value(`value') weight(`weight') by(GROUP `by') ///
        countryid(REF_AREA) noglobal method(`method') novalidate
    local rc = _rc
    global dw_verbose "`oldv'"
    if `rc' exit `rc'
    quietly {
        rename GROUP REF_AREA
        rename Aggregate `value'
        local n_groups = _N
        save `regional'

        * --- 4. Append the group rows to the country rows ------------------
        use `data', clear
        append using `regional'
    }
    restore, not
    if `v' {
        tempvar t
        quietly egen byte `t' = tag(REF_AREA)
        quietly count if `t'
        noi di as txt "{pstd}`fn': returned `=_N' rows (`r(N)' areas incl. groups){p_end}"
    }
    return scalar N = _N
    return scalar n_groups = `n_groups'
end
