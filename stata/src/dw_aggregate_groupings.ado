*! version 1.2 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_aggregate_groupings -- group aggregates appended to a country table.
*
*   dw_aggregate_groupings , value(<var>) [weight(population|<var>)
*       method(<m>) groupings(<codes>) by(<vars>) ref(<commit>)
*       popsource(un|wb) poptype(projection|estimate)]
*
* Stata's dw_aggregate_groupings() (r/R/dw_aggregate_groupings.R,
* python/src/dw_groupings.py). On the country rows in memory (REF_AREA an
* ISO3 code):
*   1. the map of groups and countries comes from dw_groupings (every
*      grouping, or those in groupings(); the release at ref());
*   2. with weight(population) (the default), the weight is the UN's
*      population by the rules of dw_pop, or the World Bank's with
*      popsource(wb): merged on REF_AREA and TIME_PERIOD when the data have
*      TIME_PERIOD (the years after the UN's latest estimate take its medium
*      projection, or the country's latest estimate with
*      poptype(estimate)), on REF_AREA alone otherwise; any other weight()
*      names a variable of the data;
*   3. each country row is joined to the groups it belongs to; codes in no
*      group are named in a warning and left out of the aggregates;
*   4. dw_aggregate_data_v2 aggregates value() by group and by(), with
*      the weight and method() (default weighted_mean), no world row;
*   5. the group rows are appended to the country rows: the group code in
*      REF_AREA, the aggregate in value(), and Pop_Covered,
*      Country_Coverage and Total_Countries as new columns (missing on the
*      country rows).
* by() defaults to INDICATOR TIME_PERIOD.
*
* weight(population) uses dw_pop's rules even when the data have a variable
* named population, as R and Python do. A group code that belongs to two groupings of the release stops: pass the
* one grouping to aggregate to. On error the data are left as they were.
*
* Returns r(N) (rows), r(n_groups) (group rows appended).

cap program drop dw_aggregate_groupings
program define   dw_aggregate_groupings, rclass
    local n_before = 0$DW_WARN_N
    syntax , value(string) ///
        [weight(string) method(string) groupings(string asis) by(string) ref(string) popsource(string) poptype(string)]
    local fn "dw_aggregate_groupings"
    if `"`weight'"' == "" local weight "population"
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
    local bypop = ("`weight'" == "population")
    if !`bypop' {
        capture confirm variable `weight', exact
        if _rc {
            noi di as error "{phang}[cso_toolkit.`fn'] Weight column '`weight'' not in data.{p_end}"
            noi di as error "{phang}  Available: `first10'{p_end}"
            noi di as error "{phang}  Fix: pass weight(population) for the population of each country (dw_pop), or name an existing variable.{p_end}"
            error 111
        }
    }

    local psource = cond(`"`popsource'"' == "", "un", `"`popsource'"')
    * The World Bank source has no projections
    local ptype = cond(`"`poptype'"' != "", `"`poptype'"', cond(`"`psource'"' == "wb", "estimate", "projection"))
    if `bypop' & !inlist(`"`ptype'"', "estimate", "projection") {
        noi di as error "{phang}[cso_toolkit.`fn'] poptype() must be projection or estimate.{p_end}"
        noi di as error "{phang}  Fix: pass poptype(estimate) to give the years after the last estimate each country's latest estimate.{p_end}"
        error 198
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
    }

    * --- 2. Weight: the population, or a variable of the data --------------
    * As R and Python: by REF_AREA and year when the data have TIME_PERIOD,
    * a (country, year) the cache has no figure for taking the country's
    * latest year; by REF_AREA alone (the latest year) otherwise. A row whose
    * TIME_PERIOD is not a year gets no weight.
    local wvar `weight'
    local src `data'
    if `bypop' {
        tempvar pw px ptp
        tempfile work plt pex
        local years ""
        local ahead ""
        quietly use `data', clear
        capture confirm variable TIME_PERIOD, exact
        local hastp = (_rc == 0)
        if `hastp' {
            capture confirm string variable TIME_PERIOD
            if _rc quietly gen double `ptp' = TIME_PERIOD
            else quietly gen double `ptp' = real(strtrim(TIME_PERIOD))
            quietly levelsof `ptp' if `ptp' == int(`ptp'), local(years)
        }
        quietly save `work'
        local oldv "$dw_verbose"
        global dw_verbose "0"
        capture noisily _dw_pop_get, fn(`fn') source(`psource') nostrict
        local rc = _rc
        if !`rc' {
            quietly {
                keep REF_AREA OBS_VALUE
                rename OBS_VALUE `pw'
                save `plt'
            }
            if `"`years'"' != "" {
                local both = cond("`ptype'" == "projection", "estimate projection", "estimate")
                capture noisily _dw_pop_get, fn(`fn') source(`psource') type(`both') year(`years') nostrict
                local rc = _rc
                if !`rc' {
                    quietly {
                        capture confirm variable TYPE, exact
                        if !_rc levelsof TIME_PERIOD if TYPE == "projection", local(ahead)
                        keep REF_AREA TIME_PERIOD OBS_VALUE
                        rename (TIME_PERIOD OBS_VALUE) (`ptp' `px')
                        bysort REF_AREA `ptp': keep if _n == 1
                        levelsof `ptp', local(had)
                        save `pex'
                    }
                }
            }
        }
        global dw_verbose "`oldv'"
        if `rc' exit `rc'
        local late : list years - had
        local late : list sort late
        local late = subinstr("`late'", " ", ",", .)
        local ahead = cond("`ahead'" == "", "none", subinstr("`ahead'", " ", ",", .))
        _dw_warn POP_OPTIONS, fn(`fn') ///
            message("weight=population; pop_source=`psource'`=cond(`"`popsource'"' == "", " (default)", "")'; pop_type=`ptype'`=cond(`"`poptype'"' == "", " (default)", "")'`=cond("`ptype'" == "projection", "; scenario=medium (default); projected years: `ahead'", "")'`=cond("`late'" == "", "", "; for `late' each country has its latest population")'.") ///
            why("The averages depend on these weights.") ///
            fix("Nothing to fix. Name an option in the call to choose another value.")
        if `"`popsource'"' == "" {
            _dw_warn POP_SOURCE_DEFAULT, fn(`fn') message("popsource() is not given, so the population is the UN's.") ///
                why("Before v0.25.0 it was the World Bank's, and the two differ for some countries.") ///
                fix("Pass popsource(un) to confirm, or popsource(wb) for the figures of before.")
        }
        quietly {
            use `work', clear
            merge m:1 REF_AREA using `plt', keep(master match) nogenerate
            if `hastp' {
                if `"`years'"' != "" {
                    merge m:1 REF_AREA `ptp' using `pex', keep(master match) nogenerate
                    replace `pw' = `px' if !missing(`px')
                    drop `px'
                }
                replace `pw' = . if missing(`ptp')
                drop `ptp'
            }
            count if !missing(`pw')
            local nw = r(N)
            save `work', replace
        }
        if "$dw_debug" == "1" noi di as txt "{phang}[cso_toolkit.`fn'] population attached to `nw' of `=_N' rows{p_end}"
        local wvar `pw'
        local src `work'
    }

    quietly {
        * --- 3. Join the data to the map -----------------------------------
        use `src', clear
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
        _dw_warn GROUP_COUNTRY_OUTSIDE, fn(`fn') ///
            message("`nu' country code(s) in no group of `scope_any' -- excluded from the group aggregates: `u10'") ///
            why("the map of groups has no row for them, so no group can count them.") ///
            fix("if they belong to a group, check the codes (ISO3) or the map (dw_groupings); otherwise nothing to do -- they stay in the output as country rows.")
    }

    * --- 4. Aggregate per group -------------------------------------------
    local oldv "$dw_verbose"
    global dw_verbose "0"
    capture noisily dw_aggregate_data_v2, value(`value') weight(`wvar') by(GROUP `by') ///
        countryid(REF_AREA) noglobal method(`method') novalidate
    local rc = _rc
    global dw_verbose "`oldv'"
    if `rc' exit `rc'
    quietly {
        rename GROUP REF_AREA
        rename Aggregate `value'
        if `bypop' capture drop `pw'
        local n_groups = _N
        save `regional'

        * --- 5. Append the group rows to the country rows ------------------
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
    quietly dw_warnings, from(`n_before')
    return add
    return scalar N = _N
    return scalar n_groups = `n_groups'
end
