{smcl}
{* *! version 2.0 29DEC2026}{...}

{title:Title}

{phang}
{bf:dw_api_cached} {hline 2} Removed in v0.21.0; use {helpb dw_api_fetch}.

{title:Description}

{pstd}
{cmd:dw_api_fetch} {it:api}{cmd:, fetchkey(}{it:key}{cmd:)} reads the frozen
copy, and in a reviewer session it never calls the API. A call to
{cmd:dw_api_cached} stops with error 199 and this advice.{p_end}

{title:Examples}

{pstd}
Write this:{p_end}

{phang}{cmd:. dw_api_fetch uis, fetchkey(uis_entrance_age_primary)}{p_end}

{pstd}
in place of {cmd:dw_api_cached uis uis_entrance_age_primary}.{p_end}

{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office).{p_end}
