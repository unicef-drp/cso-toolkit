{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "cso_toolkit_sync##syntax"}{...}
{viewerjumpto "Description" "cso_toolkit_sync##description"}{...}
{viewerjumpto "Examples" "cso_toolkit_sync##examples"}{...}
{viewerjumpto "Stored results" "cso_toolkit_sync##stored_results"}{...}
{viewerjumpto "Author" "cso_toolkit_sync##author"}{...}

{title:Title}

{phang}
{bf:cso_toolkit_sync} {hline 2} Update the vendored cso-toolkit in one call

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:cso_toolkit_sync} [{it:tag}] [{cmd:,} {cmdab:dry:run} {cmdab:nocon:firm}
{cmdab:toolkit:source(}{it:clone}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:cso_toolkit_sync} resolves the target ({it:tag}, or the latest
release); stops, saying so, when {bf:pulled_version} is already there;
prints the upstream {bf:NEWS.md} sections (read from the target tag) for
every version after {bf:pulled_version} up to the target, marking with
{bf:!!} the entries under Breaking or Changed headings; then compares and
pulls as {helpb cso_toolkit_pull} does (it refuses a downgrade). Without
{cmd:noconfirm} a sync that would write stops before writing, as Stata
never asks per file.{p_end}

{pstd}
The manifest is {bf:.toolkit_manifest.yml} in the folder of the vendored
helpers: {bf:$dwFunct} when that global is set, else
{it:working folder}{bf:/00_functions}. It names the upstream ({bf:source:}),
the release the copies came from ({bf:pulled_version:},
{bf:pulled_commit:}), the vendored files ({bf:vendored:}; the one folder
entry {bf:cso_toolkit/} stands for the Python package copy) and the files
edited here ({bf:local_edits:}).{p_end}

{pstd}
Upstream files always come from a release tag, never a working tree: from
the local clone {cmd:toolkitsource()} (or the {bf:CSO_TOOLKIT_ROOT}
environment variable) through git, without fetching or changing it; else
from a shallow clone of the tag from {bf:https://github.com/}{it:source}
into a temporary folder, deleted afterwards (producer mode only: a network
call). {it:tag} is a release tag such as {bf:v0.16.0}; {bf:0.16.0} gets the
{bf:v}. Git must be on the PATH and {cmd:shell} allowed.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. global dwFunct "$wrkdir/00_functions"}{p_end}
{phang}{cmd:. cso_toolkit_sync, dryrun toolkitsource("$tempdir/cso-toolkit")}{p_end}

{marker stored_results}{...}
{title:Stored results}

{pstd}
When up to date only {cmd:r(up_to_date)} = 1 is returned. Otherwise:{p_end}

{synoptset 26 tabbed}{...}
{synopt:{cmd:r(n)}}number of vendored files (scalar){p_end}
{synopt:{cmd:r(file}{it:#}{cmd:)}}each file, in the manifest's order{p_end}
{synopt:{cmd:r(status}{it:#}{cmd:)}}its status{p_end}
{synopt:{cmd:r(sha256_local}{it:#}{cmd:)}}SHA-256 of the vendored copy (empty when missing){p_end}
{synopt:{cmd:r(sha256_target}{it:#}{cmd:)}}SHA-256 at the tag (empty when missing upstream){p_end}
{synopt:{cmd:r(action}{it:#}{cmd:)}}{bf:updated}, {bf:added}, {bf:skipped_local_edit}, {bf:kept}, {bf:none}, {bf:would_update} or {bf:would_add}{p_end}
{synopt:{cmd:r(source)}, {cmd:r(pulled_version)}}from the manifest{p_end}
{synopt:{cmd:r(target_version)}, {cmd:r(target_commit)}}the release compared with{p_end}
{synopt:{cmd:r(nnews)}, {cmd:r(news}{it:#}{cmd:)}}the release-note lines printed{p_end}
{synopt:{cmd:r(nwarnings)}, {cmd:r(warning}{it:#}{cmd:)}, {cmd:r(warning)}}the warnings given (each also printed), and all of them joined{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:cso_toolkit_sync()} in {bf:r/R/cso_toolkit_sync.R} and
{bf:python/src/cso_toolkit_sync.py}. See also {helpb cso_toolkit_check},
{helpb cso_toolkit_diff}, {helpb cso_toolkit_pull}, {helpb cso_toolkit_sync},
{helpb cso_toolkit_update}.{p_end}
