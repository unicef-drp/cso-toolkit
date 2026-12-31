{smcl}
{* *! version 2.0 31DEC2026}{...}
{viewerjumpto "Syntax" "dw_pop##syntax"}{...}
{viewerjumpto "Description" "dw_pop##description"}{...}
{viewerjumpto "Options" "dw_pop##options"}{...}
{viewerjumpto "Notes and warnings" "dw_pop##warnings"}{...}
{viewerjumpto "Examples" "dw_pop##examples"}{...}
{viewerjumpto "Stored results" "dw_pop##stored_results"}{...}
{viewerjumpto "Author" "dw_pop##author"}{...}

{title:Title}

{phang}
{bf:dw_pop} {hline 2} Population by country, from the UN or the World Bank

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_pop} [{cmd:,} {cmdab:sou:rce(}{cmd:un}|{cmd:wb}{cmd:)}
{cmdab:typ:e(}{it:types}{cmd:)}
{cmdab:scen:ario(}{it:names}{cmd:)}
{cmd:year(}{it:numlist}{cmd:)}
{cmd:age(}{it:ranges}{cmd:)}
{cmd:sex(}{it:codes}{cmd:)}
{cmdab:count:ries(}{it:codes}{cmd:)}
{cmdab:over:write}
{cmdab:ind:icator(}{it:string}{cmd:)}
{cmdab:fetch:key(}{it:string}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_pop} replaces the data in memory with the population of each country: a
denominator for a rate, or a weight for a regional average. The default source
is the UN Population Division, by age and sex, as estimates or projections.
{cmd:source(wb)} gives the World Bank's total population, the only source up to
v0.24.0.{p_end}

{pstd}
The variables are {cmd:REF_AREA}, {cmd:TIME_PERIOD}, {cmd:SEX} and {cmd:AGE}
when they are asked for, {cmd:OBS_VALUE} in persons, {cmd:TYPE}
({bf:estimate} or {bf:projection}) and, when a projection is asked for,
{cmd:SCENARIO}. With {cmd:source(wb)} they are {cmd:REF_AREA},
{cmd:TIME_PERIOD} and {cmd:OBS_VALUE}. Rows are sorted by country and
year.{p_end}

{pstd}
A projection has to be asked for: a year after the latest estimate stops unless
{cmd:type()} has {bf:projection}.{p_end}

{pstd}
The UN figures are those of the World Population Prospects 2024. The medium
scenario comes from the UNICEF Data Warehouse, and the others from the UN
Population Division's own file. They are read with {helpb dw_api_fetch}: a
producer's session fetches and freezes them, a reviewer's session reads the
frozen copy. The totals are one file of about 14 MB; single ages are one file
for each year, of about 25 MB. The UN's own file is compressed, and Stata
unpacks it with its Java (17 or later), or with {cmd:gunzip} on a Mac or Linux.
Without them, fetch it once with {bf:dw_pop()} in R or Python.{p_end}

{pstd}
The World Bank's figures are read from the frozen copy only: a producer fetches
them with {bf:dw_pop()} in R or Python.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:source(un}|{cmd:wb)} the source; default {bf:un}.{p_end}

{phang}{cmd:type(}{it:types}{cmd:)} {bf:estimate} (the default),
{bf:projection}, or both for a series that goes from one to the other.{p_end}

{phang}{cmd:scenario(}{it:names}{cmd:)} one or more scenarios of a projection;
default {bf:medium}. The others are {bf:high}, {bf:low},
{bf:constant_fertility}, {bf:instant_replacement}, {bf:zero_migration},
{bf:constant_mortality}, {bf:no_change}, {bf:momentum},
{bf:instant_replacement_zero_migration}, {bf:no_fertility_below_18},
{bf:accelerated_abr_decline} and {bf:accelerated_abr_decline_recovery} (ABR is
the adolescent birth rate). They have no figures by age.{p_end}

{phang}{cmd:year(}{it:numlist}{cmd:)} the years. Default: the year of the UN's
latest estimate, or each country's latest year with {cmd:source(wb)}. A
projection needs a year.{p_end}

{phang}{cmd:age(}{it:ranges}{cmd:)} one or more age ranges, such as {bf:6-11},
{bf:65+} or {bf:5}. Single ages from 0 to 100 and over are added up. Default:
all ages, without a variable {cmd:AGE}.{p_end}

{phang}{cmd:sex(}{it:codes}{cmd:)} {bf:F}, {bf:M}, {bf:_T}, or several of them.
Default: both sexes together, without a variable {cmd:SEX}.{p_end}

{phang}{cmd:countries(}{it:codes}{cmd:)} the ISO3 codes to keep. Default: every
country and area.{p_end}

{phang}{cmd:overwrite} in a producer's session, fetch the UN figures again and
replace the frozen copy.{p_end}

{phang}{cmd:indicator(}{it:string}{cmd:)}, {cmd:fetchkey(}{it:string}{cmd:)}
only with {cmd:source(wb)}: the World Bank indicator, default
{bf:SP.POP.TOTL}, and the name of the frozen file, default
{bf:wb_population_sp_pop_totl}.{p_end}

{marker warnings}{...}
{title:Notes and warnings}

{pstd}
Every call shows a note, {bf:POP_OPTIONS}, with all the options it used, and
marks the ones left at their defaults. Three warnings can follow; see
{helpb dw_warnings}.{p_end}

{phang}{bf:POP_SOURCE_DEFAULT}: {cmd:source()} is not given, so the figures are
the UN's and no longer the World Bank's.{p_end}

{phang}{bf:POP_AGES_DIFFER}: the single ages of a country do not add up to its
total. It says by how much; the figures are returned as published.{p_end}

{phang}{bf:POP_SCENARIOS_DIFFER}: the UN's file of scenarios and the warehouse
do not have the same medium projection for a country.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}The latest UN estimate, then two sexes and an age range{p_end}
{phang}{cmd:. dw_pop, source(un)}{p_end}
{phang}{cmd:. dw_pop, source(un) year(2023) age(6-11) sex(F M)}{p_end}

{pstd}A projection, in the medium and in the high scenario{p_end}
{phang}{cmd:. dw_pop, source(un) year(2030) type(projection)}{p_end}
{phang}{cmd:. dw_pop, source(un) year(2030) type(projection) scenario(high)}{p_end}

{pstd}A series that goes from estimates to projections{p_end}
{phang}{cmd:. dw_pop, source(un) year(2020/2030) type(estimate projection)}{p_end}

{pstd}The World Bank's total population, as up to v0.24.0{p_end}
{phang}{cmd:. dw_pop, source(wb) countries(AFG BGD) year(2020)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(N)}}the number of rows{p_end}
{synopt:{cmd:r(source)}}the source used{p_end}
{synopt:{cmd:r(type)}}the types used{p_end}
{synopt:{cmd:r(scenario)}}the scenarios used, when a projection is asked for{p_end}
{synopt:{cmd:r(year)}}the years, or {bf:latest estimate}{p_end}
{synopt:{cmd:r(age)}, {cmd:r(sex)}}the ages and sexes, for the UN{p_end}
{synopt:{cmd:r(countries)}}the countries, or {bf:all}{p_end}
{synopt:{cmd:r(indicator)}}the indicator, for the World Bank{p_end}
{synopt:{cmd:r(defaults)}}the options that nobody set{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_pop()} in {bf:r/R/dw_pop.R} and {bf:python/src/dw_pop.py}.{p_end}
