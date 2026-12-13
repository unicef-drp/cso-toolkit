{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_aggregate_data##syntax"}{...}
{viewerjumpto "Description" "dw_aggregate_data##description"}{...}
{viewerjumpto "Options" "dw_aggregate_data##options"}{...}
{viewerjumpto "Examples" "dw_aggregate_data##examples"}{...}
{viewerjumpto "Stored results" "dw_aggregate_data##stored_results"}{...}
{viewerjumpto "Author" "dw_aggregate_data##author"}{...}

{title:Title}

{phang}
{bf:dw_aggregate_data} {hline 2} Regional and global aggregates, first version

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_aggregate_data} {cmd:,} {cmd:value(}{it:var}{cmd:)} {cmd:weight(}{it:var}{cmd:)} {cmd:by(}{it:vars}{cmd:)} [{cmd:method(mean}|{cmd:weighted_mean)} {cmd:noglobal} {cmd:popcoverage} {cmd:countrycoverage}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_aggregate_data} is R's and Python's {bf:dw_aggregate_data()}, kept for code written against it; new code uses {help dw_aggregate_data_v2}. Like {help collapse}, it replaces the data in memory with one row per group of {cmd:by()} (rows with a missing {cmd:by()} value are dropped first), sorted by {cmd:by()}, plus a row for all groups labelled {cmd:World} unless {cmd:noglobal}; with that row the {cmd:by()} variables become text.{p_end}

{pstd}
The columns: {cmd:by()}, {cmd:Aggregate}, then with {cmd:popcoverage} {cmd:Pop_Covered} (the share of the weight on rows with a value; missing when there is no weight) and with {cmd:countrycoverage} {cmd:Country_Coverage} (the number of rows with a value). On error the data are left as they were.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:value(}{it:var}{cmd:)}, {cmd:weight(}{it:var}{cmd:)} the numeric value and weight.{p_end}

{phang}{cmd:by(}{it:vars}{cmd:)} the group variables.{p_end}

{phang}{cmd:method()} {cmd:mean} (default): the mean of the known values; {cmd:weighted_mean}: sum(value x weight) / sum(weight) over the rows where both are known.{p_end}

{phang}{cmd:noglobal} no row for all groups.{p_end}

{phang}{cmd:popcoverage}, {cmd:countrycoverage} add the coverage columns.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. clear}{p_end}
{phang}{cmd:. set obs 4}{p_end}
{phang}{cmd:. gen str2 Region_Code = word("R1 R1 R2 R2", _n)}{p_end}
{phang}{cmd:. gen value = real(word("10 20 5 8", _n))}{p_end}
{phang}{cmd:. gen weight = real(word("1 3 2 4", _n))}{p_end}
{phang}{cmd:. dw_aggregate_data, value(value) weight(weight) by(Region_Code) method(weighted_mean) popcoverage countrycoverage}{p_end}
{phang}{cmd:. list}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(N)}}rows{p_end}
{synopt:{cmd:r(method)}}the method{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_aggregate_data()} in {bf:r/R/aggregate_data.R} and {bf:python/src/aggregate_data.py}: the same
behaviour, checked by the parity certificate.{p_end}
