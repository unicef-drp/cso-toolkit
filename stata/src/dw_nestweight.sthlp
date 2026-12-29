{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_nestweight##syntax"}{...}
{viewerjumpto "Description" "dw_nestweight##description"}{...}
{viewerjumpto "Options" "dw_nestweight##options"}{...}
{viewerjumpto "Examples" "dw_nestweight##examples"}{...}
{viewerjumpto "Stored results" "dw_nestweight##stored_results"}{...}
{viewerjumpto "Author" "dw_nestweight##author"}{...}

{title:Title}

{phang}
{bf:dw_nestweight} {hline 2} Move each stratum's weight onto its observed rows

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_nestweight} {it:value} {cmd:,} {cmd:by(}{it:stratum}{cmd:)} [{cmd:weight(}{it:var}{cmd:)} {cmd:newweight(}{it:name}{cmd:)} {cmd:only(}{it:exp}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_nestweight} adds a weight that moves each stratum's weight onto the rows where {it:value} is observed, as R's and Python's {bf:dw_nestweight()} do (a port of the World Bank EduAnalyticsToolkit's {bf:edukit_nestweight}, by Diana Goldemberg). Within each stratum, the scale is the sum of the weights of all rows over the sum of the weights of the eligible rows; the new weight is weight x scale on an eligible row and 0 elsewhere, so each stratum keeps its total.{p_end}

{pstd}
A row is eligible when {it:value} is not missing, its weight is not missing, its stratum is not missing and, with {cmd:only()}, the expression is true. A stratum with no eligible weight, a missing stratum (with a warning) and a missing weight all give 0. {it:value} may be text; the weight must be numeric. The sort order is kept.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:by(}{it:stratum}{cmd:)} the stratum variable.{p_end}

{phang}{cmd:weight(}{it:var}{cmd:)} the original weight; default 1 on every row.{p_end}

{phang}{cmd:newweight(}{it:name}{cmd:)} the new variable; default {cmd:weight_adj}. An existing variable of that name is replaced, as in R and Python.{p_end}

{phang}{cmd:only(}{it:exp}{cmd:)} only rows where the expression is true are eligible, e.g. the respondents who were asked the question.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. clear}{p_end}
{phang}{cmd:. set obs 5}{p_end}
{phang}{cmd:. gen str2 stratum = word("s1 s1 s1 s2 s2", _n)}{p_end}
{phang}{cmd:. gen stunting = real(word("1 . 0 1 0", _n))}{p_end}
{phang}{cmd:. gen w = real(word("2 1 1 1 3", _n))}{p_end}
{phang}{cmd:. dw_nestweight stunting, by(stratum) weight(w) newweight(w_adj)}{p_end}
{phang}{cmd:. list}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(n_strata)}}strata with a value{p_end}
{synopt:{cmd:r(n_eligible)}}eligible rows{p_end}
{synopt:{cmd:r(N)}}rows{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_nestweight()} in {bf:r/R/dw_nestweight.R} and {bf:python/src/dw_nestweight.py}: the same
behaviour, checked by the parity certificate.{p_end}
