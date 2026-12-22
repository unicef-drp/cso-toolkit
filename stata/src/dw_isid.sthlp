{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_isid##syntax"}{...}
{viewerjumpto "Description" "dw_isid##description"}{...}
{viewerjumpto "Options" "dw_isid##options"}{...}
{viewerjumpto "Examples" "dw_isid##examples"}{...}
{viewerjumpto "Stored results" "dw_isid##stored_results"}{...}
{viewerjumpto "Author" "dw_isid##author"}{...}

{title:Title}

{phang}
{bf:dw_isid} {hline 2} Stop unless the keys identify every observation

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_isid} {it:keys} [{cmd:,} {cmd:where(}{it:label}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_isid} checks that {it:keys} identify every observation, as R's and
Python's {bf:dw_isid()} do, and stops with the {bf:[cso_toolkit.dw_isid]}
message, listing up to five duplicates, when they do not. It differs from
Stata's {help isid}:{p_end}

{p 8 12 2}- one observation with a missing key is accepted; two with the same missing key are duplicates (as {cmd:isid, missok} does);{p_end}
{p 8 12 2}- a key that is not a variable stops with the same message format (r(111));{p_end}
{p 8 12 2}- empty data passes.{p_end}

{pstd}
The sort order is kept. Keys may be abbreviated as in any varlist.{p_end}

{pstd}
{help dw_save} and {help dw_compare} check their {cmd:idvars()} with
{cmd:dw_isid}, so the three commands follow one rule, in Stata as in R and
Python.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:where(}{it:label}{cmd:)} labels the message, for instance with the file about to be written.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. clear}{p_end}
{phang}{cmd:. set obs 2}{p_end}
{phang}{cmd:. gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")}{p_end}
{phang}{cmd:. dw_isid REF_AREA}{p_end}
{phang}{cmd:. capture dw_isid REF_AREA TIME_PERIOD, where("ed/dw_ed_edu.csv")}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(n_dup)}}0 (the command stops when there are duplicates){p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_isid()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}: the same
behaviour, checked by the parity certificate.{p_end}
