{smcl}
{* *! version 1.0 14DEC2026}{...}
{viewerjumpto "Syntax" "create_dw_sector_script##syntax"}{...}
{viewerjumpto "Description" "create_dw_sector_script##description"}{...}
{viewerjumpto "Examples" "create_dw_sector_script##examples"}{...}
{viewerjumpto "Stored results" "create_dw_sector_script##stored_results"}{...}
{viewerjumpto "Author" "create_dw_sector_script##author"}{...}

{title:Title}

{phang}
{bf:create_dw_sector_script} {hline 2} Write a sector run-script template with DW-Production's conventions

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:create_dw_sector_script} {cmd:"}{it:sector name}{cmd:"} {it:code}
[{cmd:,} {cmdab:project:root(}{it:folder}{cmd:)} {cmdab:over:write}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:create_dw_sector_script} is {helpb dw_create_sector_script} with
DW-Production's layout filled in: the do-file lands at
{it:projectroot}{bf:/01_dw_prep/012_codes/}{it:code}{bf:/00_run_}{it:code}{bf:.do},
its input folder is {bf:$projectFolder/01_dw_prep/011_rawdata/}{it:code}
and its output folder {bf:$projectFolder/01_dw_prep/013_wrkdata/}{it:code}.
The script requires the global {bf:projectFolder} and points at
{bf:profile_DW-Production.do}. {cmd:projectroot()} is the working folder by
default (run it from the repository root).{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. create_dw_sector_script "WASH" ws, projectroot("$tempdir/dw")}{p_end}
{phang}{cmd:. display "`r(path)'"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 20 tabbed}{...}
{synopt:{cmd:r(path)}}the do-file written{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:create_dw_sector_script()} in {bf:r/R/create_sector_script.R} and
{bf:python/src/create_sector_script.py}. See also
{helpb dw_create_sector_script}, {helpb create_official_stats_project}.{p_end}
