{smcl}
{* *! version 1.0 14DEC2026}{...}
{viewerjumpto "Syntax" "dw_create_sector_script##syntax"}{...}
{viewerjumpto "Description" "dw_create_sector_script##description"}{...}
{viewerjumpto "Options" "dw_create_sector_script##options"}{...}
{viewerjumpto "Examples" "dw_create_sector_script##examples"}{...}
{viewerjumpto "Stored results" "dw_create_sector_script##stored_results"}{...}
{viewerjumpto "Author" "dw_create_sector_script##author"}{...}

{title:Title}

{phang}
{bf:dw_create_sector_script} {hline 2} Write a sector run-script template (a do-file)

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_create_sector_script} {cmd:"}{it:sector name}{cmd:"} {it:code}
[{cmd:,} {cmdab:base:dir(}{it:folder}{cmd:)} {cmdab:profilen:ame(}{it:global}{cmd:)}
{cmdab:profilef:ile(}{it:file}{cmd:)} {cmdab:input:subpath(}{it:parts}{cmd:)}
{cmdab:output:subpath(}{it:parts}{cmd:)} {cmdab:over:write}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_create_sector_script} writes {it:basedir}{bf:/}{it:code}{bf:/00_run_}{it:code}{bf:.do},
a prefilled run script for one sector of a data-warehouse pipeline. As R's
{bf:dw_create_sector_script()} writes {bf:00_run_}{it:code}{bf:.R} and
Python's writes {bf:00_run_}{it:code}{bf:.py}, Stata writes a do-file with
the same parts:{p_end}

{phang2}0. Profile verification: the do-file stops (r(198)) unless the global
{cmd:profilename()} is set, telling you to run {cmd:profilefile()}. A
fallback {cmd:log_message} prints a time stamp when the profile defines
none, and {bf:$errorOccurred} starts at 0.{p_end}
{phang2}1. Logging: {cmd:log_message} marks the start and keeps the start time.{p_end}
{phang2}2. The sector block, under {cmd:capture noisily}: the locals
{bf:input_folder} and {bf:output_folder} under {bf:$projectFolder} (the
code is appended to each subpath), {helpb dw_mkdir} for the output folder,
commented placeholders for loading, processing and exporting, and the
duration. On an error it sets {bf:$errorOccurred} to 1 and logs the
return code.{p_end}

{pstd}
The script's header names the sector ({it:sector name} {bf:Run Script}),
the file, the author (USERNAME) and the time. It stops with the
{bf:[cso_toolkit.dw_create_sector_script]} envelope when the script
already exists, unless {cmd:overwrite}.{p_end}

{marker options}{...}
{title:Options}

{phang}
{cmd:basedir()} is the folder under which {it:code}{bf:/00_run_}{it:code}{bf:.do}
is written; the working folder by default. {helpb create_dw_sector_script}
passes DW-Production's {bf:01_dw_prep/012_codes}.{p_end}

{phang}
{cmd:profilename()} is the global the script requires before it runs;
{bf:projectFolder} by default, which the script also builds its paths
from, so the check and the paths share one source of truth (as in R).{p_end}

{phang}
{cmd:profilefile()} is the profile the error message tells you to run;
{bf:profile_DW-Production.do} by default.{p_end}

{phang}
{cmd:inputsubpath()} and {cmd:outputsubpath()} are the folder parts,
relative to {bf:$projectFolder}, of the sector's input and output folders,
separated by spaces; {bf:01_dw_prep 011_rawdata} and
{bf:01_dw_prep 013_wrkdata} by default.{p_end}

{phang}
{cmd:overwrite} replaces an existing script.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_create_sector_script "WASH" ws, basedir("$tempdir/sectors")}{p_end}
{phang}{cmd:. display "`r(path)'"}{p_end}
{phang}{cmd:. dw_create_sector_script "Nutrition" nt, basedir("$tempdir/sectors") inputsubpath(in raw) outputsubpath(out)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 20 tabbed}{...}
{synopt:{cmd:r(path)}}the do-file written{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_create_sector_script()} in {bf:r/R/create_sector_script.R} and
{bf:python/src/create_sector_script.py}. See also
{helpb create_dw_sector_script}, {helpb create_official_stats_project}.{p_end}
