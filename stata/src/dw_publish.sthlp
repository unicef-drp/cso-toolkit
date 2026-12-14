{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_publish##syntax"}{...}
{viewerjumpto "Description" "dw_publish##description"}{...}
{viewerjumpto "Examples" "dw_publish##examples"}{...}
{viewerjumpto "Stored results" "dw_publish##stored_results"}{...}
{viewerjumpto "Author" "dw_publish##author"}{...}

{title:Title}

{phang}
{bf:dw_publish} {hline 2} Validate a Helix submission for an existing file; submit nothing yet.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_publish} {cmd:"}{it:path}{cmd:"}{cmd:,}
{cmdab:ind:icator(}{it:code}{cmd:)}
{cmdab:vint:age(}{it:tag}{cmd:)}
{cmdab:sec:tor(}{it:code}{cmd:)}
[{cmdab:end:point(helix)} {cmd:live}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_publish} is a dry-run stub until live submission lands (issue
#15). It checks the arguments and the file, builds the payload the live
submission will send, and returns it in {cmd:r()} without any network
call, so call sites can be wired today.{p_end}

{pstd}
{it:path} is an existing file, typically the output of {helpb dw_save}.
{cmd:indicator()}, {cmd:vintage()} and {cmd:sector()} are required, each
one non-empty word. Only the {bf:helix} endpoint is recognised.
{cmd:live} asks for a live submission, which stops until #15 lands.{p_end}

{pstd}
The checks run in R's and Python's order, each stopping with the
{bf:[cso_toolkit.dw_publish]} envelope: reviewer mode (459); a missing
argument, one that is not a single word or an empty one (198); a path that
is not an existing file, or is a folder (601); another endpoint (198);
{cmd:live} (498).{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_publish "$teamsWrkData/hva/dw_hva_u5mr.csv", indicator(U5MR) vintage(2025) sector(hva)}{p_end}
{phang}{cmd:. display `"`r(response_body)'"'}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(status)}}{bf:dry_run}{p_end}
{synopt:{cmd:r(submission_id)}, {cmd:r(idempotent)}}missing (scalars) in a dry run{p_end}
{synopt:{cmd:r(response_body)}}the payload, one line of JSON with the keys
R and Python use: {bf:path}, {bf:indicator}, {bf:vintage}, {bf:sector},
{bf:endpoint}, {bf:sha256}, {bf:bytes}, {bf:built_at} (UTC),
{bf:built_by}, {bf:toolkit}{p_end}
{synopt:{cmd:r(path)} ... {cmd:r(toolkit)}}each payload field ({cmd:r(bytes)} a scalar){p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_publish()} in {bf:r/R/dw_publish.R} and {bf:python/src/dw_publish.py}.{p_end}
