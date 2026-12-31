{smcl}
{* *! version 1.0 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_download_raw##syntax"}{...}
{viewerjumpto "Description" "dw_download_raw##description"}{...}
{viewerjumpto "Options" "dw_download_raw##options"}{...}
{viewerjumpto "The record" "dw_download_raw##record"}{...}
{viewerjumpto "Examples" "dw_download_raw##examples"}{...}
{viewerjumpto "Stored results" "dw_download_raw##stored_results"}{...}
{viewerjumpto "Author" "dw_download_raw##author"}{...}

{title:Title}

{phang}
{bf:dw_download_raw} {hline 2} Download an original source file into the raw data folder

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_download_raw} {it:"address"} {cmd:,} {cmd:to(}{it:path}{cmd:)}
[{cmdab:vin:tage(}{it:string}{cmd:)} {cmd:overwrite} {cmd:fillz(}{it:word}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_download_raw} saves a file that a source publishes at a web address,
unchanged, under the raw data folder ({cmd:$teamsRawData}), with a
provenance record beside it. It is for files a project keeps as published,
such as a statistical office's bulk files. Call it by hand when there is a
new edition, never from a pipeline run: a run reads the raw data folder and
never the network.{p_end}

{pstd}
The download goes to a temporary file first and is checked there: its size
and checksum, when the server gives them, and its content. A gzip file must
read to its end, whether it has one member or several, and a zip or Excel
file must list its contents. A download that fails a check
never reaches the folder.{p_end}

{pstd}
A file that is already there with the same content is kept, and the
download is added to its record. One with a different content stops the
command, unless {cmd:overwrite} is given.{p_end}

{pstd}
The file that {cmd:overwrite} replaces is never lost. It is kept first, with
its record, in the folder {bf:_superseded} beside it, in each place that is
overwritten, as
{it:name}{bf:__}{it:fetch time}{bf:__}{it:start of its SHA-256}{bf:.}{it:ext}.
The command shows the note {cmd:DOWNLOAD_REPLACED}, which says where and how
large it is (see {helpb dw_warnings}). A file that cannot be kept is not
replaced: in the raw data folder the command stops (error 603), and in the
deposit or on Z: it warns. The toolkit never deletes a kept file.{p_end}

{pstd}
Only an address that matches a pattern in {cmd:$dw_url_allowlist} is
downloaded, the rule {help dw_use:dw_use} has for a web address.{p_end}

{pstd}
In a producer session the file is saved in the deposit and copied to the Z:
drive when it is available; when only the copy fails, the command says so
and the file stays saved, and the next call completes the copy. In a
reviewer session {cmd:$teamsRawData} is the reviewer's sandbox, and the
command stops if it is the deposit: a reviewer may download, to check that
the deposited files are still the publisher's, but never into the
deposit.{p_end}

{pstd}
From cso-toolkit 0.23.0, in a project whose {bf:cso_project.yml} sets
{bf:places}, a producer's download is kept in the repository, on Teams and on
Z:, as {help dw_save##places:dw_save} keeps a file. The command stops when the
copy on Teams cannot be made ({bf:SAVE_COPY_FAILED}); the original and its
record stay. An Excel workbook is compared by its content, in every project,
since SharePoint changes the rest of a file that is uploaded.{p_end}

{pstd}
The command needs Stata 17 or later: it downloads and checks the file with
Java. In Stata 16 it stops without downloading. Java makes the
connection, not Stata's own internet commands, so it may not use the
settings of {cmd:set httpproxy}; this was not tried behind a proxy.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:to(}{it:path}{cmd:)} is where to save the file, relative to
{cmd:$teamsRawData} and inside it: no {cmd:..}, drive or root. The name
ends in {cmd:.gz}, {cmd:.zip} or {cmd:.xlsx}, the types that can be
checked.{p_end}
{phang}{cmd:vintage()} is the edition, such as {cmd:vintage(2024)}; it is
written to the record.{p_end}
{phang}{cmd:overwrite} replaces a file whose content is different, and keeps
the one it replaces. Find out what changed first. Only a producer may use it. It was {cmd:replace} before
v0.21.0; that name stops with error 198.{p_end}
{phang}{cmd:fillz(}{it:word}{cmd:)}, in reviewer mode, says whether a file
that equals the deposit's and is not on Z: is added there, as in
{help dw_save##review:dw_save}: {bf:reproduced} (the default), {bf:all} or
{bf:none}. Without the option, {cmd:$dw_fill_z} decides.{p_end}

{pstd}
The command stops with the {bf:[cso_toolkit.dw_download_raw]} envelope for
an address, place or type that cannot be used (error 198), an address that
is not allowed, a reviewer's download into the deposit, a download that
fails a check, a different file without {cmd:overwrite}, {cmd:overwrite} in a
reviewer session or a provenance file
that cannot be read (459), a download that fails (631), a file that cannot
be written (603), and in Stata 16 (693).{p_end}

{marker record}{...}
{title:The record}

{pstd}
{it:file}{cmd:.provenance.json} has the fields {help dw_save:dw_save}
writes ({cmd:path}, {cmd:format}, {cmd:written_at}, {cmd:user},
{cmd:dw_mode}, {cmd:vintage}, {cmd:sha256}), so
{help dw_provenance_read:dw_provenance_read} reads it. Under
{cmd:metadata} it has the address ({cmd:url}), the size ({cmd:bytes}), the
time of the last download ({cmd:fetched_at}) and {cmd:downloads}: one entry
for every completed download, oldest first, with its time, user, size,
checksum, status, the date of the file on the server
({cmd:last_modified}) and, when the download replaced a file, the checksum
of that file ({cmd:replaced_sha256}) and the name it is kept under
({cmd:kept_as}). {cmd:written_at}, {cmd:user} and
{cmd:dw_mode} say who saved the file that is there now; they are empty for
a file that was placed by hand. Fields added by hand are kept.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}A publisher's file, saved under the raw data folder:{p_end}

{phang}{cmd:. dw_download_raw "$site/population.csv.gz", to("census/2024/population.csv.gz") vintage(2024)}{p_end}

{pstd}A second download finds the same file, and adds itself to the record:{p_end}

{phang}{cmd:. dw_download_raw "$site/population.csv.gz", to("census/2024/population.csv.gz") vintage(2024)}{p_end}
{phang}{cmd:. display "`r(status)'"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 24 tabbed}{...}
{synopt:{cmd:r(file)}}the place, as given in {cmd:to()}{p_end}
{synopt:{cmd:r(status)}}{bf:new}, {bf:same} or {bf:replaced}{p_end}
{synopt:{cmd:r(bytes)}}the size of the file{p_end}
{synopt:{cmd:r(sha256)}}its SHA-256{p_end}
{synopt:{cmd:r(last_modified)}}the date of the file on the server; empty when it gives none{p_end}
{synopt:{cmd:r(same_as_deposit)}}1 or 0: does the file equal the one at the same place under {cmd:$teamsRawDataCanonical}; empty when the deposit does not have it{p_end}
{synopt:{cmd:r(z)}}in reviewer mode, for a file equal to the deposit's: what Z: has at its place (see {help dw_save##review:dw_save}){p_end}
{synopt:{cmd:r(z_filled_by)}}who added the copy on Z:, when a review did{p_end}
{synopt:{cmd:r(path)}}the full path of the saved file{p_end}
{synopt:{cmd:r(warning)}}a copy to the deposit or to Z: that failed; empty otherwise{p_end}
{synopt:{cmd:r(note_codes)}}{cmd:DOWNLOAD_REPLACED} when a file was replaced; with the other results of {helpb dw_warnings}{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_download_raw()} in {bf:r/R/dw_download.R} and
{bf:python/src/dw_download.py}. See also
{help dw_download_files:dw_download_files}.{p_end}
