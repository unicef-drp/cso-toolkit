{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_default_unicef_allowlist##syntax"}{...}
{viewerjumpto "Description" "dw_default_unicef_allowlist##description"}{...}
{viewerjumpto "Examples" "dw_default_unicef_allowlist##examples"}{...}
{viewerjumpto "Stored results" "dw_default_unicef_allowlist##stored_results"}{...}
{viewerjumpto "Author" "dw_default_unicef_allowlist##author"}{...}

{title:Title}

{phang}
{bf:dw_default_unicef_allowlist} {hline 2} The default remote-URL freeze allowlist.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_default_unicef_allowlist} [{cmd:,} {cmd:set}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_default_unicef_allowlist} returns the two patterns that match
unicef-drp GitHub URLs over https:{p_end}

{phang2}{bf:^https://raw\.githubusercontent\.com/unicef-drp/}{p_end}
{phang2}{bf:^https://github\.com/unicef-drp/}{p_end}

{pstd}
{helpb dw_use} reads a URL only when it matches a pattern in
{bf:$dw_url_allowlist}, a list of quoted regular expressions; an empty
list reads no URL. {cmd:set} puts the two patterns in
{bf:$dw_url_allowlist}, replacing it; add a quoted pattern after it to
allow another source. See {help dw_use##remote:Remote URLs} for the
freeze itself.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_default_unicef_allowlist, set}{p_end}
{phang}{cmd:. global dw_url_allowlist `"$dw_url_allowlist "^https://raw\.githubusercontent\.com/my-org/""'}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(patterns)}}the two patterns, each in double quotes{p_end}
{synopt:{cmd:r(pattern1)}, {cmd:r(pattern2)}}each pattern{p_end}
{synopt:{cmd:r(n)}}2{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_default_unicef_allowlist()} in {bf:r/R/dw_io.R} and
{bf:python/src/dw_io.py}.{p_end}
