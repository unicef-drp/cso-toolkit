{smcl}
{* *! version 1.1 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_process_all_csv_files##syntax"}{...}
{viewerjumpto "Description" "dw_process_all_csv_files##description"}{...}
{viewerjumpto "Examples" "dw_process_all_csv_files##examples"}{...}
{viewerjumpto "Stored results" "dw_process_all_csv_files##stored_results"}{...}
{viewerjumpto "Author" "dw_process_all_csv_files##author"}{...}

{title:Title}

{phang}
{bf:dw_process_all_csv_files} {hline 2} Write a Markdown report for every CSV in a folder.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_process_all_csv_files} {it:"folder"}{cmd:,} {opt country(name)} {opt year(name)}
{opt indicator(name)} {opt value(name)} [{opt out:putpath(folder)} {opt norefr:esh}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_process_all_csv_files} lists the {bf:.csv} files in {it:folder}
(not its subfolders), sorted by name, and runs
{help dw_generate_markdown_report} on each with the same options. A
missing folder stops with error 601.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_process_all_csv_files "$tempdir/review/data", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE) outputpath("$tempdir/review/reports")}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(n)}}the number of reports written or kept{p_end}
{synopt:{cmd:r(files)}}their paths{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_process_all_csv_files()} in {bf:r/R/generate_markdown_report.R} and
{bf:python/src/generate_markdown_report.py}.{p_end}
