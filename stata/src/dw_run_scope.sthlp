{smcl}
{* *! version 1.0 26DEC2026}{...}
{viewerjumpto "Syntax" "dw_run_scope##syntax"}{...}
{viewerjumpto "Description" "dw_run_scope##description"}{...}
{viewerjumpto "Examples" "dw_run_scope##examples"}{...}
{viewerjumpto "Returns" "dw_run_scope##returns"}{...}
{viewerjumpto "See also" "dw_run_scope##seealso"}{...}
{viewerjumpto "Author" "dw_run_scope##author"}{...}

{title:Title}

{phang}
{bf:dw_run_scope} {hline 2} The sector, the domains and the indicator codes of the {cmd:dw_run} a step is part of.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_run_scope} [{cmd:,} {cmdab:ver:bose} {cmd:debug}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_run_scope} is the Stata sibling of R's {bf:dw_run_scope()}. A
step that serves several domains calls it to know which of them the run
asks for. Inside a run it returns the sector of the step's node in
{cmd:r(sector)}, the domains the run selected in {cmd:r(domain)} and the
codes the step is given in {cmd:r(indicator)}. An empty {cmd:r(domain)} or
{cmd:r(indicator)} means all.{p_end}

{pstd}
Outside a run (a step run by hand with {cmd:do}), the scope comes from
{bf:DW_SCOPE_DOMAINS} and {bf:DW_SCOPE_INDICATORS}, as in R: lists
separated by commas. Each is read from the Stata global of that name when
it is set, else from the environment variable. {cmd:r(sector)} is then
empty. The first time a set of values is read, a message says where the
scope came from.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}
In a step that serves several domains, run the part of each domain the
run asks for:{p_end}

{phang2}{cmd:. dw_run_scope}{p_end}
{phang2}{cmd:. display "sector: `r(sector)' | domains: `r(domain)' | codes: `r(indicator)'"}{p_end}
{phang2}{cmd:. local domains `"`r(domain)'"'}{p_end}
{phang2}{cmd:. if "`domains'" == "" | strpos(" `domains' ", " cm ") display "the cm part runs"}{p_end}

{pstd}
By hand, outside a run, for one domain:{p_end}

{phang2}{cmd:. global DW_SCOPE_DOMAINS "cm"}{p_end}
{phang2}{cmd:. dw_run_scope}{p_end}

{marker returns}{...}
{title:Returns}

{pstd}
{cmd:r(sector)} — the sector of the step's node; empty outside a run{break}
{cmd:r(domain)} — the domains, separated by spaces; empty for all{break}
{cmd:r(indicator)} — the codes, separated by spaces; empty for all{break}
{cmd:r(inside)} — 1 inside a run, 0 outside{p_end}

{marker seealso}{...}
{title:See also}

{phang}
{help dw_run:dw_run} — run any part of the pipeline from the run plan.{p_end}
{phang}
{help dw_run_indicators:dw_run_indicators} — the codes a step is asked for.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo. A port of R's {bf:dw_run_scope()}.{p_end}
