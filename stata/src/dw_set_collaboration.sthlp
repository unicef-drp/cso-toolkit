{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_set_collaboration##syntax"}{...}
{viewerjumpto "Description" "dw_set_collaboration##description"}{...}
{viewerjumpto "Options" "dw_set_collaboration##options"}{...}
{viewerjumpto "Examples" "dw_set_collaboration##examples"}{...}
{viewerjumpto "Stored results" "dw_set_collaboration##stored_results"}{...}
{viewerjumpto "Author" "dw_set_collaboration##author"}{...}

{title:Title}

{phang}
{bf:dw_set_collaboration} {hline 2} Set the project's collaboration model (cso_project.yml).

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_set_collaboration} {cmd:single-producer}|{cmd:multi-producer}
[{cmd:,} {cmd:root(}{it:folder}{cmd:)} {cmdab:mem:bers(}{it:names}{cmd:)} {cmdab:nobase:line}]

{marker description}{...}
{title:Description}

{pstd}
How many people may {it:produce} is a property of the project, committed as
{bf:cso_project.yml} at the repository root and read by
{help dw_collaboration:dw_collaboration}. {cmd:dw_set_collaboration} writes
or updates that file, with the bytes R and Python write (LF line endings),
and, unless {cmd:nobaseline}, adds a {bf:baseline} object
({bf:collaboration}, {bf:at}, {bf:by}) to every {bf:*.provenance.json} under
{cmd:root()}. The baseline marks the outputs that predate the switch as
project-owned, so the first multi-producer write over one of them is not
reported as a change of producer.{p_end}

{pstd}
The file is rewritten only when the model or the members change;
{bf:collaboration_since} is kept while the model stays the same. Other
top-level keys of an existing file are kept as written. A sidecar is
baselined once: one that already has a top-level {bf:baseline} or
{bf:collaboration} key, or that does not parse, is left alone. The object
is added before the closing brace, so the rest of the sidecar stays as
written, and the result is checked before it replaces the sidecar. Sidecars
under {bf:.git} are skipped.{p_end}

{pstd}
Make the switch in one reviewed pull request that holds the file and the
baselined sidecars. The session then follows the new setting.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:root(}{it:folder}{cmd:)} is the repository root; default
{cmd:$rootFolder}, else the working directory.{p_end}
{phang}{cmd:members(}{it:names}{cmd:)} replaces the list of producers;
without it the existing list is kept.{p_end}
{phang}{cmd:nobaseline} writes the file only.{p_end}

{pstd}
Stops with the {bf:[cso_toolkit.dw_set_collaboration]} envelope in reviewer
mode (459), for a model other than {cmd:single-producer} or
{cmd:multi-producer} (198) and when {cmd:root()} does not exist (601).{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_set_collaboration multi-producer, root("$rootFolder") members(ann bob)}{p_end}
{phang}{cmd:. display "`r(project_file)': `r(sidecars_updated)' of `r(sidecars_found)' sidecar(s) baselined"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 26 tabbed}{...}
{synopt:{cmd:r(project_file)}}the file's path{p_end}
{synopt:{cmd:r(collaboration)}}the model{p_end}
{synopt:{cmd:r(project_file_changed)}}1 when the file was written{p_end}
{synopt:{cmd:r(sidecars_found)}}sidecars under {cmd:root()}{p_end}
{synopt:{cmd:r(sidecars_updated)}}sidecars baselined by this call{p_end}
{synopt:{cmd:r(updated)}}those sidecars, relative to {cmd:root()} (a name with spaces in double quotes){p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_set_collaboration()} in {bf:r/R/dw_project.R} and
{bf:python/src/dw_project.py} (#168).{p_end}
