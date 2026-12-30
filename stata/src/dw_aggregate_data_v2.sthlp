{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_aggregate_data_v2##syntax"}{...}
{viewerjumpto "Description" "dw_aggregate_data_v2##description"}{...}
{viewerjumpto "Options" "dw_aggregate_data_v2##options"}{...}
{viewerjumpto "Examples" "dw_aggregate_data_v2##examples"}{...}
{viewerjumpto "Stored results" "dw_aggregate_data_v2##stored_results"}{...}
{viewerjumpto "Author" "dw_aggregate_data_v2##author"}{...}

{title:Title}

{phang}
{bf:dw_aggregate_data_v2} {hline 2} Regional and global aggregates

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_aggregate_data_v2} {cmd:,} {cmd:value(}{it:var}{cmd:)} {cmd:weight(}{it:var}{cmd:)} {cmd:by(}{it:vars}{cmd:)} [{cmd:method(}{it:m}{cmd:)} {cmd:countryid(}{it:var}{cmd:)} {cmd:noglobal} {cmd:globallabel(}{it:text}{cmd:)} {cmd:coveragethreshold(}{it:#}{cmd:)} {cmd:nopopcoverage} {cmd:nocountrycoverage} {cmd:totalpopulation} {cmd:numberaffected} {cmd:novalidate}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_aggregate_data_v2} is R's and Python's {bf:dw_aggregate_data_v2()}. Like {help collapse}, it replaces the data in memory with one row per group of {cmd:by()} (rows with a missing {cmd:by()} value are dropped first), sorted by {cmd:by()}, plus a row for all groups labelled {cmd:globallabel()} (default {cmd:WORLD}) unless {cmd:noglobal}; with that row the {cmd:by()} variables become text.{p_end}

{pstd}
The columns, in order: {cmd:by()}, {cmd:Aggregate}, {cmd:Pop_Covered} (the share of the weight on rows with a value; 0 when there is no weight), {cmd:Country_Coverage} and {cmd:Total_Countries} (distinct {cmd:countryid()} values with a value, and in all; the row count when {cmd:countryid()} is not a variable, with a warning), then with {cmd:totalpopulation} {cmd:Total_Population} and {cmd:Data_Population}, and with {cmd:numberaffected} and {cmd:method(proportion)} {cmd:Number_Affected}.{p_end}

{pstd}
A {cmd:method(sum)} with no weight gives missing, where R gives NaN or Inf. On error the data are left as they were.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:value(}{it:var}{cmd:)}, {cmd:weight(}{it:var}{cmd:)} the numeric value and weight.{p_end}

{phang}{cmd:by(}{it:vars}{cmd:)} the group variables.{p_end}

{phang}{cmd:method()} {cmd:weighted_mean} (default), {cmd:mean}, {cmd:sum} (sum(value) / sum(weight) x 100), {cmd:total} (sum(value), for additive counts) or {cmd:proportion} (sum(value / 100 x weight) / sum(weight of the rows with a value) x 100).{p_end}

{phang}{cmd:countryid(}{it:var}{cmd:)} the country variable for the coverage counts; default {cmd:REF_AREA}.{p_end}

{phang}{cmd:noglobal}, {cmd:globallabel(}{it:text}{cmd:)} no row for all groups; its label.{p_end}

{phang}{cmd:coveragethreshold(}{it:#}{cmd:)} blank {cmd:Aggregate} where {cmd:Pop_Covered} is below {it:#}, a fraction in [0, 1].{p_end}

{phang}{cmd:nopopcoverage}, {cmd:nocountrycoverage} drop those columns.{p_end}

{phang}{cmd:totalpopulation}, {cmd:numberaffected} add those columns.{p_end}

{phang}{cmd:novalidate} skip the column and threshold checks; the method is always checked.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. clear}{p_end}
{phang}{cmd:. set obs 5}{p_end}
{phang}{cmd:. gen str3 REF_AREA = word("AAA BBB CCC DDD EEE", _n)}{p_end}
{phang}{cmd:. gen str2 Region_Code = word("R1 R1 R1 R2 R2", _n)}{p_end}
{phang}{cmd:. gen value = real(word("10 20 . 5 8", _n))}{p_end}
{phang}{cmd:. gen weight = real(word("1 3 2 2 4", _n))}{p_end}
{phang}{cmd:. dw_aggregate_data_v2, value(value) weight(weight) by(Region_Code) coveragethreshold(0.5)}{p_end}
{phang}{cmd:. list}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(N)}}rows{p_end}
{synopt:{cmd:r(method)}}the method{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_aggregate_data_v2()} in {bf:r/R/aggregate_data_v2.R} and {bf:python/src/aggregate_data.py}: the same
behaviour, checked by the parity certificate.{p_end}
