{smcl}
{* *! version 1.8 25DEC2026}{...}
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
{break}      {cmdab:diag:nose} {cmdab:num:ericvars(}{it:varlist}{cmd:)} {cmd:top(}{it:#}{cmd:)} ]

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
For a richer Markdown report (per-row diff tables, wiggle room, varlist
length controls), use the upstream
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
{bf:1e-8}), applied to every numeric variable. Strings are compared as in
R and Python: trimmed of every Unicode space (tabs, no-break spaces and
the others, as {help dw_use:dw_use} reads a cell of them as blank), with
{bf:""}, {bf:"NA"}, {bf:"N/A"}, {bf:"NULL"} and {bf:"."} read as one value
(#320).{p_end}

{phang}
{cmdab:report(}{it:string}{cmd:)} — optional path for a Markdown summary
file (row counts, changed rows and cells, per-column n_diff).{p_end}

{phang}
{cmdab:label(}{it:string}{cmd:)} — label printed in the summary header
and the Markdown report title (default {bf:dw_compare}).{p_end}

{phang}
{cmdab:diagnose} — profile where the mismatch comes from, as R's
{bf:dw_compare(diagnose = TRUE)} and {bf:dw_profile_diff()} do (#111): the
value columns that differ, most first; the drift of {cmd:numericvars()}
over the rows where each changed (absolute and relative quantiles 0.5,
0.9, 0.99 and the maximum, by linear interpolation; relative to the
reference value, missing where it is 0); and, for each id variable, the
values most common among the changed, added and removed rows. The profile
is printed with the summary, added to {cmd:report()} and returned in
{cmd:r(diag_*)}. {help dw_profile_diff:dw_profile_diff} runs it.{p_end}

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
