{smcl}
{* *! version 1.0 31DEC2026}{...}
{viewerjumpto "Syntax" "dw_replace_z##syntax"}{...}
{viewerjumpto "Description" "dw_replace_z##description"}{...}
{viewerjumpto "When it replaces" "dw_replace_z##when"}{...}
{viewerjumpto "Options" "dw_replace_z##options"}{...}
{viewerjumpto "Examples" "dw_replace_z##examples"}{...}
{viewerjumpto "Stored results" "dw_replace_z##stored_results"}{...}
{viewerjumpto "Author" "dw_replace_z##author"}{...}

{title:Title}

{phang}
{bf:dw_replace_z} {hline 2} Replace an old copy on Z: with the deposit's file.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_replace_z} {cmd:"}{it:path}{cmd:"} [{cmd:,} {cmd:no_record} {cmdab:dry:run}
{cmd:verbose} {cmd:noverbose} {cmd:debug}]

{marker description}{...}
{title:Description}

{pstd}
For a reviewer, when the producer saved a new version of a file and could not
reach Z:, so that Z: still has the old one. The command replaces the copy of the
one file that it is given, and its record, with those of the deposit (Teams).
{it:path} is the file's path in the sandbox, on Teams or on Z:. A review replaces
nothing on Z: by itself; this command is the only way, and it never takes a
folder.{p_end}

{pstd}
The old copy and its record are kept beside it, in {bf:_superseded}. The new
record on Z: is the producer's, with the block {bf:z_copy}, which says who
replaced the copy, when and why, and where the old one is. Nothing is written to
the deposit. The note {bf:REVIEW_Z_REPLACED} says that it was done.{p_end}

{marker when}{...}
{title:When it replaces}

{pstd}
The deposit's file must have the producer's record, be the one that this record
describes, and be newer than the copy on Z:. The dates are those that the toolkit
wrote, never those of the files, which copying can change:{p_end}

{phang}o  the date in the producer's record on Z:, when that record describes the
copy;{p_end}
{phang}o  else the date in the mark {bf:z_copy}, when a reviewer's run put the copy
there and it has not changed since;{p_end}
{phang}o  else there is no date. The command stops ({bf:REVIEW_Z_NO_DATE}) and shows
the size, the time and the SHA-256 of both files. Compare them, and call again
with {cmd:no_record} if the deposit has the right one.{p_end}

{pstd}
Any other case stops with {bf:REVIEW_Z_NOT_REPLACED} and leaves Z: as it was, also
with {cmd:no_record}. So does a file whose original is kept on Z:.{p_end}

{pstd}
Replacing a file needs Stata 17 or later (Java), because the old copy is
kept.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:no_record} replaces a copy that has neither a record nor a mark to
compare dates with. It does not let a call replace a copy that is newer.{p_end}
{phang}{cmd:dryrun} only says what would be done.{p_end}
{phang}{cmd:verbose}, {cmd:noverbose} and {cmd:debug}: see {helpb dw_verbosity}.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}What would be done, and then do it{p_end}
{phang}{cmd:. dw_replace_z "$teamsWrkDataCanonical/ed/a.csv", dryrun}{p_end}
{phang}{cmd:. dw_replace_z "$teamsWrkDataCanonical/ed/a.csv"}{p_end}

{pstd}A copy without a record, after looking at both files{p_end}
{phang}{cmd:. dw_replace_z "$teamsWrkDataCanonical/ed/a.csv", no_record}{p_end}

{marker stored_results}{...}
{title:Stored results}

{pstd}Macros; one that does not apply is empty{p_end}
{p2colset 5 24 26 2}{...}
{p2col:{cmd:r(file)}}the path below the deposit's folder{p_end}
{p2col:{cmd:r(status)}}{cmd:same}, when Z: has the deposit's file and record
already, or {cmd:replaced}{p_end}
{p2col:{cmd:r(reason)}}why it was replaced{p_end}
{p2col:{cmd:r(deposit_at)}}the date of the deposit's file{p_end}
{p2col:{cmd:r(z_at)}}the date of the copy on Z:{p_end}
{p2col:{cmd:r(kept_as)}}the old copy, from the file's folder{p_end}
{p2colreset}{...}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_replace_z()} in {bf:r/R/dw_review.R} and {bf:python/src/dw_review.py}. See
also {helpb dw_save} and {helpb dw_use}, whose {cmd:fillz()} adds a file that Z:
lacks, {helpb dw_verify_z} and {helpb dw_sync_places}.{p_end}
