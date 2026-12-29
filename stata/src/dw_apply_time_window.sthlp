{smcl}
{* *! version 1.1 26DEC2026}{...}
{viewerjumpto "Syntax" "dw_apply_time_window##syntax"}{...}
{viewerjumpto "Description" "dw_apply_time_window##description"}{...}
{viewerjumpto "Options" "dw_apply_time_window##options"}{...}
{viewerjumpto "Examples" "dw_apply_time_window##examples"}{...}
{viewerjumpto "Stored results" "dw_apply_time_window##stored_results"}{...}
{viewerjumpto "Author" "dw_apply_time_window##author"}{...}

{title:Title}

{phang}
{bf:dw_apply_time_window} {hline 2} Keep each country's latest observation within a window of years

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_apply_time_window} {cmd:,} {cmd:startyear(}{it:#}{cmd:)} {cmd:endyear(}{it:#}{cmd:)} [{cmd:countrycol(}{it:var}{cmd:)} {cmd:timecol(}{it:var}{cmd:)} {cmd:by(}{it:varlist}{cmd:)} {cmd:exemptions(}{it:codes}{cmd:)} {cmd:exclusions(}{it:codes}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_apply_time_window} keeps, for each country of the data in memory, the row with the latest year, if that year falls within [{it:startyear}, {it:endyear}], bounds included. With {cmd:by()}, it keeps the latest row of each country and each combination of the {cmd:by()} variables, so a dataset that holds several series per country (indicators, or breakdowns such as sex) keeps one row per series. It does what R's and Python's {bf:dw_apply_time_window()} do:{p_end}

{p 8 12 2}- the countries in {cmd:exclusions()} are dropped first;{p_end}
{p 8 12 2}- of tied rows the first, in data order, is kept; a missing year ranks last; the year is rounded down before the window test;{p_end}
{p 8 12 2}- the countries in {cmd:exemptions()} keep their latest row whatever its year; exemptions and exclusions apply by country, also with {cmd:by()}.{p_end}
{pstd}
The kept rows stay in their original order. The year may be stored as text.{p_end}

{pstd}
One row is kept per group, so a warning says when that is likely to drop rows of another series: when a group holds more than one value of an {cmd:INDICATOR} variable that {cmd:by()} does not hold, or when a kept group has more than one row in its latest year (the first, in data order, is kept). The fix is to name the variables that tell the series apart in {cmd:by()}.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:startyear(}{it:#}{cmd:)}, {cmd:endyear(}{it:#}{cmd:)} the window, bounds included; both required.{p_end}

{phang}{cmd:countrycol(}{it:var}{cmd:)} the country variable; default {cmd:REF_AREA}.{p_end}

{phang}{cmd:timecol(}{it:var}{cmd:)} the year variable; default {cmd:TIME_PERIOD}.{p_end}

{phang}{cmd:by(}{it:varlist}{cmd:)} the variables that, with the country, identify a series, for example {cmd:by(INDICATOR SEX)}. A missing value is a group of its own. {cmd:by()} cannot name the year variable.{p_end}

{phang}{cmd:exemptions(}{it:codes}{cmd:)} countries whose latest row is kept even outside the window.{p_end}

{phang}{cmd:exclusions(}{it:codes}{cmd:)} countries dropped before ranking.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. clear}{p_end}
{phang}{cmd:. set obs 4}{p_end}
{phang}{cmd:. gen str3 REF_AREA = word("AAA AAA BBB CCC", _n)}{p_end}
{phang}{cmd:. gen TIME_PERIOD = real(word("2015 2021 2012 2020", _n))}{p_end}
{phang}{cmd:. gen OBS_VALUE = _n}{p_end}
{phang}{cmd:. dw_apply_time_window, startyear(2018) endyear(2023) exemptions(BBB) exclusions(CCC)}{p_end}
{phang}{cmd:. list}{p_end}

{pstd}Two indicators: the latest year of each, not of the country.{p_end}

{phang}{cmd:. clear}{p_end}
{phang}{cmd:. set obs 4}{p_end}
{phang}{cmd:. gen str3 REF_AREA = "AAA"}{p_end}
{phang}{cmd:. gen str1 INDICATOR = word("X X Y Y", _n)}{p_end}
{phang}{cmd:. gen TIME_PERIOD = real(word("2018 2021 2019 2020", _n))}{p_end}
{phang}{cmd:. gen OBS_VALUE = _n}{p_end}
{phang}{cmd:. dw_apply_time_window, startyear(2015) endyear(2023) by(INDICATOR)}{p_end}
{phang}{cmd:. list}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(N)}}rows kept{p_end}
{synopt:{cmd:r(N_in)}}rows before{p_end}
{synopt:{cmd:r(warnings)}}{cmd:indicators}, {cmd:ties}, both or empty: the signals the warning named{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_apply_time_window()} in {bf:r/R/aggregate_data_v2.R} and {bf:python/src/aggregate_data.py}: the same
behaviour, checked by the parity certificate.{p_end}
