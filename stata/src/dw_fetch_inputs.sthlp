{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_fetch_inputs##syntax"}{...}
{viewerjumpto "Description" "dw_fetch_inputs##description"}{...}
{viewerjumpto "Options" "dw_fetch_inputs##options"}{...}
{viewerjumpto "Examples" "dw_fetch_inputs##examples"}{...}
{viewerjumpto "Stored results" "dw_fetch_inputs##stored_results"}{...}
{viewerjumpto "Author" "dw_fetch_inputs##author"}{...}

{title:Title}

{phang}
{bf:dw_fetch_inputs} {hline 2} Fetch pipeline inputs from the canonical deposit and verify them.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_fetch_inputs} {cmd:,} {cmdab:local:root(}{it:folder}{cmd:)} {cmdab:rel:dir(}{it:folder}{cmd:)}
[{cmdab:pat:tern(}{it:regex}{cmd:)} {cmd:nocopy} {cmd:nogitkeep} {cmdab:teams:root(}{it:folder}{cmd:)} {cmdab:z:root(}{it:folder}{cmd:)} {cmd:frame(}{it:name}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
Some pipelines keep their raw inputs out of Git, in a local, gitignored
folder; reproducibility then rests on the copy deposited in the canonical
store, {it:teamsroot}{cmd:/}{it:reldir} on Teams and
{it:zroot}{cmd:/}{it:reldir} on Z:. {cmd:dw_fetch_inputs}{p_end}
{phang2}1. lists the input files ({cmd:pattern()} is matched on the file
name) locally, on Teams and on Z:; a {bf:.gitkeep} placeholder is never an
input;{p_end}
{phang2}2. stops when Teams and Z: hold different versions of a file (a
provenance record that differs only by the block {bf:z_copy}, the mark of a
copy that a review added to Z:, is the same);{p_end}
{phang2}3. copies each input that is only in the deposit into
{cmd:localroot()}, from Z: when it has it, else from Teams, and checks the
copy's SHA-256 (twice at most); with {cmd:nocopy} it reads those inputs in
place;{p_end}
{phang2}4. puts a {bf:.gitkeep} in {cmd:localroot()} and in each subfolder
found locally or in the deposit, unless {cmd:nogitkeep};{p_end}
{phang2}5. checks every local input against the deposit with
{help dw_check_deposit:dw_check_deposit}.{p_end}

{pstd}
The manifest comes back in {cmd:r()} and, with {cmd:frame()}, as a frame.
{cmd:r(inputs)} holds the file and SHA-256 pairs to pass to
{help dw_save:dw_save}'s {cmd:inputs()}, so that the output's sidecar
records the inputs it was built from and
{help dw_provenance_diff:dw_provenance_diff} can compare runs. It only reads
the deposit and only writes under {cmd:localroot()}, in producer and
reviewer sessions alike.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:localroot()}, {cmd:reldir()}, {cmd:teamsroot()},
{cmd:zroot()}: as in {help dw_check_deposit:dw_check_deposit}.{p_end}
{phang}{cmd:pattern(}{it:regex}{cmd:)} keeps the files whose name matches
(Stata's Unicode regular expressions), for example
{cmd:pattern("_20(23|24|25)\.csv$")}.{p_end}
{phang}{cmd:nocopy} reads the deposit-only inputs in place; their origin
is {bf:read from Teams} or {bf:read from Z:} and their path is the deposited
file.{p_end}
{phang}{cmd:nogitkeep} creates no placeholders.{p_end}
{phang}{cmd:frame(}{it:name}{cmd:)} puts the manifest in a frame:
{bf:file}, {bf:path}, {bf:sha256}, {bf:origin}, {bf:teams}, {bf:z}.{p_end}

{pstd}
Stops with the {bf:[cso_toolkit.dw_fetch_inputs]} envelope when no input
is found locally or in the deposit (601), when Teams and Z: disagree (459)
or when a copy cannot be made or checked (693); and as
{cmd:dw_check_deposit} when a local input is missing from the deposit or
differs from it.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_fetch_inputs, localroot("$repo/02_inputs/targets") reldir("02_inputs/targets") pattern("\.csv$") frame(inputs)}{p_end}
{phang}{cmd:. local in `"`r(inputs)'"'}{p_end}
{phang}{cmd:. * ... the pipeline ...}{p_end}
{phang}{cmd:. dw_save, filename(targets.csv) path("$teamsWrkData/ed") idvars(REF_AREA) inputs(`in')}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 20 tabbed}{...}
{synopt:{cmd:r(n)}}inputs in the manifest{p_end}
{synopt:{cmd:r(files)}}the inputs, relative to {cmd:localroot()}, sorted{p_end}
{synopt:{cmd:r(paths)}}where each is read from, in double quotes{p_end}
{synopt:{cmd:r(sha256)}}their SHA-256{p_end}
{synopt:{cmd:r(origin)}}{bf:local}, {bf:copied from Teams}, {bf:copied from Z:}, {bf:read from Teams} or {bf:read from Z:}, in double quotes{p_end}
{synopt:{cmd:r(teams)}, {cmd:r(z)}}each side's status (see {help dw_check_deposit:dw_check_deposit}){p_end}
{synopt:{cmd:r(inputs)}}file and SHA-256 pairs, for {cmd:dw_save, inputs()}{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_fetch_inputs()} in {bf:r/R/dw_deposit.R} and
{bf:python/src/dw_deposit.py}: the same manifest, checked by the parity
certificate. Stata has no rename, so a checked temporary copy is copied
onto the target, which is checked again.{p_end}
