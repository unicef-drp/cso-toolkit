{smcl}
{* *! version 1.0 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_download_files##syntax"}{...}
{viewerjumpto "Description" "dw_download_files##description"}{...}
{viewerjumpto "Options" "dw_download_files##options"}{...}
{viewerjumpto "The manifest" "dw_download_files##manifest"}{...}
{viewerjumpto "Examples" "dw_download_files##examples"}{...}
{viewerjumpto "Stored results" "dw_download_files##stored_results"}{...}
{viewerjumpto "Author" "dw_download_files##author"}{...}

{title:Title}

{phang}
{bf:dw_download_files} {hline 2} Download a list of source files, and keep a manifest of the download

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_download_files} [{cmd:using} {it:list.csv}] {cmd:,} {cmdab:sec:tor(}{it:name}{cmd:)}
[{cmdab:vin:tage(}{it:string}{cmd:)} {cmd:overwrite(}{it:keys}{cmd:)} {cmd:frame(}{it:name}{cmd:)} {cmd:fillz(}{it:word}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_download_files} downloads each file of a list as
{help dw_download_raw:dw_download_raw} does, such as the files of one
edition of a source. A file that fails does not stop the others: the errors
come together at the end, and the command then stops with error 459.{p_end}

{pstd}
The list has one row per file and three columns, all text: {cmd:key} (a
short name without spaces, different for each file), {cmd:url} (the
address) and {cmd:rel_path} (the place, relative to the raw data folder).
It is a CSV file named with {cmd:using}, for example one kept with the
project's metadata, or the data in memory. The data in memory is not
changed.{p_end}

{pstd}
The command needs Stata 17 or later, as {cmd:dw_download_raw} does.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:sector()} is the sector the files belong to: the manifest goes
to its folder of the records. One name, of letters, digits, dots, dashes
and underscores.{p_end}
{phang}{cmd:vintage()} is the edition, written to each file's record and
to the manifest.{p_end}
{phang}{cmd:overwrite(}{it:keys}{cmd:)} names, by their key, the files that
may replace a file with a different content. None by default; only a
producer may use it. It was {cmd:replace()} before v0.21.0; that name stops
with error 198.{p_end}
{phang}{cmd:frame(}{it:name}{cmd:)} puts the files that were downloaded in
a frame: {bf:key}, {bf:file}, {bf:status}, {bf:bytes}, {bf:sha256},
{bf:last_modified}, {bf:same_as_deposit}, {bf:z}, {bf:z_filled_by}.{p_end}
{phang}{cmd:fillz(}{it:word}{cmd:)}, in reviewer mode, says whether a file
that equals the deposit's and is not on Z: is added there, as in
{help dw_save##review:dw_save}: {bf:reproduced} (the default), {bf:all} or
{bf:none}. Without the option, {cmd:$dw_fill_z} decides.{p_end}

{marker manifest}{...}
{title:The manifest}

{pstd}
When the project profile sets {cmd:$dw_records_dir} (and
{cmd:$projectFolder}), the download leaves {cmd:download.json} in a folder
of its own beside the folders of the runs:
{it:dw_records_dir}{cmd:/}{it:sector}{cmd:/runs/}{it:run}{cmd:/}, where
{it:run} is the time the download began (UTC), the mode and the user, as
{help dw_run:dw_run} names a run. It says who downloaded, when, in which
mode and from which commit, and has one entry for every file of the list,
also for one that failed: its {cmd:key}, {cmd:file}, {cmd:url},
{cmd:status} ({bf:new}, {bf:same}, {bf:replaced} or {bf:failed}),
{cmd:bytes}, {cmd:sha256}, {cmd:last_modified}, {cmd:same_as_deposit},
{cmd:z}, {cmd:z_filled_by}, and the {cmd:error} of a file that failed. It is written before the errors stop
the command.{p_end}

{pstd}
A producer's download copies the folder to the shared stores (the same
path under {cmd:$teamsFolderCanonical} and, when it is available,
{cmd:$dwZDrive}), where it is added and never replaced; a reviewer's stays
on the reviewer's computer. Without {cmd:$dw_records_dir} no manifest is
written, and the command says so.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}The files of one edition, listed in a CSV file:{p_end}

{phang}{cmd:. dw_download_files using "$repo/census_files.csv", sector(census) vintage(2024) frame(got)}{p_end}
{phang}{cmd:. frame got: list key status}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 20 tabbed}{...}
{synopt:{cmd:r(n)}, {cmd:r(n_failed)}}files listed, and failed{p_end}
{synopt:{cmd:r(keys)}}the keys, in the order of the list{p_end}
{synopt:{cmd:r(status)}}each file's status: {bf:new}, {bf:same}, {bf:replaced} or {bf:failed}{p_end}
{synopt:{cmd:r(sha256)}}each file's SHA-256, in double quotes; empty for a file that failed{p_end}
{synopt:{cmd:r(record)}}the path of the manifest; empty when none was written{p_end}
{synopt:{cmd:r(note_codes)}}{cmd:DOWNLOAD_REPLACED} for each file replaced; with the other results of {helpb dw_warnings}{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_download_files()} in {bf:r/R/dw_download.R} and
{bf:python/src/dw_download.py}.{p_end}
