{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_root##syntax"}{...}
{viewerjumpto "Description" "dw_root##description"}{...}
{viewerjumpto "Examples" "dw_root##examples"}{...}
{viewerjumpto "Stored results" "dw_root##stored_results"}{...}
{viewerjumpto "Author" "dw_root##author"}{...}

{title:Title}

{phang}
{bf:dw_root} {hline 2} The folder a kind of data lives in, for this session's mode

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_root} [{cmd:wrk}|{cmd:raw}|{cmd:meta}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_root} returns the root folder of a kind of data, read from the
globals the profile sets for the session's mode: {cmd:wrk} (the default) is
{cmd:$teamsWrkData}, {cmd:raw} is {cmd:$teamsRawData} and {cmd:meta} is
{cmd:$dwMetaData}. In a producer session these point at the canonical
deposit; in a reviewer session at the sandbox. An unset global gives an
empty {cmd:r(root)}; {help dw_resolve_path} stops instead.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_root wrk}{p_end}
{phang}{cmd:. display "`r(root)'"}{p_end}
{phang}{cmd:. dw_root raw}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(root)}}the root, or empty when its global is not set{p_end}
{synopt:{cmd:r(kind)}}wrk, raw or meta{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_root()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}: the same
behaviour, checked by the parity certificate.{p_end}
