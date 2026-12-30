{smcl}
{* *! version 1.0 30DEC2026}{...}
{viewerjumpto "Syntax" "dw_commit_manifests##syntax"}{...}
{viewerjumpto "Description" "dw_commit_manifests##description"}{...}
{viewerjumpto "Options" "dw_commit_manifests##options"}{...}
{viewerjumpto "Examples" "dw_commit_manifests##examples"}{...}
{viewerjumpto "Stored results" "dw_commit_manifests##stored_results"}{...}
{viewerjumpto "Author" "dw_commit_manifests##author"}{...}

{title:Title}

{phang}
{bf:dw_commit_manifests} {hline 2} Commit the manifests of the data files, and nothing else.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_commit_manifests} [{cmd:,} {cmdab:m:essage(}{it:text}{cmd:)} {cmdab:dry:run}
{cmd:verbose} {cmd:noverbose} {cmd:debug}]

{marker description}{...}
{title:Description}

{pstd}
In a project whose {bf:cso_project.yml} sets {bf:places}, the repository has the
record of each data file ({bf:.provenance.json}) and not the data. This commits
the records that are new or changed under the raw and the working data, in one
commit. Other work is not touched: what was staged stays staged. It never
pushes. Only a producer's session may run it.{p_end}

{pstd}
A record that {bf:.gitignore} leaves out is not committed. In a public repository
the template leaves out the records of the working data until publication,
because a checksum and a number of rows can confirm a figure that is not
published yet.{p_end}

{pstd}
A record whose copies are not finished, because Teams does not have the file, is
left out with the warning {bf:MANIFEST_NOT_FINISHED}: run {helpb dw_sync_places}
first. So is one with a dollar sign or a backquote in its name, which Stata reads
as its own: commit it in R or Python.{p_end}

{pstd}
A commit that fails leaves what is staged as it was. The command stops while a
merge is not finished, and on a branch that has no commit yet.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:message()} is the commit's message. Without it the message names the
number of records and their folders.{p_end}
{phang}{cmd:dryrun} only lists the records.{p_end}
{phang}{cmd:verbose}, {cmd:noverbose} and {cmd:debug}: see {helpb dw_verbosity}.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_commit_manifests, dryrun}{p_end}
{phang}{cmd:. dw_commit_manifests, message(Manifests of the 2026 round)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{p2colset 5 24 26 2}{...}
{p2col:{cmd:r(n)}}the number of records{p_end}
{p2col:{cmd:r(file}{it:#}{cmd:)}}each record, from the project's folder{p_end}
{p2col:{cmd:r(n_left)}}the number that was left out{p_end}
{p2col:{cmd:r(left}{it:#}{cmd:)}}each of these{p_end}
{p2col:{cmd:r(branch)}}the branch{p_end}
{p2col:{cmd:r(commit)}}the commit; empty when nothing was committed{p_end}
{p2colreset}{...}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_commit_manifests()} in {bf:r/R/dw_places.R} and
{bf:python/src/dw_places.py}. See also {helpb dw_sync_places} and
{helpb dw_save}.{p_end}
