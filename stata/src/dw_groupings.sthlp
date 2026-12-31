{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_groupings##syntax"}{...}
{viewerjumpto "Description" "dw_groupings##description"}{...}
{viewerjumpto "Options" "dw_groupings##options"}{...}
{viewerjumpto "Examples" "dw_groupings##examples"}{...}
{viewerjumpto "Stored results" "dw_groupings##stored_results"}{...}
{viewerjumpto "Author" "dw_groupings##author"}{...}

{title:Title}

{phang}
{bf:dw_groupings} {hline 2} The map of groups and member countries every sector uses

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_groupings} [{cmd:,} {cmd:groupings(}{it:codes}{cmd:)} {cmd:ref(}{it:commit}{cmd:)} {cmd:noderive}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_groupings} replaces the data in memory with one row per grouping, group and member country of the Country and Region Metadata release file ({bf:country_region.csv}) at a pinned commit, as R's and Python's {bf:dw_groupings()} do: {cmd:GROUPING}, {cmd:GROUP}, {cmd:GROUP_NAME}, {cmd:REF_AREA}, {cmd:REF_AREA_NAME} and {cmd:derived}, sorted by grouping, group and country, byte by byte. A group is a region or a thematic set of countries; a grouping is one family of groups.{p_end}

{pstd}
The file is read from the frozen-file store, {it:root}{bf:/raw.githubusercontent.com/}{it:repository}{bf:/}{it:commit}{bf:/country_region.csv}, with {it:root} the global {cmd:dw_frozen_root}, else {cmd:$githubFolder/_frozen}, else {bf:_frozen} in the working folder. Stata does not fetch the file: a producer fetches it once with R's or Python's {bf:dw_groupings()} and deposits it with its {bf:.provenance.json}. {helpb dw_use} refuses the file's URL, so that it never freezes an unchecked copy there. The default commit's file must have the SHA-256 the toolkit records; a file of another commit must match the {bf:sha256} of its {bf:.provenance.json}.{p_end}

{pstd}
Only the rows marked {bf:is_latest = True} are read. {cmd:REF_AREA_NAME} is the file's {bf:unicef_country_name}, one per country (the first in byte order, with a warning, when the file gives several). Unless {cmd:noderive}, three gaps of the release are filled by rule, while the release leaves them, and marked {cmd:derived = 1}: ESH joins AU_NORTHERN_AFRICA; AU_AFRICA is the union of the African Union regions; UNSDG_OCEANIAexAUSNZL is Oceania without Australia and New Zealand. On error the data are left as they were.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:groupings(}{it:codes}{cmd:)} keep these groupings; an unknown one stops.{p_end}

{phang}{cmd:ref(}{it:commit}{cmd:)} the full commit hash of the release (40 hexadecimal characters); default the global {cmd:dw_grouping_ref}, else the toolkit's release of 22 December 2026.{p_end}

{phang}{cmd:noderive} the memberships as released, without the three rules.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}With the default release:{p_end}

{phang}{cmd:. dw_groupings}{p_end}
{phang}{cmd:. dw_groupings, groupings(WB_INCOME)}{p_end}
{phang}{cmd:. tabulate GROUP}{p_end}

{pstd}With a release pinned by its full commit hash, here the release of 7 November 2026 (the default before v0.19.1), the groups stay the same when the toolkit's default moves. Its file and {bf:.provenance.json} must be frozen first, by R's or Python's {bf:dw_groupings()}:{p_end}

{phang}{cmd:. dw_groupings, groupings(WB_INCOME) ref(efc7276f0592ef857caa4b2abd4cea10ff0d8c7f)}{p_end}

{pstd}or, for every later call:{p_end}

{phang}{cmd:. global dw_grouping_ref efc7276f0592ef857caa4b2abd4cea10ff0d8c7f}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(N)}}memberships{p_end}
{synopt:{cmd:r(n_groups)}}groups{p_end}
{synopt:{cmd:r(n_groupings)}}groupings{p_end}
{synopt:{cmd:r(n_derived)}}rows derived by rule{p_end}
{synopt:{cmd:r(path)}}the file read{p_end}
{synopt:{cmd:r(ref)}}the commit{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_groupings()} in {bf:r/R/dw_groupings.R} and {bf:python/src/dw_groupings.py}: the same
behaviour, checked by the parity certificate.{p_end}
