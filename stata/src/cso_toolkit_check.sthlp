{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "cso_toolkit_check##syntax"}{...}
{viewerjumpto "Description" "cso_toolkit_check##description"}{...}
{viewerjumpto "Examples" "cso_toolkit_check##examples"}{...}
{viewerjumpto "Stored results" "cso_toolkit_check##stored_results"}{...}
{viewerjumpto "Author" "cso_toolkit_check##author"}{...}

{title:Title}

{phang}
{bf:cso_toolkit_check} {hline 2} Is the vendored cso-toolkit behind a target version or upstream?

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:cso_toolkit_check} [{it:tag}] [{cmd:,} {cmd:noquiet}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:cso_toolkit_check} compares the manifest's {bf:pulled_version} with a
target version and, in producer mode, with the latest upstream tag.{p_end}

{pstd}
The target is {it:tag}, or else the manifest's {bf:target_version:} key.
That comparison is offline, so it runs in producer and reviewer mode. When
the vendored copy is behind the target the check warns (the warning prints
whatever the verbosity, carries {bf:[cso_toolkit.cso_toolkit_check]} and the
{cmd:cso_toolkit_sync} command to run) and, with {cmd:noquiet}, draws a box.
Reviewer mode only warns: it calls no network and changes no file.{p_end}

{pstd}
In producer mode the latest upstream release is read with
{cmd:git ls-remote} over HTTPS; a newer one is a notice (with
{cmd:noquiet}), not a warning: its code is {cmd:SYNC_NEWER_RELEASE}. R and Python try the gh CLI and the GitHub
API first.{p_end}

{pstd}
Versions compare numerically ({bf:0.10.0} is newer than {bf:0.9.1}); a
leading {bf:v} and a pre-release suffix ({bf:-rc1}) are ignored; a
{bf:pulled_version} of {bf:inrepo} is never behind.{p_end}

{pstd}
The manifest is {bf:$dwFunct/.toolkit_manifest.yml}, else the one in its
{bf:stata/} folder. When the languages have a folder each
({bf:00_functions/R/}, {bf:python/}, {bf:stata/}), the check also warns, in
either mode and without a network, when their pins are different releases.{p_end}

{pstd}
Nothing is returned without a manifest, and in reviewer mode without a
target version.{p_end}

{pstd}
The manifest is {bf:.toolkit_manifest.yml} in {bf:$dwFunct}, else in
{it:working folder}{bf:/00_functions}.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. global dwFunct "$wrkdir/00_functions"}{p_end}
{phang}{cmd:. cso_toolkit_check}{p_end}
{phang}{cmd:. cso_toolkit_check v0.2.0, noquiet}{p_end}
{phang}{cmd:. return list}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 26 tabbed}{...}
{synopt:{cmd:r(source)}}the manifest's upstream{p_end}
{synopt:{cmd:r(pinned_version)}}{bf:pulled_version} ({bf:0.0.0} when unset){p_end}
{synopt:{cmd:r(upstream_version)}}the latest upstream tag (empty in reviewer mode or when unreachable){p_end}
{synopt:{cmd:r(updates_available)}}1 or 0; missing when upstream was not read (scalar){p_end}
{synopt:{cmd:r(target_version)}}the target (empty when none){p_end}
{synopt:{cmd:r(target_source)}}{bf:argument} or {bf:manifest}{p_end}
{synopt:{cmd:r(behind_target)}}1 or 0; missing without a target or when a version is not one (scalar){p_end}
{synopt:{cmd:r(nwarnings)}, {cmd:r(warning}{it:#}{cmd:)}, {cmd:r(warning)}}the warnings given (each also printed), and all of them joined{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:cso_toolkit_check()} in {bf:r/R/cso_toolkit_sync.R} and
{bf:python/src/cso_toolkit_sync.py}. See also {helpb cso_toolkit_check},
{helpb cso_toolkit_diff}, {helpb cso_toolkit_pull}, {helpb cso_toolkit_sync},
{helpb cso_toolkit_update}.{p_end}
