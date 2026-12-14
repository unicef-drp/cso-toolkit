{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_profile_diff##syntax"}{...}
{viewerjumpto "Description" "dw_profile_diff##description"}{...}
{viewerjumpto "Examples" "dw_profile_diff##examples"}{...}
{viewerjumpto "Stored results" "dw_profile_diff##stored_results"}{...}
{viewerjumpto "Author" "dw_profile_diff##author"}{...}

{title:Title}

{phang}
{bf:dw_profile_diff} {hline 2} Profile where a dw_compare mismatch comes from.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_profile_diff} {cmd:,} {cmdab:cur:rent(}{it:file}{cmd:)} {cmdab:ref:erence(}{it:file}{cmd:)} {cmdab:id:vars(}{it:varlist}{cmd:)}
[{cmdab:val:uevars(}{it:varlist}{cmd:)} {cmd:tol(}{it:#}{cmd:)} {cmdab:num:ericvars(}{it:varlist}{cmd:)} {cmd:top(}{it:#}{cmd:)} {cmdab:rep:ort(}{it:file}{cmd:)} {cmdab:lab:el(}{it:string}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_profile_diff} turns a comparison into a short diagnosis, so
"36,334 changed" becomes "the column POP_COVERAGE, all regional aggregates,
a median relative drift of 0.01%". R and Python profile the frames their
{bf:dw_compare()} returned; Stata's {help dw_compare:dw_compare} returns no
frames, so {cmd:dw_profile_diff} takes the same files and options and runs
{cmd:dw_compare, diagnose}. See {help dw_compare:dw_compare} for the options
and for the profile's stored results ({cmd:r(diag_*)}), returned here with
the comparison's counts.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_profile_diff, current("new.dta") reference("deposit.dta") idvars(REF_AREA TIME_PERIOD) numericvars(OBS_VALUE)}{p_end}
{phang}{cmd:. matrix list r(diag_magnitude)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{pstd}
Those of {cmd:dw_compare, diagnose}: see {help dw_compare##returns:dw_compare}.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_profile_diff()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py},
lifted from DW-Production's .dw_diff_profile() (#111).{p_end}
