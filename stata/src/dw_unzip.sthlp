{smcl}
{* *! version 1.1 31DEC2026}{...}
{viewerjumpto "Syntax" "dw_unzip##syntax"}{...}
{viewerjumpto "Description" "dw_unzip##description"}{...}
{viewerjumpto "Options" "dw_unzip##options"}{...}
{viewerjumpto "The records" "dw_unzip##record"}{...}
{viewerjumpto "Examples" "dw_unzip##examples"}{...}
{viewerjumpto "Stored results" "dw_unzip##stored_results"}{...}
{viewerjumpto "Author" "dw_unzip##author"}{...}

{title:Title}

{phang}
{bf:dw_unzip} {hline 2} Extract a zip file of the raw data folder, with a record of each file

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_unzip} {it:"zip"} [{cmd:,} {cmd:files(}{it:"name"} [{it:"name"} ...]{cmd:)} {cmd:overwrite}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_unzip} saves the files of a zip that a source publishes in a folder
beside it, with the zip's name: {bf:census/pop.zip} gives {bf:census/pop/}.
The zip stays as the source sent it. Call it in the step that brings the data
in, after {help dw_download_raw:dw_download_raw} or for a zip that is in the
deposit already, and read the files with {help dw_use:dw_use}. A file such as
{bf:.csv.gz} needs none of this: {cmd:dw_use} reads it as it is.{p_end}

{pstd}
A file that is there with the same content is kept. One with a different
content stops the command, unless {cmd:overwrite} is given; the file it
replaces is kept first, with its record, in the folder {bf:_superseded} beside
it, and the command shows the note {cmd:DOWNLOAD_REPLACED}. Nothing is saved
before every file has been extracted and looked at.{p_end}

{pstd}
In a producer session the files go to the deposit, and to the Z: drive when it
is available. In a reviewer session they go to the reviewer's sandbox, and
{cmd:r(same_as_deposit}{it:#}{cmd:)} says whether the deposit has the same
file. A publisher's session stops.{p_end}

{pstd}
In a project whose {bf:cso_project.yml} sets {bf:places}, a producer's zip is
read by the rule of {help dw_use##places:dw_use}, and its files are kept in the
repository, on Teams and on Z:, or where the folder's home is.{p_end}

{pstd}
The command needs Stata 17 or later: it reads the zip with Java. In Stata 16
it stops (error 693) and saves nothing.{p_end}

{marker options}{...}
{title:Options}

{phang}{it:zip} is a path from {cmd:$teamsRawData}, or a full path inside the
raw data folder or the deposit's.{p_end}
{phang}{cmd:files()} names the files to extract, each in quotes, by their
names in the zip, folders included. Without it all of them are.{p_end}
{phang}{cmd:overwrite} replaces files whose content is different, and keeps
the ones it replaces. Only a producer may use it.{p_end}

{pstd}
The command stops for a zip outside the raw data folder, or a name in it that
would save a file somewhere else (error 198), a zip or a file in it that is
not found (601), a zip that is damaged or protected with a password, files
that are different without {cmd:overwrite}, and a role that may not do it
(459), and a place that cannot be written to (603).{p_end}

{marker record}{...}
{title:The records}

{pstd}
Each file has a record, {it:file}{cmd:.provenance.json}, with the fields
{help dw_save:dw_save} writes. Its {cmd:metadata} names the zip ({cmd:zip}),
the zip's SHA-256 ({cmd:zip_sha256}) and the file's name in it
({cmd:zip_member}), and has the address and the time of the download
({cmd:url}, {cmd:fetched_at}) when the zip's own record has them. The folder's
{bf:unzip_manifest.json} lists every file, with its size, its SHA-256 and that
of the zip it came from.{p_end}

{pstd}
When the zip has been replaced since, its SHA-256 is not the manifest's: the
next call says which files are still of the earlier zip, with the code
{cmd:UNZIP_FILES_OLD} (see {helpb dw_warnings}).{p_end}

{pstd}
The zip is a file that was read, so a session with a {bf:$dw_mode} keeps what
{help dw_use##records:dw_use} keeps: a line in the {bf:reads.yml} of its folder
and in the section "Files read" of the report, and a record when the zip has
none. A file of that zip then gets no line of its own. {bf:$dw_record_reads}
set to 0 turns this off, and {bf:$dw_fill_z} says what a reviewer's call does
with a zip that Z: lacks.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}All the files of a zip, then one of them read:{p_end}

{phang}{cmd:. dw_unzip "census/2024/tables.zip"}{p_end}
{phang}{cmd:. local first "`r(path1)'"}{p_end}
{phang}{cmd:. dw_use, filename("`first'")}{p_end}

{pstd}Only two of them:{p_end}

{phang}{cmd:. dw_unzip "census/2024/tables.zip", files("data/population.csv" "notes.txt")}{p_end}

{marker stored_results}{...}
{title:Stored results}

{pstd}The files are numbered in the order of their names.{p_end}

{synoptset 24 tabbed}{...}
{synopt:{cmd:r(n)}}how many files{p_end}
{synopt:{cmd:r(folder)}}the folder they are in{p_end}
{synopt:{cmd:r(file}{it:#}{cmd:)}}the file's path from {cmd:$teamsRawData}{p_end}
{synopt:{cmd:r(status}{it:#}{cmd:)}}{bf:new}, {bf:same} or {bf:replaced}{p_end}
{synopt:{cmd:r(bytes}{it:#}{cmd:)}}its size{p_end}
{synopt:{cmd:r(sha256}{it:#}{cmd:)}}its SHA-256{p_end}
{synopt:{cmd:r(same_as_deposit}{it:#}{cmd:)}}1 or 0: does it equal the deposit's file; empty when the deposit does not have it{p_end}
{synopt:{cmd:r(path}{it:#}{cmd:)}}its full path, to give to {cmd:dw_use}{p_end}
{synopt:{cmd:r(warning_codes)}}what the command raised, with the other results of {helpb dw_warnings}{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_unzip()} in {bf:r/R/dw_download.R} and
{bf:python/src/dw_download.py}.{p_end}
