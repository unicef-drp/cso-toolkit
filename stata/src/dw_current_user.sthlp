{smcl}
{* *! version 1.0 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_current_user##syntax"}{...}
{viewerjumpto "Description" "dw_current_user##description"}{...}
{viewerjumpto "Examples" "dw_current_user##examples"}{...}
{viewerjumpto "Stored results" "dw_current_user##stored_results"}{...}

{title:Title}

{phang}
{bf:dw_current_user} {hline 2} The name the toolkit records for you.

{marker syntax}{...}
{title:Syntax}

{p 8 16 2}
{cmd:dw_current_user}

{marker description}{...}
{title:Description}

{pstd}
The toolkit writes a name into the files it makes: the provenance record of
each output, the record of a download, the records of a run, the toolkit
manifest, reports and generated scripts. That name is your login unless you
choose another one.{p_end}

{pstd}
To choose one, add {cmd:dw_user_id} to your block of
{cmd:~/.config/user_config.yml}. {helpb dw_load_config}, which the project
profile runs, copies it into the global {cmd:CSO_USER_ID} when neither the
global nor the environment variable of that name is set. A value you set
yourself wins. Spaces around the value are dropped, and an empty value counts
as not set. Your login still selects your block in {cmd:user_config.yml} and
builds the paths.{p_end}

{pstd}
In a multi-producer project the guards of {helpb dw_save} compare this name.
After you set or change it, the first save over a file of yours may stop,
because the record holds your former name: check that the file is yours and
save once with {cmd:takeover}.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_current_user}{p_end}
{phang}{cmd:. global CSO_USER_ID "Data team"}{p_end}
{phang}{cmd:. dw_current_user}{p_end}
{phang}{cmd:. display r(user)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 12 tabbed}{...}
{p2col 5 12 16 2: Macros}{p_end}
{synopt:{cmd:r(user)}}the identity, or the login when none is set{p_end}

{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office).{p_end}
