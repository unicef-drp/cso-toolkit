*! test_stata_aggregation.do -- the aggregation family in Stata, against the options table R and Python run.
*
* Part 1 runs every row of conformance/fixtures/options/aggregation.json,
* the options table of the aggregation family that
* r/tests/testthat/test-options.R and python/tests/test_options.py run: one
* call per row, with its arguments mapped to the Stata options, and the
* same expected result, refusal or warning. Argument names in the table are
* Python's; the Stata option is the name without underscores
* (country_coverage -> countrycoverage), a FALSE switch is the no-form
* (global_ = FALSE -> noglobal) and a TRUE one the option itself.
* Part 2 covers what the table does not: edge cases of each command.
*
* A local gate (no Stata runner in CI, #133). From the repository root:
*     do stata/tests/test_stata_aggregation.do

version 16
clear all
set more off
set varabbrev off
set linesize 255
local repo = subinstr(c(pwd), "\", "/", .)
adopath ++ "`repo'/stata/src/"
run "`repo'/stata/tests/_helpers.do"
global dw_verbose "0"
global dw_debug ""
global dw_mode ""

local d = subinstr(c(tmpdir), "\", "/", .)
local stamp = string(clock("`c(current_date)' `c(current_time)'", "DMYhms"), "%15.0f")
local d = regexr("`d'", "/$", "") + "/cso_agg_`stamp'"
capture mkdir "`d'"

mata:
// The keys of the row just read by _dw_json, kept here so that a value with
// a backquote (the error pieces) never passes through a Stata macro.
void _t_grab(string scalar keys)
{
    external transmorphic _t_T
    string rowvector k
    real scalar i
    k = tokens(keys)
    _t_T = asarray_create()
    for (i = 1; i <= cols(k); i++) {
        asarray(_t_T, k[i], (st_global("r(t" + strofreal(i) + ")"), st_global("r(v" + strofreal(i) + ")")))
    }
}
string scalar _t_type(string scalar k)
{
    external transmorphic _t_T
    if (!asarray_contains(_t_T, k)) return("")
    return(asarray(_t_T, k)[1])
}
string scalar _t_v(string scalar k)
{
    external transmorphic _t_T
    if (!asarray_contains(_t_T, k)) return("")
    return(asarray(_t_T, k)[2])
}
// 1 when the log holds the text stored under key k (line wraps read as spaces).
real scalar _t_log_has(string scalar f, string scalar k)
{
    real scalar fh, n
    string scalar b, t
    fh = fopen(f, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fseek(fh, 0, -1)
    b = (n > 0 ? fread(fh, n) : "")
    fclose(fh)
    b = subinstr(subinstr(b, char(13), ""), char(10) + "> ", "")
    b = subinstr(b, char(10), " ")
    while (strpos(b, "  ")) b = subinstr(b, "  ", " ")
    t = _t_v(k)
    while (strpos(t, "  ")) t = subinstr(t, "  ", " ")
    return(strpos(b, t) > 0)
}
real scalar _t_log_has_text(string scalar f, string scalar t)
{
    real scalar fh, n
    string scalar b
    fh = fopen(f, "r")
    fseek(fh, 0, 1)
    n = ftell(fh)
    fseek(fh, 0, -1)
    b = (n > 0 ? fread(fh, n) : "")
    fclose(fh)
    return(strpos(b, t) > 0)
}
end

*---------------------------------------------------------------------------
* Part 1. The options table
*---------------------------------------------------------------------------

* XPLAT-01. the options table shared with R and Python: each row gives the result, the refusal or the warning of the table
local table "`repo'/conformance/fixtures/options/aggregation.json"
local argnames "value weight by method global_ pop_coverage country_coverage total_population number_affected global_label coverage_threshold validate country_id start_year end_year country_col time_col new_weight total_countries"
local nrun 0
forvalues i = 1/200 {
    local p "rows[`i']"
    local keys "`p'.id `p'.fn `p'.data `p'.error `p'.warning `p'.rename.REF_AREA `p'.rename.TIME_PERIOD `p'.args.only.mask `p'.expect.value `p'.args.exemptions `p'.args.exclusions"
    foreach a of local argnames {
        local keys "`keys' `p'.args.`a'"
    }
    forvalues k = 1/5 {
        local keys "`keys' `p'.args.by[`k'] `p'.args.exemptions[`k'] `p'.args.exclusions[`k'] `p'.expect.keys[`k']"
    }
    forvalues k = 1/12 {
        local keys "`keys' `p'.expect.columns[`k'] `p'.expect.compare[`k']"
    }
    forvalues j = 1/12 {
        forvalues k = 1/12 {
            local keys "`keys' `p'.expect.rows[`j'][`k']"
        }
    }
    quietly _dw_json using "`table'", keys(`keys')
    assert r(ok) == 1
    mata: _t_grab(st_local("keys"))
    mata: st_local("id", _t_v("`p'.id"))
    if "`id'" == "" continue, break
    local ++nrun
    foreach f in fn data {
        mata: st_local("`f'", _t_v("`p'.`f'"))
    }
    foreach a of local argnames {
        mata: st_local("t_`a'", _t_type("`p'.args.`a'"))
        mata: st_local("a_`a'", _t_v("`p'.args.`a'"))
    }
    * by: a string, or an array of names
    if "`t_by'" == "array" {
        local a_by ""
        forvalues k = 1/5 {
            mata: st_local("x", _t_v("`p'.args.by[`k']"))
            if "`x'" != "" local a_by "`a_by' `x'"
        }
    }
    * exemptions, exclusions: a string (one code), or an array of codes
    foreach l in exemptions exclusions {
        mata: st_local("t_`l'", _t_type("`p'.args.`l'"))
        local a_`l' ""
        if "`t_`l''" == "string" {
            mata: st_local("a_`l'", _t_v("`p'.args.`l'"))
        }
        else {
            forvalues k = 1/5 {
                mata: st_local("x", _t_v("`p'.args.`l'[`k']"))
                if "`x'" != "" local a_`l' "`a_`l'' `x'"
            }
        }
    }
    mata: st_local("mask", _t_v("`p'.args.only.mask"))

    * the data
    clear
    if "`data'" != "" {
        quietly dw_use, filename(`data') path("$cso_fixtures")
    }
    foreach c in REF_AREA TIME_PERIOD {
        mata: st_local("to", _t_v("`p'.rename.`c'"))
        if "`to'" != "" rename `c' `to'
    }
    tempfile before
    quietly save `before', emptyok

    * the call
    local o ""
    if inlist("`fn'", "dw_aggregate_data", "dw_aggregate_data_v2") {
        local o "value(`a_value') weight(`a_weight') by(`a_by')"
        if "`t_method'" != ""             local o "`o' method(`a_method')"
        if "`t_global_'" == "false"       local o "`o' noglobal"
        if "`fn'" == "dw_aggregate_data_v2" {
            if "`t_pop_coverage'" == "false"     local o "`o' nopopcoverage"
            if "`t_country_coverage'" == "false" local o "`o' nocountrycoverage"
            if "`t_total_population'" == "true"  local o "`o' totalpopulation"
            if "`t_number_affected'" == "true"   local o "`o' numberaffected"
            if "`t_global_label'" != ""          local o "`o' globallabel(`a_global_label')"
            if "`t_coverage_threshold'" != ""    local o "`o' coveragethreshold(`a_coverage_threshold')"
            if "`t_validate'" == "false"         local o "`o' novalidate"
            if "`t_country_id'" != ""            local o "`o' countryid(`a_country_id')"
        }
        else {
            if "`t_pop_coverage'" == "true"      local o "`o' popcoverage"
            if "`t_country_coverage'" == "true"  local o "`o' countrycoverage"
        }
        local cmd "`fn', `o'"
    }
    else if "`fn'" == "dw_apply_time_window" {
        local o "startyear(`a_start_year') endyear(`a_end_year')"
        if "`a_exemptions'" != ""  local o "`o' exemptions(`a_exemptions')"
        if "`a_exclusions'" != ""  local o "`o' exclusions(`a_exclusions')"
        if "`t_country_col'" != "" local o "`o' countrycol(`a_country_col')"
        if "`t_time_col'" != ""    local o "`o' timecol(`a_time_col')"
        if "`a_by'" != ""          local o "`o' by(`a_by')"
        local cmd "`fn', `o'"
    }
    else if "`fn'" == "dw_generate_agg_footnote" {
        local o "countrycoverage(`a_country_coverage') totalcountries(`a_total_countries') popcoverage(`a_pop_coverage')"
        if "`t_start_year'" != "" local o "`o' startyear(`a_start_year')"
        if "`t_end_year'" != ""   local o "`o' endyear(`a_end_year')"
        if "`a_exemptions'" != "" local o "`o' exemptions(`a_exemptions')"
        if "`a_exclusions'" != "" local o "`o' exclusions(`a_exclusions')"
        local cmd "`fn', `o'"
    }
    else if "`fn'" == "dw_nestweight" {
        local o "by(`a_by')"
        if "`t_weight'" != ""     local o "`o' weight(`a_weight')"
        if "`t_new_weight'" != "" local o "`o' newweight(`a_new_weight')"
        if "`mask'" != ""         local o "`o' only(`mask' == 1)"
        local cmd "`fn' `a_value', `o'"
    }
    else {
        display as error "options table row `id': no Stata mapping for `fn'"
        exit 9
    }

    local lf "`d'/row_`id'.log"
    _run "`lf'" `cmd'
    local rc = r(rc)
    mata: st_local("has_error", strofreal(_t_type("`p'.error") != ""))
    mata: st_local("has_warning", strofreal(_t_type("`p'.warning") != ""))
    if `has_error' {
        if `rc' == 0 {
            display as error "row `id': `cmd' did not stop"
            exit 9
        }
        mata: st_local("found", strofreal(_t_log_has(st_local("lf"), "`p'.error")))
        if !`found' {
            display as error "row `id': the refusal does not carry the table's text"
            exit 9
        }
        * the data are left as they were
        capture cf _all using `before'
        if _rc {
            display as error "row `id': the refusal changed the data"
            exit 9
        }
        continue
    }
    if `rc' {
        display as error "row `id': `cmd' stopped with r(`rc')"
        exit 9
    }
    if `has_warning' {
        mata: st_local("found", strofreal(_t_log_has(st_local("lf"), "`p'.warning")))
        if !`found' {
            display as error "row `id': no warning with the table's text"
            exit 9
        }
    }
    else {
        mata: st_local("found", strofreal(_t_log_has_text(st_local("lf"), "[cso_toolkit.")))
        if `found' {
            display as error "row `id': a toolkit message where the table expects none"
            exit 9
        }
    }
    * a returned text
    mata: st_local("t_value", _t_type("`p'.expect.value"))
    if "`t_value'" != "" {
        quietly `cmd'
        mata: st_local("same", strofreal(st_global("r(footnote)") == _t_v("`p'.expect.value")))
        if !`same' {
            display as error `"row `id': `cmd'"'
            display as error `"  r(footnote): `r(footnote)'"'
            mata: printf("  expected:    %s\n", _t_v("`p'.expect.value"))
            exit 9
        }
        continue
    }
    * the columns, exactly and in order
    local cols ""
    forvalues k = 1/12 {
        mata: st_local("x", _t_v("`p'.expect.columns[`k']"))
        if "`x'" != "" local cols "`cols' `x'"
    }
    quietly describe, varlist
    if "`: list retokenize cols'" != "`r(varlist)'" {
        display as error "row `id': columns `r(varlist)', expected`cols'"
        exit 9
    }
    local kcols ""
    forvalues k = 1/5 {
        mata: st_local("x", _t_v("`p'.expect.keys[`k']"))
        if "`x'" != "" local kcols "`kcols' `x'"
    }
    local ccols ""
    forvalues k = 1/12 {
        mata: st_local("x", _t_v("`p'.expect.compare[`k']"))
        if "`x'" != "" local ccols "`ccols' `x'"
    }
    if "`ccols'" == "" local ccols "`cols'"
    * each expected row: found by its keys, then compared
    local nexp 0
    forvalues j = 1/12 {
        mata: st_local("t1", _t_type("`p'.expect.rows[`j'][1]"))
        if "`t1'" == "" continue, break
        local ++nexp
        local cond "1"
        local k 0
        foreach c of local ccols {
            local ++k
            mata: st_local("t_`c'", _t_type("`p'.expect.rows[`j'][`k']"))
            mata: st_local("v_`c'", _t_v("`p'.expect.rows[`j'][`k']"))
        }
        foreach c of local kcols {
            if "`t_`c''" == "string"      local cond `"`cond' & `c' == "`v_`c''""'
            else if "`t_`c''" == "number" local cond `"`cond' & abs(`c' - `v_`c'') < 1e-9"'
            else                          local cond `"`cond' & missing(`c')"'
        }
        quietly count if `cond'
        if r(N) != 1 {
            display as error `"row `id': `r(N)' observations match the expected row `j' (`cond')"'
            exit 9
        }
        tempvar hit
        quietly gen byte `hit' = `cond'
        quietly summarize `hit', meanonly
        quietly replace `hit' = sum(`hit')
        quietly count if `hit' == 0
        local obs = r(N) + 1
        drop `hit'
        foreach c of local ccols {
            if "`t_`c''" == "string" local ok = (`c'[`obs'] == "`v_`c''")
            else if "`t_`c''" == "number" {
                local ok = abs(`c'[`obs'] - `v_`c'') <= 1e-9 * max(1, abs(`v_`c''))
            }
            else local ok = missing(`c'[`obs'])
            if !`ok' {
                display as error "row `id': `c' of expected row `j' is `=`c'[`obs']', expected `v_`c'' (`t_`c'')"
                exit 9
            }
        }
    }
    if _N != `nexp' {
        display as error "row `id': `=_N' rows, expected `nexp'"
        exit 9
    }
}
display as result "options table: `nrun' rows pass"
assert `nrun' >= 39

*---------------------------------------------------------------------------
* Part 2. Edge cases the table does not set
*---------------------------------------------------------------------------

* TRANS-01. dw_generate_agg_footnote: the population coverage is rounded half to even
* dw_generate_agg_footnote rounds half to even, and only an exact half
foreach pair in "0.625 62" "0.375 38" "0.025 2" "0.015 2" "0.8 80" "0.874 87" "0.876 88" "0 0" {
    gettoken pc want : pair
    dw_generate_agg_footnote, countrycoverage(1) totalcountries(2) popcoverage(`pc')
    assert strpos("`r(footnote)'", "(" + strtrim("`want'") + " % population coverage)")
}

* EDGE-01. dw_apply_time_window: a missing year, a year in text, a fraction of a year and the ends of the window
* dw_apply_time_window: a missing year ranks last, a year in text, a fraction
* of a year rounds down; the window is inclusive
clear
quietly set obs 5
gen str3 REF_AREA = word("AAA AAA BBB CCC CCC", _n)
gen str6 TIME_PERIOD = word("2018 . 2016.5 2021 2020", _n)
gen OBS_VALUE = _n
dw_apply_time_window, startyear(2016) endyear(2020)
assert _N == 2 & REF_AREA[1] == "AAA" & OBS_VALUE[1] == 1 & REF_AREA[2] == "BBB"
assert r(N) == 2 & r(N_in) == 5
* an exempt country with only a missing year keeps it, as in R
clear
quietly set obs 1
gen str3 REF_AREA = "ZZZ"
gen TIME_PERIOD = .
dw_apply_time_window, startyear(2016) endyear(2020) exemptions(ZZZ)
assert _N == 1
capture noisily dw_apply_time_window, startyear(2016) endyear(2020) countrycol(iso)
assert _rc == 111

* TRANS-02. dw_apply_time_window by(): the latest year of each series and the warnings returned (#456)
* dw_apply_time_window by(): the latest year of each series, and one warning
* that names each signal in r(warnings) (#456). Indicators X and Y, each
* with its own latest year, and BBB's X by sex in 2017 and 2022.
clear
quietly set obs 11
gen str3 REF_AREA = word("AAA AAA AAA AAA BBB BBB BBB BBB BBB CCC CCC", _n)
gen str1 INDICATOR = word("X X Y Y X X X X Y X X", _n)
gen str2 SEX = word("_T _T _T _T F M F M _T _T _T", _n)
gen TIME_PERIOD = real(word("2018 2021 2019 2020 2017 2017 2022 2022 2012 2024 2016", _n))
gen OBS_VALUE = _n
tempfile series
quietly save `series'
dw_apply_time_window, startyear(2015) endyear(2023) by(INDICATOR SEX)
assert _N == 4 & "`r(warnings)'" == ""
assert OBS_VALUE[1] == 2 & OBS_VALUE[2] == 4 & OBS_VALUE[3] == 7 & OBS_VALUE[4] == 8
use `series', clear
dw_apply_time_window, startyear(2015) endyear(2023) by(INDICATOR)
assert _N == 3 & "`r(warnings)'" == "ties"
use `series', clear
dw_apply_time_window, startyear(2015) endyear(2023)
assert _N == 2 & "`r(warnings)'" == "indicators ties" & "`r(warning_codes)'" == "AGGREGATE_ROWS_DROPPED"
* exemptions and exclusions still apply by country; the country in by() is ignored
use `series', clear
dw_apply_time_window, startyear(2015) endyear(2023) by(REF_AREA INDICATOR SEX) exemptions(CCC) exclusions(AAA)
assert _N == 3 & "`r(warnings)'" == "" & OBS_VALUE[3] == 10
* a numeric by() variable with a missing value: a group of its own
clear
quietly set obs 3
gen str3 REF_AREA = "AAA"
gen sex = cond(_n == 2, 1, .)
gen TIME_PERIOD = real(word("2019 2020 2018", _n))
gen OBS_VALUE = _n
dw_apply_time_window, startyear(2015) endyear(2023) by(sex)
assert _N == 2 & OBS_VALUE[1] == 1 & OBS_VALUE[2] == 2 & "`r(warnings)'" == ""
* a tie in a dropped group gives no warning; an exempt one does
clear
quietly set obs 3
gen str3 REF_AREA = word("AAA ZZZ ZZZ", _n)
gen TIME_PERIOD = real(word("2019 2010 2010", _n))
tempfile tied
quietly save `tied'
dw_apply_time_window, startyear(2015) endyear(2023)
assert _N == 1 & "`r(warnings)'" == ""
use `tied', clear
dw_apply_time_window, startyear(2015) endyear(2023) exemptions(ZZZ)
assert _N == 2 & "`r(warnings)'" == "ties"
* ERR-01. dw_apply_time_window by(): a variable that is not there stops with 111, the year with 198
* by() refuses a variable that is not there, and the year
use `series', clear
capture noisily dw_apply_time_window, startyear(2015) endyear(2023) by(NOPE)
assert _rc == 111
capture noisily dw_apply_time_window, startyear(2015) endyear(2023) by(INDICATOR TIME_PERIOD)
assert _rc == 198

* TRANS-03. dw_nestweight: a numeric stratum, a text value, an existing new weight replaced, the sort order kept
* dw_nestweight: a numeric stratum; a text value; an existing new weight is replaced
clear
quietly set obs 4
gen stratum = cond(_n <= 2, 1, 2)
gen str1 answer = word("a . b c", _n)
replace answer = "" if answer == "."
gen weight_adj = -1
dw_nestweight answer, by(stratum)
assert weight_adj[1] == 2 & weight_adj[2] == 0 & weight_adj[3] == 1 & weight_adj[4] == 1
assert r(n_strata) == 2 & r(n_eligible) == 3
* the sort order is kept
gsort -stratum
local first = stratum[1]
dw_nestweight answer, by(stratum) newweight(w2)
assert stratum[1] == `first'

* TRANS-04. dw_aggregate_data_v2: a numeric by(), two by() variables, the methods sum and proportion, the data kept after a stopped call
* dw_aggregate_data_v2: a numeric by() becomes text with the world row, two
* by() variables, methods sum and proportion by hand, a stopped call leaves
* the data as they were
clear
quietly set obs 4
gen region = cond(_n <= 2, 1, 2)
gen sex = cond(mod(_n, 2), "F", "M")
gen value = 10 * _n
gen weight = _n
gen str3 REF_AREA = word("AAA BBB CCC DDD", _n)
tempfile agg
quietly save `agg'
dw_aggregate_data_v2, value(value) weight(weight) by(region)
confirm string variable region
assert region[1] == "1" & region[3] == "WORLD"
use `agg', clear
dw_aggregate_data_v2, value(value) weight(weight) by(region sex) noglobal method(sum)
assert _N == 4
assert abs(Aggregate[1] - 10 / 1 * 100) < 1e-9
use `agg', clear
dw_aggregate_data_v2, value(value) weight(weight) by(region) method(proportion) numberaffected
* region 1: (10/100*1 + 20/100*2) / 3 * 100 = 50/3
assert abs(Aggregate[1] - 50/3) < 1e-9 & abs(Number_Affected[1] - 0.5) < 1e-9
use `agg', clear
capture noisily dw_aggregate_data_v2, value(value) weight(weight) by(region) method(median)
assert _rc == 198
capture cf _all using `agg'
assert _rc == 0

* EDGE-02. dw_aggregate_data: no weight at all gives a missing coverage
* dw_aggregate_data: no weight at all gives a missing coverage, not 0 (v1)
clear
quietly set obs 2
gen str2 Region_Code = "R1"
gen value = _n
gen weight = .
dw_aggregate_data, value(value) weight(weight) by(Region_Code) popcoverage
assert missing(Pop_Covered[1]) & Aggregate[1] == 1.5

* DATA-01. dw_groupings: a country with two UNICEF names warns and takes the first; is_latest is read loosely
* dw_groupings: a release file whose bytes changed against its record stops;
* a country with two UNICEF names warns and takes the first in byte order
local ref = 40 * "e"
local fz "`d'/_frozen/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/`ref'"
local acc ""
foreach part in _frozen raw.githubusercontent.com unicef-drp Country-and-Region-Metadata-API-DB `ref' {
    local acc "`acc'/`part'"
    capture mkdir "`d'`acc'"
}
tempname fh
file open `fh' using "`fz'/country_region.csv", write text replace
file write `fh' "is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name" _n
file write `fh' "True,G,R1,AAA,Region One (north),,Beta name" _n
file write `fh' "True,G,R1,BBB,Region One (south),,B" _n
file write `fh' "True,H,R9,AAA,,,Alpha name" _n
file write `fh' " true ,G,R2,CCC,,,C" _n
file write `fh' "TRUE,G,,DDD,,," _n
file close `fh'
_dw_sha256 using "`fz'/country_region.csv"
local sha "`r(sha256)'"
file open `fh' using "`fz'/country_region.csv.provenance.json", write text replace
file write `fh' `"{"sha256": "`sha'"}"' _n
file close `fh'
global dw_frozen_root "`d'/_frozen"
global dw_verbose ""
_run "`d'/names.log" dw_groupings, ref(`ref')
assert r(rc) == 0
_log_has "`d'/names.log" "GROUP_SEVERAL_NAMES: 1 country code(s) have more than one UNICEF name in this release: AAA"
assert "`r(found)'" == "1"
* the name over the whole file: "Alpha name" < "Beta name"; is_latest read
* loosely (" true ", "TRUE"); the group name is the words the names share
assert _N == 4
assert REF_AREA_NAME[1] == "Alpha name" & GROUP_NAME[1] == "Region One"
assert GROUP[3] == "R2"
* ERR-02. dw_groupings: changed bytes and a default release with another hash stop with 459; a release not frozen stops with 601
* the bytes change: refused, and the data stay
file open `fh' using "`fz'/country_region.csv", write text append
file write `fh' "True,G,R2,EEE,,," _n
file close `fh'
tempfile map
quietly save `map'
capture noisily dw_groupings, ref(`ref')
assert _rc == 459
capture cf _all using `map'
assert _rc == 0
* the default release is checked against the hash the toolkit records
local def "bcb388cbb101b21ae555e6a2222f6b1fefae6564"
local fz2 "`d'/_frozen/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/`def'"
capture mkdir "`fz2'"
copy "`fz'/country_region.csv" "`fz2'/country_region.csv", replace
capture noisily dw_groupings
assert _rc == 459
* not frozen, producer mode: Stata does not fetch
global dw_mode "producer"
capture noisily dw_groupings, ref(`=40 * "f"')
assert _rc == 601
global dw_mode ""
global dw_frozen_root ""
global dw_verbose "0"

* TRANS-05. dw_aggregate_groupings, weight(population): the cached population is the weight, by country and year
* dw_aggregate_groupings, weight(population): the cached World Bank
* population from dw_pop, as in R and Python. A release with R1 = AAA BBB
* and R2 = CCC; the cache is the fixture of the parity case pop_from_cache
* (AAA 100 in 2020, 110 in 2021; BBB 100 in 2020, 55 in 2022; CCC 70 in 2019).
local pref = 40 * "7"
local acc ""
foreach part in _frozen raw.githubusercontent.com unicef-drp Country-and-Region-Metadata-API-DB `pref' {
    local acc "`acc'/`part'"
    capture mkdir "`d'`acc'"
}
local pfz "`d'`acc'"
file open `fh' using "`pfz'/country_region.csv", write text replace
file write `fh' "is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name" _n
file write `fh' "True,G,R1,AAA,,,A" _n
file write `fh' "True,G,R1,BBB,,,B" _n
file write `fh' "True,G,R2,CCC,,,C" _n
file close `fh'
_dw_sha256 using "`pfz'/country_region.csv"
file open `fh' using "`pfz'/country_region.csv.provenance.json", write text replace
file write `fh' `"{"sha256": "`r(sha256)'"}"' _n
file close `fh'
global dw_frozen_root "`d'/_frozen"
global dw_mode "reviewer"
global dw_apis_allowed "FALSE"
foreach r in nocache cache {
    capture mkdir "`d'/`r'"
}
capture mkdir "`d'/cache/_apis"
capture mkdir "`d'/cache/_apis/wb"
_fixture wb_population_cache.csv
copy "`r(path)'" "`d'/cache/_apis/wb/wb_population_sp_pop_totl.csv", replace
clear
quietly set obs 3
gen str3 REF_AREA = word("AAA BBB CCC", _n)
gen str1 INDICATOR = "X"
gen TIME_PERIOD = 2021
gen value = 10 * _n
gen population = 1
tempfile pin
quietly save `pin'
* no frozen copy: stops (459, from dw_api_fetch), and the data stay
global teamsRawDataCanonical "`d'/nocache"
global teamsRawData "`d'/nocache"
capture noisily dw_aggregate_groupings, value(value) popsource(wb) ref(`pref')
assert _rc == 459
capture cf _all using `pin'
assert _rc == 0
* the frozen copy: the default weight is population, merged by country and year;
* BBB has no 2021 figure and takes its latest (55 in 2022); the variable
* named population is not the weight (R1 would be 15 with it)
global teamsRawDataCanonical "`d'/cache"
global teamsRawData "`d'/cache"
dw_aggregate_groupings, value(value) popsource(wb) ref(`pref')
assert r(n_groups) == 2 & _N == 5
quietly levelsof value if REF_AREA == "R1", local(r1)
assert abs(`r1' - 40/3) < 1e-9
quietly levelsof value if REF_AREA == "R2", local(r2)
assert abs(`r2' - 30) < 1e-9
capture describe __*
assert _rc == 111
preserve
quietly keep in 1/3
quietly keep REF_AREA INDICATOR TIME_PERIOD value population
capture cf _all using `pin'
assert _rc == 0
restore
* weight(population) named: the same
use `pin', clear
dw_aggregate_groupings, value(value) weight(population) popsource(wb) ref(`pref')
quietly levelsof value if REF_AREA == "R1", local(r1b)
assert `r1b' == `r1'
* a string TIME_PERIOD: the exact year (2020: AAA 100, BBB 100, so R1 = 15)
use `pin', clear
drop TIME_PERIOD
gen str4 TIME_PERIOD = "2020"
dw_aggregate_groupings, value(value) popsource(wb) ref(`pref')
quietly levelsof value if REF_AREA == "R1", local(r1s)
assert abs(`r1s' - 15) < 1e-9
* no TIME_PERIOD: each country's latest year (AAA 110, BBB 55)
use `pin', clear
drop TIME_PERIOD
dw_aggregate_groupings, value(value) by(INDICATOR) popsource(wb) ref(`pref')
quietly levelsof value if REF_AREA == "R1", local(r1l)
assert abs(`r1l' - 40/3) < 1e-9
* ERR-03. dw_aggregate_groupings: a weight variable that is not there stops with 111
* a weight variable that is not there stops with the envelope
use `pin', clear
_run "`d'/pop.log" dw_aggregate_groupings, value(value) weight(absent) ref(`pref')
assert r(rc) == 111
_log_has "`d'/pop.log" "[cso_toolkit.dw_aggregate_groupings] Weight column 'absent' not in data."
assert "`r(found)'" == "1"
* the World Bank's weights are estimates without asking, and the note says so
use `pin', clear
replace TIME_PERIOD = 2025
quietly dw_warnings, clear
dw_aggregate_groupings, value(value) popsource(wb) ref(`pref')
quietly dw_warnings, clear
assert "`r(note1_message)'" == "weight=population; pop_source=wb; pop_type=estimate (default); for 2025 each country has its latest population."
* ERR-04. dw_aggregate_groupings: a projection of the World Bank's population stops with 198
use `pin', clear
_run "`d'/pop.log" dw_aggregate_groupings, value(value) popsource(wb) poptype(projection) ref(`pref')
assert r(rc) == 198
_log_has "`d'/pop.log" "The World Bank source has no projections here."
assert "`r(found)'" == "1"
* the UN's weights are estimates unless the call asks for a projection (the
* fixture: estimates to 2023; in 2025 AAA has 140 and BBB 90)
capture mkdir "`d'/cache/_apis/csv"
_fixture un_population_total.csv
copy "`r(path)'" "`d'/cache/_apis/csv/un_population_total.csv", replace
use `pin', clear
dw_aggregate_groupings, value(value) ref(`pref')
quietly levelsof value if REF_AREA == "R1", local(r1u)
assert abs(`r1u' - 40/3) < 1e-9
use `pin', clear
replace TIME_PERIOD = 2025
dw_aggregate_groupings, value(value) poptype(projection) ref(`pref')
quietly levelsof value if REF_AREA == "R1", local(r1u)
assert abs(`r1u' - 320/23) < 1e-9
use `pin', clear
quietly expand 2, gen(copy)
replace TIME_PERIOD = cond(copy, 2025, 2023)
drop copy
dw_aggregate_groupings, value(value) by(INDICATOR) poptype(estimate projection) ref(`pref')
quietly levelsof value if REF_AREA == "R1", local(r1u)
assert abs(`r1u' - 232/17) < 1e-9
* without TIME_PERIOD: the latest estimate (AAA 130, BBB 65)
use `pin', clear
drop TIME_PERIOD
dw_aggregate_groupings, value(value) by(INDICATOR) ref(`pref')
quietly levelsof value if REF_AREA == "R1", local(r1u)
assert abs(`r1u' - 40/3) < 1e-9
* a row whose TIME_PERIOD is not a year has no weight, and does not stop
use `pin', clear
replace TIME_PERIOD = . if REF_AREA == "AAA"
dw_aggregate_groupings, value(value) by(INDICATOR) ref(`pref')
quietly levelsof value if REF_AREA == "R1", local(r1u)
assert abs(`r1u' - 20) < 1e-9
* ERR-05. dw_aggregate_groupings: a year that poptype() does not cover stops with 198, and the data stay
tempfile puse
local bad1 "2025"
local msg1 "2025 would be a projection."
local bad2 "2021"
local opt2 "poptype(projection)"
local msg2 "The UN has estimates, not projections, up to 2023"
local bad3 "2101"
local opt3 "poptype(estimate projection)"
local msg3 "The UN has no population for 2101"
local bad4 "2021"
local opt4 "poptype(actual)"
local msg4 "poptype() must be estimate, projection or both."
local bad5 "2021"
local opt5 "popsource(who)"
local msg5 "popsource() must be un or wb."
forvalues i = 1/5 {
    use `pin', clear
    quietly replace TIME_PERIOD = `bad`i''
    quietly save `puse', replace
    _run "`d'/pop.log" dw_aggregate_groupings, value(value) `opt`i'' ref(`pref')
    assert r(rc) == 198
    _log_has "`d'/pop.log" "`msg`i''"
    assert "`r(found)'" == "1"
    capture cf _all using `puse'
    assert _rc == 0
}
_run "`d'/pop.log" dw_aggregate_groupings, value(value) ref(`pref') by(INDICATOR) poptype(projection)
assert r(rc) == 198
use `pin', clear
drop TIME_PERIOD
_run "`d'/pop.log" dw_aggregate_groupings, value(value) ref(`pref') by(INDICATOR) poptype(projection)
assert r(rc) == 198
_log_has "`d'/pop.log" "A projection needs a year."
assert "`r(found)'" == "1"
global teamsRawDataCanonical ""
global teamsRawData ""
global dw_mode ""
global dw_apis_allowed ""
global dw_frozen_root ""

display as result "PASS: the aggregation family in Stata."

* Last line: tells sh tools/certify the suite ran to the end; an -exit- part way would not reach it.
global cert_suite_done 1
