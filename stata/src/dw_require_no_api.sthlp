{smcl}
{* *! version 1.1 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_require_no_api##syntax"}{...}
{viewerjumpto "Description" "dw_require_no_api##description"}{...}
{viewerjumpto "Options" "dw_require_no_api##options"}{...}
{viewerjumpto "Examples" "dw_require_no_api##examples"}{...}
{viewerjumpto "Returns" "dw_require_no_api##returns"}{...}
{viewerjumpto "Author" "dw_require_no_api##author"}{...}

{title:Title}

{phang}
{bf:dw_require_no_api} {hline 2} Stop before a live API call unless this is a producer's session.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_require_no_api} [ {cmd:,} {cmdab:con:text(}{it:string}{cmd:)} ]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_require_no_api} returns only in a session that may call an API:
{bf:$dw_mode} is {bf:producer} and {bf:$dw_apis_allowed} is {bf:true}, as the
profile sets them. In any other session it stops with error 459 and the
toolkit's message: a reviewer's, a publisher's, one with no mode set, and one where a script
switched live calls off with {cmd:global dw_apis_allowed "false"}. An unknown
mode stops with error 198.{p_end}

{pstd}
{helpb dw_api_fetch} follows the same rule when it is about to call an API. This
command is for a network call the toolkit does not make, such as a direct
download: call it just before.{p_end}

{marker options}{...}
{title:Options}

{phang}
{cmdab:context(}{it:string}{cmd:)} -- optional label included in the
error message so the failing call site is easy to find in a long
session log (typically the sector + script stub, e.g.
{cmd:context("ed/06_pull_uis")}).{p_end}

{marker examples}{...}
{title:Examples}

{phang}
Generic preflight at the top of an API-fetcher script:{p_end}
{phang2}
{cmd:. dw_require_no_api , context("ed/06_pull_uis")}{p_end}

{phang}
Inside a wrapper that decides between cache and live fetch:{p_end}
{phang2}
{cmd:. capture confirm file "`cache_path'"}{p_end}
{phang2}
{cmd:. if _rc != 0 {c -(}}{p_end}
{phang2}
{cmd:.     dw_require_no_api , context("`sector'/live_fetch")}{p_end}
{phang2}
{cmd:.     // ... live API call goes here ...}{p_end}
{phang2}
{cmd:. {c )-}}{p_end}

{marker returns}{...}
{title:Returns}

{pstd}
{cmd:r(dw_mode)} -- session mode at the time of the check{break}
{cmd:r(context)} -- the {bf:context()} argument if supplied{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Data & Analytics, Office of Strategy and Evidence).
Same behaviour as {bf:dw_require_no_api()} in R and Python.{p_end}
