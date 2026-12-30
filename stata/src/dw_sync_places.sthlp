{smcl}
{* *! version 1.0 30DEC2026}{...}
{viewerjumpto "Syntax" "dw_sync_places##syntax"}{...}
{viewerjumpto "Description" "dw_sync_places##description"}{...}
{viewerjumpto "Options" "dw_sync_places##options"}{...}
{viewerjumpto "Examples" "dw_sync_places##examples"}{...}
{viewerjumpto "Stored results" "dw_sync_places##stored_results"}{...}
{viewerjumpto "Author" "dw_sync_places##author"}{...}

{title:Title}

{phang}
{bf:dw_sync_places} {hline 2} Bring the places of a file or a folder in step.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_sync_places} {cmd:"}{it:path}{cmd:"} [{cmd:,} {cmdab:by:hand(}{cmd:repo}|{cmd:teams}|{cmd:z}{cmd:)}
{cmdab:take:over} {cmdab:dry:run} {cmd:verbose} {cmd:noverbose} {cmd:debug}]

{marker description}{...}
{title:Description}

{pstd}
For a project whose {bf:cso_project.yml} sets {bf:places}, in a producer's
session. {it:path} is a folder or a file of the raw or the working data, by its
path in the repository, on Teams or on Z:. For each file the command makes the
copies that are missing, checks each by its SHA-256, and brings the record of
the file ({bf:.provenance.json}) into every place, the repository included. The
record then says where the original and the copies are.{p_end}

{pstd}
Nothing that differs is replaced: such a file is listed, with the warning
{bf:PLACES_DIFFER}. Two workbooks with the same content count as the same file. A
second call changes nothing.{p_end}

{pstd}
A file that somebody deleted from the deposit since this copy of the repository
last read or saved it is not put back when {it:path} is a folder. Name the file
itself to put it back.{p_end}

{pstd}
A file that no command of the toolkit wrote has no record. It is copied to the
places that lack it, and the note {bf:PLACES_NO_RECORD} says so.{p_end}

{pstd}
A file name with a dollar sign or a backquote, which Stata reads as its own, is
shown with a question mark in its place and counts as failed: rename the file,
or synchronise the folder in R or Python. For a folder of hundreds of files R
and Python are also faster: Stata needs two seconds or more for each file.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:byhand()} says where the producer placed the file, and writes the
record: who, when, the SHA-256, and {bf:record_origin: "by hand"}. When
{it:path} is one file it also settles a difference: the file of that place
replaces the others, which are kept in {bf:_superseded}. Replacing a file needs
Stata 17 or later.{p_end}
{phang}{cmd:takeover}, with {cmd:byhand()} and one file, replaces a file of the
deposit that was never read here. Without it the command stops. The record keeps
it.{p_end}
{phang}{cmd:dryrun} only says what would be done.{p_end}
{phang}{cmd:verbose}, {cmd:noverbose} and {cmd:debug}: see {helpb dw_verbosity}.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}After a day without Z:{p_end}
{phang}{cmd:. dw_sync_places "$teamsWrkData/ed"}{p_end}

{pstd}A small table that the producer edits by hand at each round{p_end}
{phang}{cmd:. dw_sync_places "$teamsRawData/ed/targets.csv", byhand(teams)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{pstd}Scalars{p_end}
{p2colset 5 24 26 2}{...}
{p2col:{cmd:r(n)}}the number of files{p_end}
{p2col:{cmd:r(n_same)} ...}the number with each status: {cmd:same}, {cmd:copied},
{cmd:replaced}, {cmd:differs}, {cmd:deleted}, {cmd:changed}, {cmd:only_here}, {cmd:failed}{p_end}
{p2col:{cmd:r(bytes}{it:#}{cmd:)}}the size of file {it:#}{p_end}

{pstd}Macros, one of each for file {it:#}{p_end}
{p2col:{cmd:r(file}{it:#}{cmd:)}}its name in the project, such as {bf:raw/ed/a.csv}{p_end}
{p2col:{cmd:r(status}{it:#}{cmd:)}}its status: {cmd:deleted} is from the deposit,
{cmd:changed} means that the file is not the one its record describes, and
{cmd:only here} that only the repository has it, although its folder keeps its
files on Teams or Z:{p_end}
{p2col:{cmd:r(record}{it:#}{cmd:)}}{cmd:same}, {cmd:updated}, {cmd:by hand}, {cmd:none} or
{cmd:not checked} (of a file that was left alone){p_end}
{p2col:{cmd:r(made}{it:#}{cmd:)}}the places that got the file{p_end}
{p2colreset}{...}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_sync_places()} in {bf:r/R/dw_places.R} and {bf:python/src/dw_places.py}. See
also {helpb dw_commit_manifests} and {helpb dw_save}.{p_end}
