{smcl}
{* *! version 1.0 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_api_fetch##syntax"}{...}
{viewerjumpto "Description" "dw_api_fetch##description"}{...}
{viewerjumpto "Examples" "dw_api_fetch##examples"}{...}
{viewerjumpto "Stored results" "dw_api_fetch##stored_results"}{...}
{viewerjumpto "Author" "dw_api_fetch##author"}{...}

{title:Title}

{phang}
{bf:dw_api_fetch} {hline 2} Read an API fetch from the cache, or fetch it once in a producer session.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_api_fetch} {it:api}{cmd:,} {cmdab:fetch:key(}{it:string}{cmd:)}
[{cmd:ext(}{it:string}{cmd:)} {cmd:overwrite}
{cmd:url(}{it:string}{cmd:)} {cmdab:owner:repo(}{it:owner/repo}{cmd:)}
{cmd:ref(}{it:string}{cmd:)} {cmd:path(}{it:string}{cmd:)}
{cmdab:id:vars(}{it:varlist}{cmd:)} {cmdab:meta:data(}{it:string}{cmd:)}
{cmdab:take:over}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_api_fetch} keeps the cache and the mode contract of the R and
Python wrappers:{p_end}

{phang2}1. Without {cmd:overwrite}, a cache is read with {helpb dw_use}: the
sandbox cache {bf:$teamsRawData/_apis/}{it:api}{bf:/}{it:fetchkey}{bf:.}{it:ext}
first, then the canonical one under {bf:$teamsRawDataCanonical}. Any
api's CSV cache reads here, whichever language wrote it.{p_end}
{phang2}2. On a miss, or with {cmd:overwrite}, a live fetch needs a
producer session: {bf:$dw_apis_allowed} TRUE or, when it is not set,
{bf:$dw_mode} producer. Otherwise it stops with the
{bf:[cso_toolkit.dw_api]} envelope (459). {cmd:overwrite} always stops in a
reviewer session: only a producer replaces a cache.{p_end}
{phang2}3. Stata fetches two sources itself, with Stata's {cmd:copy}:
{bf:csv} ({cmd:url()}: a CSV at a URL, or a local path) and
{bf:github_raw} ({cmd:ownerrepo()}, {cmd:ref()} (default {bf:main}) and
{cmd:path()}: a .csv or .tsv file). The other sources (uis, sdmx,
sdmx_codelist, wb, wb_indicators, ilo, unsd_sdg, http, json_get) stop
with error 198: fetch them with R or Python, then read the cache
here.{p_end}
{phang2}4. The result is written with {helpb dw_save} to the sandbox
cache, with the metadata R and Python record ({bf:api}, {bf:fetch_key},
{bf:fetched_at}, {bf:elapsed_secs}, {bf:refresh_flag}, {bf:fetch_args});
Stata writes them as text. {cmd:overwrite} replaces an existing
cache.{p_end}

{pstd}
{cmd:ext()} defaults to {bf:csv} ({bf:github_raw}: the extension of
{cmd:path()}); a fetched cache is csv or tsv. {cmd:idvars()} names the
cache's key for {helpb dw_save}'s check; by default every variable, so
only an exact duplicate row stops the save. {cmd:metadata()} adds
{it:key value} pairs, separated by semicolons, and {cmd:takeover} is
passed to {helpb dw_save}.{p_end}

{pstd}
In a reviewer session {cmd:dw_api_fetch} never calls the API. Use
{helpb dw_api_inventory} to list the caches.{p_end}

{pstd}
{cmd:cachekey()} and {cmd:refresh}, the names of {cmd:fetchkey()} and
{cmd:overwrite} before v0.21.0, stop with error 198 and the new name.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_api_fetch wb, fetchkey(wb_population_sp_pop_totl)}{p_end}
{phang}{cmd:. dw_api_fetch csv, fetchkey(targets) url("$teamsWrkData/targets.csv")}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(status)}}{bf:cache} or {bf:fetched}{p_end}
{synopt:{cmd:r(path)}}the file read or written{p_end}
{synopt:{cmd:r(api)}, {cmd:r(fetch_key)}}the arguments{p_end}
{synopt:{cmd:r(N)}}the number of rows{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_api_fetch()} in {bf:r/R/dw_api.R} and {bf:python/src/dw_api.py}.{p_end}
