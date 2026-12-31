{smcl}
{* *! version 1.10 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_compare##syntax"}{...}
{viewerjumpto "Description" "dw_compare##description"}{...}
{viewerjumpto "Options" "dw_compare##options"}{...}
{viewerjumpto "Examples" "dw_compare##examples"}{...}
{viewerjumpto "Returns" "dw_compare##returns"}{...}
{viewerjumpto "See also" "dw_compare##seealso"}{...}
{viewerjumpto "Author" "dw_compare##author"}{...}

{title:Title}

{phang}
{bf:dw_compare} {hline 2} Compare two Stata datasets on an id key, classify drift per column.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_compare} {cmd:,} {cmdab:cur:rent(}{it:string}{cmd:)} {cmdab:ref:erence(}{it:string}{cmd:)} {cmdab:id:vars(}{it:string}{cmd:)}
{break}    [ {cmdab:val:uevars(}{it:string}{cmd:)} {cmd:tol(}{it:#}{cmd:)} {cmdab:rep:ort(}{it:string}{cmd:)} {cmdab:lab:el(}{it:string}{cmd:)}
{break}      {cmdab:diag:nose} {cmdab:num:ericvars(}{it:varlist}{cmd:)} {cmd:top(}{it:#}{cmd:)}
{break}      {cmdab:unit:var(}{it:varname}{cmd:)} {cmdab:base:units(}{it:string}{cmd:)} {cmdab:group:var(}{it:varname}{cmd:)} {cmdab:level:names(}{it:string}{cmd:)} {cmdab:maxl:ines(}{it:#}{cmd:)}
{break}      {cmdab:norefr:esh} {cmdab:refs:ource(}{it:string}{cmd:)} ]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_compare} is the Stata sibling of the R {bf:dw_compare()} helper.
Given two {bf:.dta} files and a set of id columns, it merges them on
the id key and classifies each value column as identical,
numerically-equivalent within {bf:tol()}, or different.{p_end}

{pstd}
The summary reports five counts:{p_end}
{phang}
  - {bf:added}: id present in {it:current}, absent in {it:reference}.{p_end}
{phang}
  - {bf:removed}: id present in {it:reference}, absent in {it:current}.{p_end}
{phang}
  - {bf:common}: id present in both — eligible for value comparison.{p_end}
{phang}
  - {bf:changed rows}: common rows with at least one changed value, the count R and Python report ({bf:r(n_changed_rows)}).{p_end}
{phang}
  - {bf:changed cells}: total cell-level drift across the common rows ({bf:r(n_changed)}).{p_end}

{pstd}
{cmd:report()} writes the detailed report, a Markdown file with the same
text, byte for byte, as R's and Python's {bf:dw_compare(report = TRUE)}:
the counts; the columns that differ; the changes of each numeric column
by size, relative to the reference value; and, with {cmd:unitvar()}, every
unit that has a changed, added or removed row, with its number of rows and
its median and largest change. {cmd:baseunits()} splits the units in two
levels (countries and the aggregates made from them, for example), so that
a reader sees at once whether the underlying numbers moved or only the
aggregates. Below its title, a header says who produced the reference and
when, in which language and with which version of the toolkit, read from
the record beside the file ({bf:not recorded} without one); in a reviewer's
session, who reviewed it and when; and the mode. The rest holds no date,
path or user name: two runs on the same data write the same lines.{p_end}

{pstd}
For per-row diff tables, wiggle room and varlist
length controls, use the upstream
{browse "https://github.com/worldbank/EduAnalyticsToolkit":comparefiles}
command directly. {cmd:dw_compare} is sized for the cso-toolkit IO
contract (publication-gate sized), not for full editorial diffs.{p_end}

{marker options}{...}
{title:Options}

{phang}
{cmdab:current(}{it:string}{cmd:)} — path to the new/current dataset
({bf:.dta} extension optional).{p_end}

{phang}
{cmdab:reference(}{it:string}{cmd:)} — path to the prior/canonical dataset.{p_end}

{phang}
{cmdab:idvars(}{it:string}{cmd:)} — variables that uniquely identify a
row in {bf:both} datasets. {help dw_isid} checks them on each side, as R's
and Python's {bf:dw_compare()} do: one observation with a missing key is
accepted, two with the same missing key are duplicates, and a non-unique
key stops the compare.{p_end}

{phang}
{cmdab:valuevars(}{it:string}{cmd:)} — variables to compare. If omitted,
all non-id columns common to both files are compared.{p_end}

{phang}
{cmd:tol(}{it:#}{cmd:)} — numeric tolerance for value differences (default
{bf:1e-5}, as in R and Python), applied to every numeric variable. Strings are compared as in
R and Python: trimmed of every Unicode space (tabs, no-break spaces and
the others, as {help dw_use:dw_use} reads a cell of them as blank), with
{bf:""}, {bf:"NA"}, {bf:"N/A"}, {bf:"NULL"} and {bf:"."} read as one value
(#320).{p_end}

{phang}
{cmdab:report(}{it:string}{cmd:)} — optional path for the detailed
report, a Markdown file: the counts of rows (in the reference, in the
current data, same, changed, added, removed), the columns that differ
with their changed rows, and the changes of each numeric column by size
(under 0.01%, 0.01% to 0.1%, 0.1% to 1%, 1% to 10%, 10% and over, not
measured where the reference is 0 or missing). Its folder must exist
({help dw_mkdir:dw_mkdir} creates one). With {cmd:diagnose}, the
profile is written beside it, as {it:report}{bf:_profile.txt}.{p_end}

{phang}
{cmdab:unitvar(}{it:varname}{cmd:)} — with {cmd:report()}, the id variable
that names the unit of a row ({bf:REF_AREA}, for example). The report then
lists every unit with a row that differs: its status (changed, added,
removed), its rows, and the median and largest change of the first numeric
column, relative to the reference value.{p_end}

{phang}
{cmdab:baseunits(}{it:string}{cmd:)} — with {cmd:unitvar()}, the codes of
the base units (the countries). The units listed are the first level, all
others the second (the aggregates), and the report gives the counts and
the units that differ for each level.{p_end}

{phang}
{cmdab:groupvar(}{it:varname}{cmd:)} — with {cmd:unitvar()}, a second id
variable ({bf:INDICATOR}, for example): the report adds a table of the
units that differ by this variable.{p_end}

{phang}
{cmdab:levelnames(}{it:string}{cmd:)} — the names of the two levels
(default {bf:units aggregates}), as in {cmd:levelnames(countries aggregates)}.
Without {cmd:baseunits()} only the first is used.{p_end}

{phang}
{cmdab:maxlines(}{it:#}{cmd:)} — the most lines a table of units shows
(default 1000); a table that is cut says so.{p_end}

{phang}
{cmdab:norefresh} — with {cmd:report()}, keep a report that is there, and
the profile beside it, and say so. The comparison is made and returned
either way. By default the report is written again.{p_end}

{phang}
{cmdab:refsource(}{it:string}{cmd:)} — with {cmd:report()}, the file that
{cmd:reference()} was made from, when it is a {bf:.dta} copy of a deposit
in another format: the header reads the record of this file.{p_end}

{phang}
{cmdab:label(}{it:string}{cmd:)} — label printed in the summary header
and the Markdown report title (default {bf:compare}, as in R and Python).{p_end}

{phang}
{cmdab:diagnose} — profile where the mismatch comes from, as R's
{bf:dw_compare(diagnose = TRUE)} and {bf:dw_profile_diff()} do (#111): the
value columns that differ, most first; the drift of {cmd:numericvars()}
over the rows where each changed (absolute and relative quantiles 0.5,
0.9, 0.99 and the maximum, by linear interpolation; relative to the
reference value, missing where it is 0); and, for each id variable, the
values most common among the changed, added and removed rows. The profile
is printed with the summary, written beside the {cmd:report()} file and
returned in {cmd:r(diag_*)}. {help dw_profile_diff:dw_profile_diff} runs it.{p_end}

{phang}
{cmdab:numericvars(}{it:varlist}{cmd:)} — with {cmd:diagnose}, the value
columns whose drift is measured, as R's {bf:numeric_value_cols}; a string
column is read as numbers. Omitted, no drift is measured.{p_end}

{phang}
{cmd:top(}{it:#}{cmd:)} — with {cmd:diagnose}, how many values of each id
variable to list (default 5), most common first, ties in alphabetical
order.{p_end}

{marker examples}{...}
{title:Examples}

{phang}
Compare a fresh production run against the canonical deposit:{p_end}
{phang2}
{cmd:. dw_compare, current("$wrkdir/dw_ws.dta") ///}
{break}{cmd:    reference("$teamsWrkDataCanonical/ws/dw_ws.dta") ///}
{break}{cmd:    idvars(REF_AREA INDICATOR TIME_PERIOD) ///}
{break}{cmd:    valuevars(OBS_VALUE DATA_SOURCE) tol(1e-5) ///}
{break}{cmd:    label("ws prod vs canonical") ///}
{break}{cmd:    report("$tempdir/ws_compare.md")}
{p_end}

{phang}
The same, with the countries apart from the aggregates, by indicator
({bf:$countries} holds the country codes):{p_end}
{phang2}
{cmd:. dw_compare, current("$wrkdir/dw_ws.dta") ///}
{break}{cmd:    reference("$teamsWrkDataCanonical/ws/dw_ws.dta") ///}
{break}{cmd:    idvars(REF_AREA INDICATOR TIME_PERIOD) tol(1e-5) ///}
{break}{cmd:    report("$tempdir/ws_compare.md") unitvar(REF_AREA) ///}
{break}{cmd:    baseunits($countries) groupvar(INDICATOR) ///}
{break}{cmd:    levelnames(countries aggregates)}
{p_end}

{pstd}
{cmd:dw_compare} stops (error 198) when {cmd:current()} and
{cmd:reference()} name the same file: the comparison could only report no
change (#111).{p_end}

{pstd}
It also stops, with a message that says what to fix, when the
{cmd:current()} file is missing (error 601), when a file is a folder
(error 603) or does not read as a Stata dataset, such as a zero-byte or
damaged {cmd:.dta} (the error {cmd:describe} gives, 610 for those), when
an id variable is missing from either file or
a {cmd:valuevars()} column from either file (error 198), when
{cmd:idvars()} do not identify the rows of either file uniquely (error
459), and when the files share no column besides {cmd:idvars()} (error
198). A column in one file only is not compared; it is listed in the
summary and returned in {cmd:r(col_only_ref)} or {cmd:r(col_only_cur)}.{p_end}

{pstd}
A file with no rows is compared, with a warning, as in R and Python: an
empty reference is treated as a first deposit, so every current row
reports as added; an empty current reports every reference row as
removed. A missing {cmd:reference()} file is a first deposit too, compared
as an empty file with the current file's columns; the warning names the
path (#320). Only a missing reference is: one that exists but cannot be
read stops, as above, since treating it as a first deposit would report
every current row as added.{p_end}

{marker returns}{...}
{title:Returns}

{pstd}
{cmd:r(n_ref)}     — row count of reference{break}
{cmd:r(n_cur)}     — row count of current{break}
{cmd:r(n_added)}   — rows in current, not in reference{break}
{cmd:r(n_removed)} — rows in reference, not in current{break}
{cmd:r(n_common)}  — rows in both{break}
{cmd:r(n_changed_rows)} — common rows with at least one differing value,
as R and Python count changed rows{break}
{cmd:r(n_changed)} — total cells differing on common rows{break}
{cmd:r(col_changed)}   — columns with at least one diff{break}
{cmd:r(col_identical)} — columns with zero diffs{break}
{cmd:r(col_only_ref)}  — columns in reference only (not compared){break}
{cmd:r(col_only_cur)}  — columns in current only (not compared){p_end}

{pstd}
With {cmd:diagnose}, also:{p_end}

{pstd}
{cmd:r(diag_columns)}, {cmd:r(diag_columns_n)} — the value columns that differ, most first, and their counts of changed rows{break}
{cmd:r(diag_magnitude)} — a matrix, one row per {cmd:numericvars()} column that differs, columns {bf:abs_q50 abs_q90 abs_q99 abs_max rel_q50 rel_q90 rel_q99 rel_max}{break}
{cmd:r(diag_keys)} — the id variables; the {it:i}-th is described by:{break}
{cmd:r(diag_changed_}{it:i}{cmd:)}, {cmd:r(diag_changed_n_}{it:i}{cmd:)}, {cmd:r(diag_changed_pct_}{it:i}{cmd:)} — its most common values among the changed rows, their counts and percentages{break}
{cmd:r(diag_added_}{it:i}{cmd:)}, {cmd:r(diag_added_n_}{it:i}{cmd:)} — the same among the added rows{break}
{cmd:r(diag_removed_}{it:i}{cmd:)}, {cmd:r(diag_removed_n_}{it:i}{cmd:)} — the same among the removed rows{break}
{cmd:r(diag_nlines)}, {cmd:r(diag_line1)} ... — the profile as printed{p_end}
{pstd}
A value with spaces is listed in double quotes.{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker seealso}{...}
{title:See also}

{phang}
{help dw_save:dw_save} — the IO contract writer this helper validates against.{p_end}
{phang}
{help dw_profile_diff:dw_profile_diff} — the profile alone ({cmd:dw_compare, diagnose}).{p_end}
{phang}
{help dw_provenance_diff:dw_provenance_diff} — did a new run reproduce the previous one, from the sidecars.{p_end}
{phang}
{help dw_mkdir:dw_mkdir} — recursive mkdir, for staging compare-report output folders.{p_end}
{phang}
{browse "https://github.com/worldbank/EduAnalyticsToolkit":comparefiles} — the full upstream EduAnalyticsToolkit command (richer Markdown report).{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (port).{p_end}
{pstd}
Original {bf:comparefiles} / {bf:edukit_comparefiles} by
Kristoffer Bjärkefur, World Bank EduAnalyticsToolkit.{p_end}
