{smcl}
{* *! version 1.1 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_generate_markdown_report##syntax"}{...}
{viewerjumpto "Description" "dw_generate_markdown_report##description"}{...}
{viewerjumpto "Examples" "dw_generate_markdown_report##examples"}{...}
{viewerjumpto "Stored results" "dw_generate_markdown_report##stored_results"}{...}
{viewerjumpto "Author" "dw_generate_markdown_report##author"}{...}

{title:Title}

{phang}
{bf:dw_generate_markdown_report} {hline 2} Write a descriptive-statistics Markdown report of one CSV.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_generate_markdown_report} {it:"file.csv"}{cmd:,} {opt country(name)} {opt year(name)}
{opt indicator(name)} {opt value(name)} [{opt out:putpath(folder)} {opt norefr:esh}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_generate_markdown_report} reads the CSV and writes
{it:file}{bf:.md} in {opt outputpath()} (created if missing; the working
directory by default). The report holds:{p_end}

{phang2}- a general preamble: the file name, the date and time, the user,
the number of observations, of unique countries, years and indicators (or
{bf:N/A} when the column is absent) and of variables;{p_end}
{phang2}- a variable table: each column's type ({bf:Numeric} or
{bf:String}), its number of unique cases, and the mean, SD, minimum and
maximum of a numeric column;{p_end}
{phang2}- for each of {opt country()}, {opt year()} and {opt indicator()}
that the file holds, the {opt value()} column summarised by its groups: N,
mean, SD, minimum and maximum.{p_end}

{pstd}
Below the title, a header says who produced the CSV and when, in which
language and with which version of the toolkit, read from the record
{help dw_save} writes beside the file ({bf:not recorded} without one); in a
reviewer's session, who reviewed it and when; and the mode.{p_end}

{pstd}
The report is written again each time. With {opt norefresh} a report that
is there is kept, and the command says so.{p_end}

{pstd}
The statistics print as in R and Python: two decimals with a thousands
separator, three significant digits below 1, blank for a missing value and
for the SD of one value; noise below 1e-9 of the largest absolute value
prints as 0. A missing value is not a unique case; a summary's N counts
the non-missing values, and text in the value column ({bf:<5}) is missing
there. An absent {opt value()} column skips the summaries with a warning.
The column names are case-sensitive. The data in memory are kept.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_generate_markdown_report "$tempdir/review/data/ed_rates.csv", country(REF_AREA) year(TIME_PERIOD) indicator(INDICATOR) value(OBS_VALUE) outputpath("$tempdir/review/reports")}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(file)}}the report written, or kept{p_end}
{synopt:{cmd:r(N)}, {cmd:r(k)}}the CSV's observations and variables; not with a kept report{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_generate_markdown_report()} in {bf:r/R/generate_markdown_report.R}
and {bf:python/src/generate_markdown_report.py}. See also
{help dw_process_all_csv_files}.{p_end}
