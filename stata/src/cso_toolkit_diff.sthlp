{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "cso_toolkit_diff##syntax"}{...}
{viewerjumpto "Description" "cso_toolkit_diff##description"}{...}
{viewerjumpto "Examples" "cso_toolkit_diff##examples"}{...}
{viewerjumpto "Stored results" "cso_toolkit_diff##stored_results"}{...}
{viewerjumpto "Author" "cso_toolkit_diff##author"}{...}

{title:Title}

{phang}
{bf:cso_toolkit_diff} {hline 2} Compare the vendored cso-toolkit files with a release

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:cso_toolkit_diff} [{it:tag}] [{cmd:,} {cmdab:toolkit:source(}{it:clone}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:cso_toolkit_diff} compares every file under {bf:vendored:} with the same
file at a release tag ({bf:*.R} from {bf:r/R/}, {bf:*.py} from
{bf:python/src/}, {bf:cso_toolkit/}{it:path} from {bf:python/src/}{it:path})
and prints a short summary. Nothing is written. Without {it:tag} it takes
the latest release of the clone, or of GitHub.{p_end}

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

{pstd}
Statuses: {bf:unchanged} (line endings aside); {bf:changed} (a pull updates
it); {bf:local_edit} (listed under {bf:local_edits:}, or different from what
{bf:pulled_version} shipped; a pull skips it); {bf:missing_upstream} (a pull
keeps it and warns); {bf:missing_local} (a pull adds it).{p_end}

{pstd}
Reading from GitHub needs producer mode; with a local clone it runs in
reviewer mode too. Nothing is returned without a manifest.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. global dwFunct "$wrkdir/00_functions"}{p_end}
{phang}{cmd:. cso_toolkit_diff v0.2.0, toolkitsource("$tempdir/cso-toolkit")}{p_end}
{phang}{cmd:. display "`r(file1)': `r(status1)'"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 26 tabbed}{...}
{synopt:{cmd:r(n)}}number of vendored files (scalar){p_end}
{synopt:{cmd:r(file}{it:#}{cmd:)}}each file, in the manifest's order{p_end}
{synopt:{cmd:r(status}{it:#}{cmd:)}}its status{p_end}
{synopt:{cmd:r(sha256_local}{it:#}{cmd:)}}SHA-256 of the vendored copy (empty when missing){p_end}
{synopt:{cmd:r(sha256_target}{it:#}{cmd:)}}SHA-256 at the tag (empty when missing upstream){p_end}
{synopt:{cmd:r(source)}, {cmd:r(pulled_version)}}from the manifest{p_end}
{synopt:{cmd:r(target_version)}, {cmd:r(target_commit)}}the release compared with{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:cso_toolkit_diff()} in {bf:r/R/cso_toolkit_sync.R} and
{bf:python/src/cso_toolkit_sync.py}. See also {helpb cso_toolkit_check},
{helpb cso_toolkit_diff}, {helpb cso_toolkit_pull}, {helpb cso_toolkit_sync},
{helpb cso_toolkit_update}.{p_end}
