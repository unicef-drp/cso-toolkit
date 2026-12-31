{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "cso_toolkit_pull##syntax"}{...}
{viewerjumpto "Description" "cso_toolkit_pull##description"}{...}
{viewerjumpto "Examples" "cso_toolkit_pull##examples"}{...}
{viewerjumpto "Stored results" "cso_toolkit_pull##stored_results"}{...}
{viewerjumpto "Author" "cso_toolkit_pull##author"}{...}

{title:Title}

{phang}
{bf:cso_toolkit_pull} {hline 2} Refresh the vendored cso-toolkit files to a release

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:cso_toolkit_pull} {it:tag} [{cmd:,} {cmdab:dry:run} {cmdab:nocon:firm}
{cmdab:allow:downgrade} {cmdab:toolkit:source(}{it:clone}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:cso_toolkit_pull} moves the vendored copies to the release {it:tag}. In
order it refuses: in reviewer mode, without a manifest or {bf:source:},
without {it:tag}; a downgrade unless {cmd:allowdowngrade} (the same tag
reports "already at" and warns when the tag moved from
{bf:pulled_commit}); uncommitted changes in the vendored folder
({cmd:git status --porcelain}; an update must be one reviewable commit;
{cmd:dryrun} skips this). It then compares as {helpb cso_toolkit_diff},
skips {bf:local_edit} files, keeps {bf:missing_upstream} ones (warning), and
writes {bf:changed} and {bf:missing_local} ones byte for byte (a temporary
file, then a copy over the target).{p_end}

{pstd}
Stata never asks per file, as Rscript does not: without {cmd:noconfirm} a
pull that would write a file stops before writing. Run
{cmd:cso_toolkit_diff} or {cmd:dryrun} first, then {cmd:noconfirm}.{p_end}

{pstd}
The manifest is re-pinned in place, line by line ({bf:pulled_version},
{bf:pulled_commit}, {bf:pulled_date} or {bf:pulled_at}, {bf:pulled_by};
comments and other keys kept). An existing {bf:files:} block is made to list
exactly the vendored files on disk with the SHA-256 of their bytes; the pull
stops before re-pinning when it would not.{p_end}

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
{phang}{cmd:. cso_toolkit_pull v0.2.0, dryrun toolkitsource("$tempdir/cso-toolkit")}{p_end}
{phang}{cmd:. cso_toolkit_pull v0.2.0, noconfirm toolkitsource("$tempdir/cso-toolkit")}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 26 tabbed}{...}
{synopt:{cmd:r(n)}}number of vendored files (scalar){p_end}
{synopt:{cmd:r(file}{it:#}{cmd:)}}each file, in the manifest's order{p_end}
{synopt:{cmd:r(status}{it:#}{cmd:)}}its status{p_end}
{synopt:{cmd:r(sha256_local}{it:#}{cmd:)}}SHA-256 of the vendored copy (empty when missing){p_end}
{synopt:{cmd:r(sha256_target}{it:#}{cmd:)}}SHA-256 at the tag (empty when missing upstream){p_end}
{synopt:{cmd:r(action}{it:#}{cmd:)}}{bf:updated}, {bf:added}, {bf:skipped_local_edit}, {bf:kept}, {bf:none}, {bf:would_update} or {bf:would_add}{p_end}
{synopt:{cmd:r(source)}, {cmd:r(pulled_version)}}from the manifest{p_end}
{synopt:{cmd:r(target_version)}, {cmd:r(target_commit)}}the release compared with{p_end}
{synopt:{cmd:r(nwarnings)}, {cmd:r(warning}{it:#}{cmd:)}, {cmd:r(warning)}}the warnings given (each also printed), and all of them joined{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:cso_toolkit_pull()} in {bf:r/R/cso_toolkit_sync.R} and
{bf:python/src/cso_toolkit_sync.py}. See also {helpb cso_toolkit_check},
{helpb cso_toolkit_diff}, {helpb cso_toolkit_pull}, {helpb cso_toolkit_sync},
{helpb cso_toolkit_update}.{p_end}
