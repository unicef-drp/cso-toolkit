{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_check_deposit##syntax"}{...}
{viewerjumpto "Description" "dw_check_deposit##description"}{...}
{viewerjumpto "Options" "dw_check_deposit##options"}{...}
{viewerjumpto "Examples" "dw_check_deposit##examples"}{...}
{viewerjumpto "Stored results" "dw_check_deposit##stored_results"}{...}
{viewerjumpto "Author" "dw_check_deposit##author"}{...}

{title:Title}

{phang}
{bf:dw_check_deposit} {hline 2} Are the local input files deposited on Teams or Z:?

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_check_deposit} {it:paths} {cmd:,} {cmdab:local:root(}{it:folder}{cmd:)} {cmdab:rel:dir(}{it:folder}{cmd:)}
[{cmdab:teams:root(}{it:folder}{cmd:)} {cmdab:z:root(}{it:folder}{cmd:)} {cmd:nostop} {cmd:frame(}{it:name}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
For every file in {it:paths} (full paths, a path with spaces in double
quotes), which must lie under {cmd:localroot()}, {cmd:dw_check_deposit}
looks for the file at the same relative path in the canonical deposit,
{it:teamsroot}{cmd:/}{it:reldir} and {it:zroot}{cmd:/}{it:reldir}, and
compares the two by size and SHA-256. A file passes when an identical copy
exists on Teams {it:or} on Z:, and no copy that exists differs; Z: being
unmounted is not a failure when Teams holds an identical copy. Each side is
{bf:match}, {bf:differs}, {bf:missing} or {bf:no access}.{p_end}

{pstd}
Use it at the top of a pipeline whose inputs are kept out of Git, so that a
run only proceeds on inputs that someone else can retrieve from the
deposit. {help dw_fetch_inputs:dw_fetch_inputs} calls it after fetching.
It only reads the deposit, in producer and reviewer sessions alike.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:localroot()} is the local folder that mirrors {cmd:reldir()};
each path's location relative to it is the location looked up in the
deposit.{p_end}
{phang}{cmd:reldir()} is the same folder relative to the deposit root.{p_end}
{phang}{cmd:teamsroot()} is the Teams deposit root; default
{cmd:$teamsFolderCanonical}. {cmd:zroot()} is the Z: deposit root;
default {cmd:$dwZDrive} when {cmd:$dw_z_available} is 1 or TRUE. A root
that does not exist counts as not available.{p_end}
{phang}{cmd:nostop} returns the report when a file fails instead of
stopping.{p_end}
{phang}{cmd:frame(}{it:name}{cmd:)} also puts the report in a frame:
{bf:file}, {bf:sha256}, {bf:teams}, {bf:z}, {bf:ok}.{p_end}

{pstd}
It stops with the {bf:[cso_toolkit.dw_check_deposit]} envelope when neither
deposit is available (error 601), when a path is not under
{cmd:localroot()} (198), and, without {cmd:nostop}, when a file is missing
from the deposit or differs from a deposited copy (459).{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_check_deposit "$repo/inputs/2024/targets.csv", localroot("$repo/inputs") reldir("02_inputs/targets")}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 20 tabbed}{...}
{synopt:{cmd:r(n)}, {cmd:r(n_ok)}}files checked, and passed{p_end}
{synopt:{cmd:r(files)}}the files, relative to {cmd:localroot()}{p_end}
{synopt:{cmd:r(sha256)}}their SHA-256{p_end}
{synopt:{cmd:r(teams)}, {cmd:r(z)}}each side's status, in double quotes{p_end}
{synopt:{cmd:r(ok)}}1 or 0 per file{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_check_deposit()} in {bf:r/R/dw_deposit.R} and
{bf:python/src/dw_deposit.py}.{p_end}
