{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "cso_toolkit_update##syntax"}{...}
{viewerjumpto "Description" "cso_toolkit_update##description"}{...}
{viewerjumpto "Examples" "cso_toolkit_update##examples"}{...}
{viewerjumpto "Stored results" "cso_toolkit_update##stored_results"}{...}
{viewerjumpto "Author" "cso_toolkit_update##author"}{...}

{title:Title}

{phang}
{bf:cso_toolkit_update} {hline 2} Update a consumer's vendored cso-toolkit, up to the commit

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:cso_toolkit_update} {it:tag} [{cmd:,} {cmd:add(}{it:files}{cmd:)}
{cmdab:br:anch(}{it:name}{cmd:)} {cmdab:test:command(}{it:program} [{it:arguments}]{cmd:)}
{cmd:notest} {cmdab:dry:run} {cmdab:toolkit:source(}{it:clone}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:cso_toolkit_update} does the whole update of a repository that vendors
cso-toolkit, in one call started by hand. It never pushes.{p_end}

{pstd}
In order it refuses: in reviewer mode, without {it:tag}, without a manifest
or {bf:source:}, for a downgrade, outside a git repository, on a detached
{bf:HEAD}, when the branch exists, with uncommitted changes (tracked files
anywhere, or anything in the vendored folder), when an {cmd:add()} file is
already vendored, not in the release or already in the vendored folder,
when the manifest could not be rewritten for the update, and when the test
program cannot be found. It returns {cmd:r(up_to_date)} = 1 when
{bf:pulled_version} is already {it:tag}.{p_end}

{pstd}
It prints the release notes and the plan; makes the branch
({bf:chore/vendor-cso-toolkit-}{it:tag} unless {cmd:branch()}); deletes each
file the release drops that {bf:pulled_version} shipped and that is
unchanged since, with its {bf:vendored:} line (a file under
{bf:local_edits:}, edited here or not shipped by {bf:pulled_version} is kept
and listed); adds the {cmd:add()} files to {bf:vendored:} (other files new
in the release are listed as not taken); pulls as
{helpb cso_toolkit_pull}; verifies every vendored file against the tag and
the {bf:files:} block against the files on disk; stages the folder and runs
the tests ({cmd:testcommand()}, or {cmd:sh tools/check} when the repository
has {bf:tools/check}; {cmd:notest} turns them off), stopping on a failure;
commits {bf:Update cso-toolkit} {it:from} {bf:->} {it:to}; prints, without
running them, the {cmd:git push} and {cmd:gh pr create} commands, and writes
the pull-request body to {bf:CSO_TOOLKIT_UPDATE_PR.md} in the repository's
git folder.{p_end}

{pstd}
With {cmd:dryrun} it prints the notes, the plan and the diff and lists what
would stop a real run in {cmd:r(problem}{it:#}{cmd:)}; it writes nothing.{p_end}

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
{phang}{cmd:. cso_toolkit_update v0.2.0, dryrun toolkitsource("$tempdir/cso-toolkit")}{p_end}
{phang}{cmd:. display "`r(branch)' from `r(base)': `r(nproblems)' problem(s)"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 26 tabbed}{...}
{synopt:{cmd:r(from)}, {cmd:r(to)}}the versions{p_end}
{synopt:{cmd:r(branch)}, {cmd:r(base)}}the new branch and the one it starts from{p_end}
{synopt:{cmd:r(commit)}}the commit (empty in a dry run){p_end}
{synopt:{cmd:r(updated)}, {cmd:r(added)}, {cmd:r(dropped)}, {cmd:r(skipped)}, {cmd:r(kept)}, {cmd:r(not_taken)}}file lists, separated by spaces{p_end}
{synopt:{cmd:r(not_taken_known)}}0 when the {bf:pulled_version} tag cannot be read (scalar){p_end}
{synopt:{cmd:r(verified)}, {cmd:r(tests)}}what was verified and how the tests went{p_end}
{synopt:{cmd:r(message)}, {cmd:r(pr_body)}, {cmd:r(pr_body_file)}}the commit message, the pull-request body and its file{p_end}
{synopt:{cmd:r(ncommands)}, {cmd:r(command}{it:#}{cmd:)}}the commands to push and open the pull request{p_end}
{synopt:{cmd:r(nnews)}, {cmd:r(news}{it:#}{cmd:)}}the release-note lines{p_end}
{synopt:{cmd:r(nproblems)}, {cmd:r(problem}{it:#}{cmd:)}}in a dry run, what would stop a real run{p_end}
{synopt:{cmd:r(n)}}number of vendored files (scalar){p_end}
{synopt:{cmd:r(file}{it:#}{cmd:)}}each file, in the manifest's order{p_end}
{synopt:{cmd:r(status}{it:#}{cmd:)}}its status{p_end}
{synopt:{cmd:r(sha256_local}{it:#}{cmd:)}}SHA-256 of the vendored copy (empty when missing){p_end}
{synopt:{cmd:r(sha256_target}{it:#}{cmd:)}}SHA-256 at the tag (empty when missing upstream){p_end}
{synopt:{cmd:r(action}{it:#}{cmd:)}}{bf:updated}, {bf:added}, {bf:skipped_local_edit}, {bf:kept}, {bf:none}, {bf:would_update} or {bf:would_add}{p_end}
{synopt:{cmd:r(nwarnings)}, {cmd:r(warning}{it:#}{cmd:)}, {cmd:r(warning)}}the warnings given (each also printed), and all of them joined{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:cso_toolkit_update()} in {bf:r/R/cso_toolkit_sync.R} and
{bf:python/src/cso_toolkit_sync.py}. See also {helpb cso_toolkit_check},
{helpb cso_toolkit_diff}, {helpb cso_toolkit_pull}, {helpb cso_toolkit_sync},
{helpb cso_toolkit_update}.{p_end}
