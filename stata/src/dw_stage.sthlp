{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_stage##syntax"}{...}
{viewerjumpto "Description" "dw_stage##description"}{...}
{viewerjumpto "Examples" "dw_stage##examples"}{...}
{viewerjumpto "Stored results" "dw_stage##stored_results"}{...}
{viewerjumpto "Author" "dw_stage##author"}{...}

{title:Title}

{phang}
{bf:dw_stage} {hline 2} Stage a canonical input into the reviewer's sandbox, verified.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_stage} {cmd:"}{it:path}{cmd:"} [{cmd:,} {cmdab:over:write}]

{marker description}{...}
{title:Description}

{pstd}
Outside reviewer mode ({cmd:$dw_mode} not {bf:reviewer}) {cmd:dw_stage}
does nothing and returns {it:path}. In reviewer mode it makes a verified
copy of a canonical input in the sandbox:{p_end}

{phang2}- {it:path} may be the sandbox path or a path under a canonical
root the session redirects to the sandbox ({cmd:$teamsRawDataCanonical} to
{cmd:$teamsRawData}, and so on). A target that stays in the canonical
deposit or on Z: stops before anything is read or written.{p_end}
{phang2}- On the first call, or with {cmd:overwrite}, the input is copied
from Z: (when it has it) or Teams, after checking that Z: and Teams agree
(CANONICAL INTEGRITY), and the copy's SHA-256 is checked (COPY INTEGRITY).
A {it:<target>}{bf:.staged.json} sidecar records the source, its SHA-256,
size and modification time.{p_end}
{phang2}- On a later call the staged copy is checked against the sidecar: a
copy changed out of band stops (SANDBOX DRIFT). The source is checked too:
when its size or time moved and its SHA-256 changed, it warns (UPSTREAM
CHANGED) and does not re-copy; {cmd:overwrite} rolls the input
forward.{p_end}

{pstd}
The sidecar has the keys and the time format R and Python write, so a file
staged in one language verifies in the others.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_stage "$teamsRawDataCanonical/nt/regions.csv"}{p_end}
{phang}{cmd:. import delimited using "`r(path)'", clear}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(path)}}the sandbox path (outside reviewer mode, {it:path}){p_end}
{synopt:{cmd:r(status)}}{bf:staged}, {bf:verified} or {bf:not_reviewer}{p_end}
{synopt:{cmd:r(sha256)}}the staged copy's SHA-256{p_end}
{synopt:{cmd:r(source)}, {cmd:r(source_root)}}staged: where it came from ({bf:z} or {bf:teams}){p_end}
{synopt:{cmd:r(upstream_changed)}}verified: 1 when the source changed{p_end}

{pstd}
Stops with the {bf:[cso_toolkit.dw_stage]} envelope: a canonical target,
mirrors that disagree, sandbox drift or a sidecar of another type (459); an
input found nowhere or a staged copy without a sidecar (601); a copy that
cannot be checked (693).{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_stage()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}.{p_end}
