{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_api_cached##syntax"}{...}
{viewerjumpto "Description" "dw_api_cached##description"}{...}
{viewerjumpto "Examples" "dw_api_cached##examples"}{...}
{viewerjumpto "Stored results" "dw_api_cached##stored_results"}{...}
{viewerjumpto "Author" "dw_api_cached##author"}{...}

{title:Title}

{phang}
{bf:dw_api_cached} {hline 2} Read a cached API fetch from the canonical deposit.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_api_cached} {it:api} {it:cache_key} [{cmd:,} {cmd:ext(}{it:string}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_api_cached} reads
{cmd:$teamsRawDataCanonical}{bf:/_apis/}{it:api}{bf:/}{it:cache_key}{bf:.}{it:ext}
with {helpb dw_use}, replacing the data in memory. It never touches the
network and works in any mode: the cache is what a Database Manager wrote
with {bf:dw_api_fetch} in an R or Python producer session, and a reviewer
reads it as it is.{p_end}

{pstd}
{cmd:ext()} is the cache file's extension: {bf:csv} by default, or any
other format {helpb dw_use} reads ({bf:tsv}, {bf:dta}, {bf:csv.gz},
{bf:tsv.gz}, {bf:xlsx}).{p_end}

{pstd}
Use {helpb dw_api_inventory} to list the api folders and cache keys the
deposit holds.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_api_cached wb wb_population_sp_pop_totl}{p_end}
{phang}{cmd:. dw_api_cached un rates, ext(tsv)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(path)}}the cache file read{p_end}
{synopt:{cmd:r(api)}, {cmd:r(cache_key)}}the arguments{p_end}
{synopt:{cmd:r(N)}}the number of rows read{p_end}

{pstd}
Stops with the {bf:[cso_toolkit.dw_api]} envelope when
{cmd:$teamsRawDataCanonical} is not set (198), and with the
{bf:[cso_toolkit.dw_api_cached]} envelope when there is no cache file
(601; a wrong {cmd:ext()} is a common cause).{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_api_cached()} in {bf:r/R/dw_api.R} and {bf:python/src/dw_api.py}.{p_end}
