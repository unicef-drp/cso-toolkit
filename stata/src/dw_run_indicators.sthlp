{smcl}
{* *! version 1.0 26DEC2026}{...}
{viewerjumpto "Syntax" "dw_run_indicators##syntax"}{...}
{viewerjumpto "Description" "dw_run_indicators##description"}{...}
{viewerjumpto "Examples" "dw_run_indicators##examples"}{...}
{viewerjumpto "Returns" "dw_run_indicators##returns"}{...}
{viewerjumpto "See also" "dw_run_indicators##seealso"}{...}
{viewerjumpto "Author" "dw_run_indicators##author"}{...}

{title:Title}

{phang}
{bf:dw_run_indicators} {hline 2} The indicator codes a step of a {cmd:dw_run} is asked for.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_run_indicators} [{cmd:,} {cmdab:ver:bose} {cmd:debug}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_run_indicators} is the Stata sibling of R's
{bf:dw_run_indicators()}. A step of a run calls it to know which
indicator codes to make. It returns them in {cmd:r(indicators)},
separated by spaces, and their number in {cmd:r(n)}.{p_end}

{pstd}
An empty {cmd:r(indicators)} means all: the step makes every code it
knows. That is what a step gets in a run of a whole sector or domain, and
what the command returns outside a run, so a step that is run by hand with
{cmd:do} makes everything.{p_end}

{pstd}
A node whose steps read the codes says {bf:selects: indicators} in the run
plan; {help dw_run:dw_run} then accepts
{cmd:dw_run, sector(}{it:name}{cmd:) indicator(}{it:codes}{cmd:)} for it
and keeps the comparison to the rows of those codes.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}
In a step, keep the rows of the codes the run asks for:{p_end}

{phang2}{cmd:. dw_run_indicators}{p_end}
{phang2}{cmd:. display r(n) " code(s): `r(indicators)'"}{p_end}
{phang2}{cmd:. if r(n) > 0 keep if strpos(" " + r(indicators) + " ", " " + INDICATOR + " ")}{p_end}

{marker returns}{...}
{title:Returns}

{pstd}
{cmd:r(indicators)} — the codes, separated by spaces; empty for all{break}
{cmd:r(n)} — their number; 0 for all{p_end}

{marker seealso}{...}
{title:See also}

{phang}
{help dw_run:dw_run} — run any part of the pipeline from the run plan.{p_end}
{phang}
{help dw_run_scope:dw_run_scope} — the sector, the domains and the codes of the run.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo. A port of R's {bf:dw_run_indicators()}.{p_end}
