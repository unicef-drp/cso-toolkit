{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_toolkit_version##syntax"}{...}
{viewerjumpto "Description" "dw_toolkit_version##description"}{...}
{viewerjumpto "Examples" "dw_toolkit_version##examples"}{...}
{viewerjumpto "Stored results" "dw_toolkit_version##stored_results"}{...}
{viewerjumpto "Author" "dw_toolkit_version##author"}{...}

{title:Title}

{phang}
{bf:dw_toolkit_version} {hline 2} The cso-toolkit release these commands come from

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_toolkit_version}

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_toolkit_version} displays and returns the cso-toolkit release the
installed Stata commands belong to, the same release R's and Python's
{bf:dw_toolkit_version()} return. Record it with a result, so the result can
be traced to the toolkit that made it. The release is stamped by hand in
{bf:dw_toolkit_version.ado} and in the package file {bf:cso_toolkit.pkg}; a
check in the repository keeps both equal to R's and Python's.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_toolkit_version}{p_end}
{phang}{cmd:. display "made with cso-toolkit `r(version)'"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(version)}}the release, e.g. 0.15.0{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_toolkit_version()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}: the same
behaviour, checked by the parity certificate.{p_end}
