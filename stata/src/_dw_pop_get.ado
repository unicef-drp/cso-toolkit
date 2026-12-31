*! version 1.0 31DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* _dw_pop_get -- the population of one source, without a note or the warning
* about the default source.
*
* Internal: the work of dw_pop, so that dw_aggregate_groupings follows the
* same rules and says so once. R's .dw_pop_get() and Python's _pop_get().
* Replaces the data in memory with REF_AREA, TIME_PERIOD, SEX and AGE when
* asked for, OBS_VALUE and, for the UN, TYPE.
*
* There the options are popsource() and poptype(), and the messages name them
* so.

cap program drop _dw_pop_get
program define   _dw_pop_get
    version 16
    syntax , FN(string) [ SOUrce(string) TYPe(string) SCENario(string) YEAR(numlist integer) AGE(string) ///
        SEX(string) COUNTries(string) INDicator(string) FETCHkey(string) OVERwrite ]
    if `"`source'"' == "" local source "un"
    if `"`type'"' == ""   local type "estimate"
    local agg = ("`fn'" == "dw_aggregate_groupings")
    local src = cond(`agg', "popsource", "source")
    local typ = cond(`agg', "poptype", "type")
    if !inlist(`"`source'"', "un", "wb") {
        _dw_pop_bad `fn' `"`src'() must be un or wb."' `"pass `src'(un) (UN Population Division) or `src'(wb) (World Bank)."'
    }
    foreach s of local sex {
        if !inlist(`"`s'"', "F", "M", "_T") _dw_pop_bad `fn' `"sex() must be F, M or _T, or several of them."' `"pass, for example, sex(F M)."'
    }
    foreach s of local type {
        if !inlist(`"`s'"', "estimate", "projection") _dw_pop_bad `fn' `"`typ'() must be estimate, projection or both."' `"pass, for example, `typ'(projection)."'
    }
    local proj : list posof "projection" in type
    local esti : list posof "estimate" in type
    if "`source'" == "wb" & `proj' {
        _dw_pop_bad `fn' `"The World Bank source has no projections here."' `"leave `typ'() out, or pass `src'(un)."'
    }
    if `"`scenario'"' != "" {
        if !`proj' _dw_pop_bad `fn' `"scenario() belongs to a projection, and this call asks for estimates."' `"pass type(projection) with it, or leave it out."'
        local known "medium high low constant_fertility instant_replacement zero_migration constant_mortality no_change momentum instant_replacement_zero_migration no_fertility_below_18 accelerated_abr_decline accelerated_abr_decline_recovery"
        local wrong : list scenario - known
        if `"`wrong'"' != "" {
            local wrong = subinstr(strtrim(`"`wrong'"'), " ", ", ", .)
            local known = subinstr("`known'", " ", ", ", .)
            _dw_pop_bad `fn' `"scenario() must be one or more of `known'; got `wrong'."' `"pass, for example, scenario(high)."'
        }
        if `"`age'"' != "" & strtrim(`"`scenario'"') != "medium" {
            _dw_pop_bad `fn' `"Only the medium scenario has figures by age here."' `"leave age() out, or pass scenario(medium)."'
        }
    }
    if `proj' & "`year'" == "" {
        if `agg' _dw_pop_bad `fn' `"A projection needs a year."' `"give the data a TIME_PERIOD with the years, or pass poptype(estimate)."'
        _dw_pop_bad `fn' `"A projection needs a year."' `"pass, for example, year(2030)."'
    }
    if "`source'" == "wb" & `"`age'`sex'"' != "" {
        _dw_pop_bad `fn' `"The World Bank source has total population only, without age() or sex()."' `"leave them out, or pass source(un)."'
    }
    if "`source'" == "un" & `"`indicator'`fetchkey'"' != "" {
        _dw_pop_bad `fn' `"indicator() and fetchkey() belong to the World Bank source, and the default source is now the UN."' `"pass source(wb) with them, or leave them out."'
    }
    if "`source'" == "wb" {
        if "`overwrite'" != "" {
            _dw_pop_bad `fn' `"Stata does not fetch from the World Bank."' `"fetch it in R or Python: dw_pop(source = "wb", overwrite = TRUE)."'
        }
        if `"`indicator'"' == "" local indicator "SP.POP.TOTL"
        if `"`fetchkey'"' == ""  local fetchkey "wb_population_sp_pop_totl"
        _dw_pop_wb, fn(`fn') indicator(`indicator') fetchkey(`fetchkey') countries(`countries') year(`year')
        exit
    }

    * age(): 6-11, 15, 100+, 0-100+ as first and last ages
    local k 0
    local wrong ""
    foreach a of local age {
        local lo .
        local hi .
        if regexm(`"`a'"', "^([0-9][0-9]?[0-9]?)$") {
            local lo = real(regexs(1))
            local hi `lo'
            if `hi' > 99 local lo .
        }
        else if regexm(`"`a'"', "^([0-9][0-9]?[0-9]?)[+]$") {
            local lo = real(regexs(1))
            local hi 100
        }
        else if regexm(`"`a'"', "^([0-9][0-9]?[0-9]?)-([0-9][0-9]?[0-9]?)([+]?)$") {
            local lo = real(regexs(1))
            local hi = real(regexs(2))
            * The last group is 100 and over, so 100 without a plus is not an age.
            if (regexs(3) == "+") != (`hi' == 100) local lo .
        }
        if `lo' > `hi' | `hi' > 100 | missing(`lo') {
            local wrong = cond("`wrong'" == "", `"`a'"', `"`wrong', `a'"')
        }
        else {
            local ++k
            local lo`k' `lo'
            local hi`k' `hi'
            local as`k' `"`a'"'
        }
    }
    if `"`wrong'"' != "" {
        _dw_pop_bad `fn' `"age() must be ages or ranges from 0 to 100+; got `wrong'."' `"pass, for example, age(5), age(6-11), age(65+) or age(0-4 15-49)."'
    }

    tempfile total part all
    local again = cond("`overwrite'" == "", "", "overwrite")
    _dw_pop_read, fn(`fn') key(un_population_total) path(UNICEF,DM_PROJECTIONS/.DM_POP_TOT._T._T._T?format=csv) `again'
    quietly save `total'
    quietly summarize TIME_PERIOD, meanonly
    local first = r(min)
    local final = r(max)
    quietly summarize TIME_PERIOD if TYPE == "estimate", meanonly
    local last = r(max)                                // the last year that is not a projection
    if "`year'" == "" local years `last'
    else {
        numlist "`year'", sort
        local years `r(numlist)'
        local years : list uniq years
    }
    foreach y of local years {
        if `y' < `first' | `y' > `final' local beyond "`beyond' `y'"
        if inrange(`y', `first', `last') & `esti' | inrange(`y', `last' + 1, `final') & `proj' local covered "`covered' `y'"
        else {
            local off "`off' `y'"
            if `y' > `last' local ahead 1
        }
    }
    if "`off'" != "" {
        local off = subinstr(strtrim("`off'"), " ", ", ", .)
        local beyond = subinstr(strtrim("`beyond'"), " ", ", ", .)
        if "`beyond'" != "" _dw_pop_bad `fn' `"The UN has no population for `beyond'; its years are `first' to `final'."' `"pass a year in that range."'
        if "`ahead'" == "1" _dw_pop_bad `fn' `"The UN's last estimate is for `last'; `off' would be a projection."' `"pass `typ'(projection) to ask for it, or `typ'(estimate projection) for a series with both."'
        _dw_pop_bad `fn' `"The UN has estimates, not projections, up to `last'; the call asks for `off'."' `"pass `typ'(estimate), or `typ'(estimate projection) for a series with both."'
    }

    local sexes = cond("`sex'" == "", "_T", "`sex'")
    local scenario : list uniq scenario
    if "`scenario'" == "" local scenario "medium"
    local ahead ""
    foreach y of local covered {
        if `y' > `last' local ahead "`ahead' `y'"
    }
    quietly gen byte _dw_at = 1
    if !`k' {
        local two = subinword("`sexes'", "_T", "", .)
        if strtrim("`two'") != "" {
            quietly save `all'
            _dw_pop_read, fn(`fn') key(un_population_total_by_sex) path(UNICEF,DM_PROJECTIONS/.DM_POP_TOT._T.F+M._T?format=csv) `again'
            quietly gen byte _dw_at = 1
            quietly append using `all'
        }
        quietly gen byte _dw_in = 0
        foreach y of local covered {
            quietly replace _dw_in = 1 if TIME_PERIOD == `y'
        }
        quietly keep if _dw_in
        drop _dw_in
        quietly gen str34 SCENARIO = cond(TYPE == "projection", "medium", "estimate")
        if "`scenario'" != "medium" & "`ahead'" != "" {
            quietly save `all', replace
            _dw_pop_other, fn(`fn') total(`total') years(`ahead') countries(`countries') `again'
            quietly append using `all'
        }
        quietly replace _dw_at = 0
        local i 0
        foreach s of local scenario {
            local ++i
            quietly replace _dw_at = `i' if SCENARIO == "`s'"
        }
        quietly drop if _dw_at == 0 & SCENARIO != "estimate"
    }
    else {
        quietly keep if 0
        quietly save `all', emptyok
        foreach y of local covered {
            local flow = cond(`y' <= `last', "UNPD_DEMOGRAPHY", "UNPD_DM_PROJECTIONS")
            _dw_pop_read, fn(`fn') key(un_population_age_`y') path(UNPD,`flow'/.DM_POP_TOT_AGE...?format=csv&startPeriod=`y'&endPeriod=`y') `again'
            quietly {
                gen int _dw_n = real(regexr(AGE, "^Y(_GE)?", ""))
                drop if missing(_dw_n)
                save `part', replace
            }
            _dw_pop_differ, fn(`fn') year(`y') total(`total') countries(`countries')
            forvalues i = 1/`k' {
                quietly {
                    use `part', clear
                    gen byte _dw_k = inrange(_dw_n, `lo`i'', `hi`i'')
                    replace OBS_VALUE = 0 if !_dw_k
                    collapse (sum) OBS_VALUE _dw_k (firstnm) TYPE, by(REF_AREA SEX TIME_PERIOD)
                    levelsof REF_AREA if _dw_k != `hi`i'' - `lo`i'' + 1, local(short) clean
                }
                if `"`short'"' != "" {
                    local five ""
                    forvalues j = 1/`=min(5, wordcount(`"`short'"'))' {
                        local five = cond("`five'" == "", "`: word `j' of `short''", "`five', `: word `j' of `short''")
                    }
                    _dw_pop_bad `fn' `"Single ages are missing for `five' in `y', so `as`i'' cannot be added up."' `"fetch them again with overwrite, or ask for another range."'
                }
                quietly {
                    drop _dw_k
                    gen str8 AGE = "`as`i''"
                    gen byte _dw_at = `i'
                    append using `all'
                    save `all', replace
                }
            }
        }
        quietly use `all', clear
        quietly gen str34 SCENARIO = cond(TYPE == "projection", "medium", "estimate")
    }
    quietly {
        _dw_pop_keep REF_AREA `countries'
        _dw_pop_keep SEX `sexes'
        sort REF_AREA TIME_PERIOD SEX _dw_at
        keep REF_AREA TIME_PERIOD SEX AGE OBS_VALUE TYPE SCENARIO
        if !`proj' drop SCENARIO
        if "`sex'" == "" drop SEX
        if !`k' drop AGE
        order REF_AREA TIME_PERIOD
        capture order SEX, after(TIME_PERIOD)
        capture order AGE, before(OBS_VALUE)
        order OBS_VALUE TYPE, last
        capture order SCENARIO, last
        foreach v of varlist _all {
            label variable `v' ""
        }
        compress
        recast long TIME_PERIOD, force
        recast double OBS_VALUE
    }
end

* A call that is wrong: the message, how to fix it, and error 198.
cap program drop _dw_pop_bad
program define   _dw_pop_bad
    args fn text fix
    noi di as error `"{phang}[cso_toolkit.`fn'] `text'{p_end}"'
    noi di as error `"{phang}  Fix: `fix'{p_end}"'
    exit 198
end

* Keep the rows whose variable is one of the codes; no code keeps them all.
cap program drop _dw_pop_keep
program define   _dw_pop_keep
    gettoken v codes : 0
    if strtrim(`"`codes'"') == "" exit
    tempvar in
    quietly gen byte `in' = 0
    foreach c of local codes {
        quietly replace `in' = 1 if `v' == `"`c'"'
    }
    quietly keep if `in'
end

* One fetch of the warehouse: countries and areas only, in persons.
cap program drop _dw_pop_read
program define   _dw_pop_read
    syntax , FN(string) KEY(string) PATH(string) [ OVERwrite ]
    quietly dw_api_fetch csv, fetchkey(`key') `overwrite' ///
        url("https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/data/`path'")
    local need REF_AREA SEX AGE TIME_PERIOD OBS_VALUE UNIT_MULTIPLIER OBS_STATUS
    local lacks ""
    foreach v of local need {
        capture confirm variable `v', exact
        if _rc local lacks = cond("`lacks'" == "", "`v'", "`lacks', `v'")
    }
    if "`lacks'" != "" {
        noi di as error "{phang}[cso_toolkit.`fn'] Unexpected answer from the UNICEF Data Warehouse: missing column(s) `lacks'.{p_end}"
        noi di as error "{phang}  Fix: re-run with overwrite to fetch it again, or open the frozen file.{p_end}"
        exit 459
    }
    quietly {
        keep `need'
        * A code of three capital letters is a country or an area; the regions
        * and groups that the warehouse also has are longer.
        keep if ustrregexm(REF_AREA, "^[A-Z]{3}\$")
        foreach v in TIME_PERIOD OBS_VALUE UNIT_MULTIPLIER {
            capture confirm string variable `v'
            if !_rc {
                rename `v' _dw_s
                gen double `v' = real(strtrim(_dw_s))
                drop _dw_s
            }
        }
        recast double OBS_VALUE
        * The source has thousands with three decimals: whole persons.
        replace OBS_VALUE = round(OBS_VALUE * 10^UNIT_MULTIPLIER)
        gen str10 TYPE = cond(OBS_STATUS == "PR", "projection", "estimate")
        drop if missing(TIME_PERIOD) | missing(OBS_VALUE)
        drop UNIT_MULTIPLIER OBS_STATUS
    }
end

* Compare the sum of the single ages in memory with the total. Each of the 101
* ages and the total is rounded to one person, so rounding alone explains up to
* 51. More than that is a real difference.
cap program drop _dw_pop_differ
program define   _dw_pop_differ
    syntax , FN(string) YEAR(integer) TOTAL(string) [ COUNTries(string) ]
    quietly {
        keep if SEX == "_T"
        collapse (sum) _dw_a = OBS_VALUE, by(REF_AREA TIME_PERIOD)
        merge 1:1 REF_AREA TIME_PERIOD using `"`total'"', keep(match) nogenerate keepusing(OBS_VALUE)
        keep if abs(_dw_a - OBS_VALUE) > 51
        _dw_pop_keep REF_AREA `countries'
        sort REF_AREA
    }
    if !_N exit
    local said ""
    forvalues i = 1/`=_N' {
        local a = strtrim(string(_dw_a[`i'], "%18.0fc"))
        local t = strtrim(string(OBS_VALUE[`i'], "%18.0fc"))
        local d = strtrim(string(abs(_dw_a[`i'] - OBS_VALUE[`i']), "%18.0fc"))
        local s = cond(_dw_a[`i'] > OBS_VALUE[`i'], "+", "-")
        local p = strtrim(string(abs(100 * (_dw_a[`i'] / OBS_VALUE[`i'] - 1)), "%9.1f"))
        local said = cond(`"`said'"' == "", "", `"`said'; "') + "`=REF_AREA[`i']' (ages `a', total `t': `s'`d', `s'`p'%)"
    }
    _dw_warn POP_AGES_DIFFER, fn(`fn') message("In `year' the single ages do not add up to the total for `said'.") ///
        why("The warehouse publishes ages and totals in two datasets, and one can be older than the other.") ///
        fix("Check these countries before using figures by age; the figures are returned as published.")
end

* The other scenarios, for the countries and areas of the warehouse, from the
* UN Population Division's own file (_dw_pop_wpp).
cap program drop _dw_pop_other
program define   _dw_pop_other
    syntax , FN(string) TOTAL(string) YEARS(numlist) [ COUNTries(string) OVERwrite ]
    quietly dw_api_fetch un_wpp, fetchkey(un_population_scenarios) fetch(_dw_pop_wpp) ///
        request(file=WPP2024_TotalPopulationBySex.csv.gz) `overwrite'
    local need ISO3_code Variant Time PopMale PopFemale PopTotal
    local lacks ""
    foreach v of local need {
        capture confirm variable `v', exact
        if _rc local lacks = cond("`lacks'" == "", "`v'", "`lacks', `v'")
    }
    if "`lacks'" != "" {
        noi di as error "{phang}[cso_toolkit.`fn'] Unexpected answer from the UN Population Division: missing column(s) `lacks'.{p_end}"
        noi di as error "{phang}  Fix: re-run with overwrite to fetch it again, or open the frozen file.{p_end}"
        exit 459
    }
    tempfile w
    quietly {
        keep `need'
        capture confirm string variable Time
        if !_rc destring Time, replace force
        gen byte _dw_in = 0
        foreach y of local years {
            replace _dw_in = 1 if Time == `y'
        }
        keep if _dw_in
        drop _dw_in
        rename (ISO3_code Time) (REF_AREA TIME_PERIOD)
        _dw_pop_keep REF_AREA `countries'
        foreach v in PopMale PopFemale PopTotal {
            capture confirm string variable `v'
            if !_rc destring `v', replace force
            recast double `v'
            replace `v' = round(`v' * 1000)
        }
        merge m:1 REF_AREA TIME_PERIOD using `"`total'"', keep(match) nogenerate keepusing(OBS_VALUE)
        save `w'
        * Both are rounded to one person. The last year of each country is told.
        keep if Variant == "Medium" & abs(PopTotal - OBS_VALUE) > 2
        bysort REF_AREA (TIME_PERIOD): keep if _n == _N
    }
    if _N {
        local said ""
        forvalues i = 1/`=_N' {
            local a = strtrim(string(PopTotal[`i'], "%18.0fc"))
            local t = strtrim(string(OBS_VALUE[`i'], "%18.0fc"))
            local d = strtrim(string(abs(PopTotal[`i'] - OBS_VALUE[`i']), "%18.0fc"))
            local s = cond(PopTotal[`i'] > OBS_VALUE[`i'], "+", "-")
            local p = strtrim(string(abs(100 * (PopTotal[`i'] / OBS_VALUE[`i'] - 1)), "%9.1f"))
            local said = cond(`"`said'"' == "", "", `"`said'; "') + "`=REF_AREA[`i']' (`=TIME_PERIOD[`i']': file `a', warehouse `t': `s'`d', `s'`p'%)"
        }
        _dw_warn POP_SCENARIOS_DIFFER, fn(`fn') ///
            message("The UN's file of scenarios and the warehouse do not have the same medium projection for `said'.") ///
            why("The medium scenario comes from the warehouse and the others from the UN's own file, and one can be older than the other.") ///
            fix("Compare the scenarios of these countries with care; the figures are returned as published.")
    }
    quietly {
        use `w', clear
        drop if Variant == "Medium"
        gen str34 SCENARIO = ""
        replace SCENARIO = "high" if Variant == "High"
        replace SCENARIO = "low" if Variant == "Low"
        replace SCENARIO = "constant_fertility" if Variant == "Constant fertility"
        replace SCENARIO = "instant_replacement" if Variant == "Instant replacement"
        replace SCENARIO = "zero_migration" if Variant == "Zero migration"
        replace SCENARIO = "constant_mortality" if Variant == "Constant mortality"
        replace SCENARIO = "no_change" if Variant == "No change"
        replace SCENARIO = "momentum" if Variant == "Momentum"
        replace SCENARIO = "instant_replacement_zero_migration" if Variant == "Instant replacement zero migration"
        replace SCENARIO = "no_fertility_below_18" if Variant == "No fertility below age 18"
        replace SCENARIO = "accelerated_abr_decline" if Variant == "Accelerated ABR decline"
        replace SCENARIO = "accelerated_abr_decline_recovery" if Variant == "Accelarated ABR decline w/rec."
        drop if SCENARIO == ""
        drop OBS_VALUE Variant
        rename (PopTotal PopFemale PopMale) (OBS_VALUE1 OBS_VALUE2 OBS_VALUE3)
        gen long _dw_row = _n
        reshape long OBS_VALUE, i(_dw_row) j(_dw_s)
        gen str2 SEX = cond(_dw_s == 1, "_T", cond(_dw_s == 2, "F", "M"))
        gen str2 AGE = "_T"
        gen str10 TYPE = "projection"
        drop _dw_s _dw_row
    }
end

* The World Bank's total population, from the frozen fetch of R or Python.
* The columns are found as R and Python find them: iso3c (else iso2c), date
* (else TIME_PERIOD), value (else OBS_VALUE, else the indicator code). A year
* or value that is not a number is dropped with its row.
cap program drop _dw_pop_wb
program define   _dw_pop_wb
    syntax , FN(string) INDicator(string) FETCHkey(string) [ COUNTries(string) YEAR(string) ]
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
        noi di as error "{phang}[cso_toolkit.`fn'] Unexpected wbstats response shape: missing one of (iso, date, value) columns.{p_end}"
        noi di as error `"{phang}  Got columns: `r(varlist)'{p_end}"'
        noi di as error "{phang}  Fix: fetch it again from R or Python (dw_pop(overwrite = TRUE)), or open the frozen file.{p_end}"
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
        * Before the rows go: compress leaves a strL as it is in a table with
        * no rows, and a strL cannot be the key of a merge.
        compress REF_AREA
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
    }
end
