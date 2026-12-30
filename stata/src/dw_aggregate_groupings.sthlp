{smcl}
{* *! version 1.1 14DEC2026}{...}
{viewerjumpto "Syntax" "dw_aggregate_groupings##syntax"}{...}
{viewerjumpto "Description" "dw_aggregate_groupings##description"}{...}
{viewerjumpto "Options" "dw_aggregate_groupings##options"}{...}
{viewerjumpto "Examples" "dw_aggregate_groupings##examples"}{...}
{viewerjumpto "Stored results" "dw_aggregate_groupings##stored_results"}{...}
{viewerjumpto "Author" "dw_aggregate_groupings##author"}{...}

{title:Title}

{phang}
{bf:dw_aggregate_groupings} {hline 2} Group aggregates appended to a country table

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_aggregate_groupings} {cmd:,} {cmd:value(}{it:var}{cmd:)} [{cmd:weight(}{cmd:population}|{it:var}{cmd:)} {cmd:method(}{it:m}{cmd:)} {cmd:groupings(}{it:codes}{cmd:)} {cmd:by(}{it:vars}{cmd:)} {cmd:ref(}{it:commit}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_aggregate_groupings} is R's and Python's {bf:dw_aggregate_groupings()}. On the country rows in memory ({cmd:REF_AREA} an ISO3 code) it takes the map of groups and countries from {help dw_groupings}, joins each country to its groups (codes in no group are named in a warning and left out of the aggregates), aggregates {cmd:value()} by group and {cmd:by()} with {help dw_aggregate_data_v2} (no world row), and appends the group rows to the country rows: the group code in {cmd:REF_AREA}, the aggregate in {cmd:value()}, and {cmd:Pop_Covered}, {cmd:Country_Coverage} and {cmd:Total_Countries} as new columns.{p_end}

{pstd}
The weight is World Bank population by default, as in R and Python: {cmd:weight(population)} takes it from {help dw_pop}, merged on {cmd:REF_AREA} and {cmd:TIME_PERIOD} when the data have {cmd:TIME_PERIOD} (a year with no figure in the cache takes the country's latest year) and on {cmd:REF_AREA} alone otherwise. It does so even when the data have a variable named {cmd:population}. {help dw_pop} reads the cache only, so a missing copy stops (601): a producer fetches it with R or Python. Any other {cmd:weight()} names a variable of the data. A group code in two groupings of the release stops: pass the one grouping to aggregate to. On error the data are left as they were.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:value(}{it:var}{cmd:)} the value variable.{p_end}

{phang}{cmd:weight(population}|{it:var}{cmd:)} the weight: {cmd:population} (the default) for the cached World Bank population, or a variable of the data.{p_end}

{phang}{cmd:method()} as in {help dw_aggregate_data_v2}; default {cmd:weighted_mean}.{p_end}

{phang}{cmd:groupings(}{it:codes}{cmd:)}, {cmd:ref(}{it:commit}{cmd:)} as in {help dw_groupings}.{p_end}

{phang}{cmd:by(}{it:vars}{cmd:)} the other group variables; default {cmd:INDICATOR TIME_PERIOD}.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. clear}{p_end}
{phang}{cmd:. set obs 3}{p_end}
{phang}{cmd:. gen str3 REF_AREA = word("AAA BBB CCC", _n)}{p_end}
{phang}{cmd:. gen str1 INDICATOR = "X"}{p_end}
{phang}{cmd:. gen TIME_PERIOD = 2020}{p_end}
{phang}{cmd:. gen value = real(word("10 20 30", _n))}{p_end}
{phang}{cmd:. gen w = real(word("1 3 2", _n))}{p_end}
{phang}{cmd:. dw_aggregate_groupings, value(value) weight(w) groupings(WB_INCOME)}{p_end}
{phang}{cmd:. list}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(N)}}rows{p_end}
{synopt:{cmd:r(n_groups)}}group rows appended{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_aggregate_groupings()} in {bf:r/R/dw_aggregate_groupings.R} and {bf:python/src/dw_groupings.py}: the same
behaviour, checked by the parity certificate.{p_end}
