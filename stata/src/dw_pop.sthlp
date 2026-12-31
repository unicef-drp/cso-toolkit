{smcl}
{* *! version 1.0 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_pop##syntax"}{...}
{viewerjumpto "Description" "dw_pop##description"}{...}
{viewerjumpto "Examples" "dw_pop##examples"}{...}
{viewerjumpto "Stored results" "dw_pop##stored_results"}{...}
{viewerjumpto "Author" "dw_pop##author"}{...}

{title:Title}

{phang}
{bf:dw_pop} {hline 2} Population by country and year, from the frozen World Bank fetch.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_pop} [{cmd:,} {cmd:year(}{it:numlist}{cmd:)}
{cmdab:count:ries(}{it:codes}{cmd:)}
{cmdab:ind:icator(}{it:string}{cmd:)}
{cmdab:fetch:key(}{it:string}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_pop} replaces the data in memory with the variables
{cmd:REF_AREA}, {cmd:TIME_PERIOD} and {cmd:OBS_VALUE}, read from the frozen
World Bank fetch {cmd:$teamsRawDataCanonical}{bf:/_apis/wb/}{it:fetchkey}{bf:.csv}
with {helpb dw_api_fetch}. Stata reads the frozen copy only: it never fetches.
A producer freezes the fetch with {bf:dw_pop()} or {bf:dw_api_fetch()} in R
or Python.{p_end}

{pstd}
Rows with no country code, a year that is not a number or a value that is
not a number are dropped. {cmd:countries()} keeps the listed ISO3 codes;
{cmd:year()} keeps the listed years. Without {cmd:year()}, each country's
latest year is kept. Rows are sorted by {cmd:REF_AREA} and
{cmd:TIME_PERIOD}.{p_end}

{pstd}
{cmd:indicator()} defaults to {bf:SP.POP.TOTL} and {cmd:fetchkey()} to
{bf:wb_population_sp_pop_totl}, the key R and Python write.{p_end}

{pstd}
Merge the result on {cmd:REF_AREA} (and {cmd:TIME_PERIOD}) and name the
variable in {helpb dw_aggregate_groupings}'s {cmd:weight()}.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_pop}{p_end}
{phang}{cmd:. dw_pop, year(2019 2022)}{p_end}
{phang}{cmd:. dw_pop, countries(AFG BGD) year(2020)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(N)}}the number of rows kept{p_end}

{pstd}
Stops with the envelope when there is no frozen copy (from {cmd:dw_api_fetch}: 459
in a reviewer session, 198 in a producer session) and when the copy has no country, year or value
column it recognises (459).{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_pop()} in {bf:r/R/dw_pop.R} and {bf:python/src/dw_pop.py}.{p_end}
