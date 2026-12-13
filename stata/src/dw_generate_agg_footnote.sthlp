{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_generate_agg_footnote##syntax"}{...}
{viewerjumpto "Description" "dw_generate_agg_footnote##description"}{...}
{viewerjumpto "Options" "dw_generate_agg_footnote##options"}{...}
{viewerjumpto "Examples" "dw_generate_agg_footnote##examples"}{...}
{viewerjumpto "Stored results" "dw_generate_agg_footnote##stored_results"}{...}
{viewerjumpto "Author" "dw_generate_agg_footnote##author"}{...}

{title:Title}

{phang}
{bf:dw_generate_agg_footnote} {hline 2} The footnote of an aggregate

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_generate_agg_footnote} {cmd:,} {cmd:countrycoverage(}{it:#}{cmd:)} {cmd:totalcountries(}{it:#}{cmd:)} {cmd:popcoverage(}{it:#}{cmd:)} [{cmd:startyear(}{it:#}{cmd:)} {cmd:endyear(}{it:#}{cmd:)} {cmd:exemptions(}{it:codes}{cmd:)} {cmd:exclusions(}{it:codes}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_generate_agg_footnote} returns in {cmd:r(footnote)} the same text as R's and Python's {bf:dw_generate_agg_footnote()}:{p_end}

{p 8 12 2}- {it:n}/{it:total} countries ({it:pct} % population coverage), with {it:pct} the population coverage times 100 rounded half to even (62.5 gives 62), as R and Python round; Stata's {help round()} rounds half away from zero;{p_end}
{p 8 12 2}- with both years, the text starts {it:Based on latest estimates from start to end.};{p_end}
{p 8 12 2}- a non-empty list of exemptions or exclusions adds {it:. Exemptions: A, B} or {it:. Exclusions: C}.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:countrycoverage(}{it:#}{cmd:)} the number of countries with data.{p_end}

{phang}{cmd:totalcountries(}{it:#}{cmd:)} the number of countries in the group.{p_end}

{phang}{cmd:popcoverage(}{it:#}{cmd:)} the population coverage as a fraction (0.87).{p_end}

{phang}{cmd:startyear(}{it:#}{cmd:)}, {cmd:endyear(}{it:#}{cmd:)} the window; the prefix appears only with both.{p_end}

{phang}{cmd:exemptions(}{it:codes}{cmd:)}, {cmd:exclusions(}{it:codes}{cmd:)} the countries kept outside the window and those dropped.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_generate_agg_footnote, countrycoverage(42) totalcountries(54) popcoverage(0.87) startyear(2018) endyear(2023)}{p_end}
{phang}{cmd:. display r(footnote)}{p_end}
{phang}{cmd:. dw_generate_agg_footnote, countrycoverage(42) totalcountries(54) popcoverage(0.87) exemptions(AAA) exclusions(BBB CCC)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(footnote)}}the text{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_generate_agg_footnote()} in {bf:r/R/aggregate_data_v2.R} and {bf:python/src/aggregate_data.py}: the same
behaviour, checked by the parity certificate.{p_end}
