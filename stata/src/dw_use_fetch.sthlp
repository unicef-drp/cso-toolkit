{smcl}
{* *! version 1.0 30DEC2026}{...}
{viewerjumpto "Syntax" "dw_use_fetch##syntax"}{...}
{viewerjumpto "Description" "dw_use_fetch##description"}{...}
{viewerjumpto "Options" "dw_use_fetch##options"}{...}
{viewerjumpto "Examples" "dw_use_fetch##examples"}{...}
{viewerjumpto "Stored results" "dw_use_fetch##stored_results"}{...}
{viewerjumpto "Author" "dw_use_fetch##author"}{...}

{title:Title}

{phang}
{bf:dw_use_fetch} {hline 2} Read a saved fetch, and never call the API.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_use_fetch} {it:api}{cmd:,} {cmdab:fetch:key(}{it:string}{cmd:)}
[{cmd:script(}{it:name}{cmd:)} {cmd:ext(}{it:string}{cmd:)}
{cmd:url(}{it:string}{cmd:)} {cmdab:owner:repo(}{it:owner/repo}{cmd:)}
{cmd:ref(}{it:string}{cmd:)} {cmd:path(}{it:string}{cmd:)}
{cmdab:req:uest(}{it:name}{cmd:=}{it:value ...}{cmd:)}
{cmdab:ignore:args(}{it:names}{cmd:)} {cmdab:fetched:at(}{it:time}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_use_fetch} is for the step of a pipeline that uses a fetch, when another
step made it. It finds the copy, checks it and reads it exactly as
{helpb dw_api_fetch} does, with the same warnings. When there is no copy it
stops (error 601, {bf:FILE_NOT_FOUND}), in a producer's session too, and names
the do-file that fetches.{p_end}

{pstd}
Repeat the arguments of the fetch ({cmd:url()}, {cmd:request()} and so on), and
the command checks that the copy answers that request. Without them nothing is
compared.{p_end}

{pstd}
Stata reads tables only, as {cmd:dw_api_fetch} does: a copy that is text or JSON
is read with {bf:dw_use_fetch()} in R or Python. In a run that keeps records the
read is listed in {bf:fetches.jsonl}.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:fetchkey()} is the name the copy was saved under.{p_end}
{phang}{cmd:script()} is the do-file that makes the fetch, named in the message
when there is no copy.{p_end}
{phang}The other options are those of {helpb dw_api_fetch}. {cmd:overwrite},
{cmd:fetch()}, {cmd:metadata()} and {cmd:takeover} belong to a live call, and stop
with error 198.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_use_fetch wb, fetchkey(wb_population_sp_pop_totl) script(01_fetch.do)}{p_end}
{phang}{cmd:. dw_use_fetch my_source, fetchkey(births_2025) request(year=2025)}{p_end}
{phang}{cmd:. dw_use_fetch wb, fetchkey(wb_population_sp_pop_totl) fetchedat(2026-12-29)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{pstd}
Those of {help dw_api_fetch##stored_results:dw_api_fetch}; {cmd:r(status)} is
always {bf:cache}.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_use_fetch()} in {bf:r/R/dw_api.R} and {bf:python/src/dw_api.py}.{p_end}
