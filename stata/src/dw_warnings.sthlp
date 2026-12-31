{smcl}
{* *! version 1.0 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_warnings##syntax"}{...}
{viewerjumpto "Description" "dw_warnings##description"}{...}
{viewerjumpto "Options" "dw_warnings##options"}{...}
{viewerjumpto "Codes" "dw_warnings##codes"}{...}
{viewerjumpto "Examples" "dw_warnings##examples"}{...}
{viewerjumpto "Stored results" "dw_warnings##stored_results"}{...}

{title:Title}

{phang}
{bf:dw_warnings} {hline 2} The warnings and notes of this session that carry a code.

{marker syntax}{...}
{title:Syntax}

{p 8 16 2}
{cmd:dw_warnings} [{cmd:,} {opt clear} {opt from(#)}]

{marker description}{...}
{title:Description}

{pstd}
Some of the toolkit's warnings carry a code, so that a do-file, a check or a
language model can act on them without reading the sentence. The codes are the
same in R, Python and Stata. Each one is shown when it happens, whatever
{cmd:$dw_verbose} is, and kept; {cmd:dw_warnings} lists those kept and returns
them in {cmd:r()}.{p_end}

{pstd}
A finding is a warning, a note or a stop. A note is shown and kept but is not
a warning: a producer who fetches a new series sees {cmd:FETCH_NEW} as a
note. A stop is kept too, and the command then ends with error 459.{p_end}

{pstd}
Each command that can raise one also returns, in the same names, what it
raised itself; {helpb dw_run} returns {cmd:r(warning_codes)} only.
In a run of {helpb dw_run} that keeps records, the run's folder has
{bf:warnings.jsonl}, with one line of JSON for each finding.{p_end}

{marker options}{...}
{title:Options}

{phang}
{opt clear} also forgets them, so that the next call returns only what came
after.{p_end}

{phang}
{opt from(#)} leaves out the first {it:#} of the session.{p_end}

{marker codes}{...}
{title:Codes}

{pstd}
What to do about each is in Appendix C of the handbook, and in the message itself.{p_end}

{phang}
{cmd:AGGREGATE_NO_COUNTRY_COLUMN} {hline 2} {cmd:dw_aggregate_data_v2} found
no column of country codes, so its coverage counts rows, not countries. A
warning.{p_end}

{phang}
{cmd:AGGREGATE_ROWS_DROPPED} {hline 2} {cmd:dw_apply_time_window} keeps one
row per group, and a group held more than one series, or more than one row for
its latest year. A warning.{p_end}

{phang}
{cmd:ARGUMENT_RENAMED} {hline 2} The call uses the old name of an argument or
an option. A stop.{p_end}

{phang}
{cmd:COMPARE_CURRENT_EMPTY} {hline 2} {cmd:dw_compare} got no new rows, so
every row of the reference reports as removed. A warning.{p_end}

{phang}
{cmd:COMPARE_LOG_DIFFERS} {hline 2} {cmd:dw_log_compare} found rows added,
removed or changed against the deposited file. A warning. R only.{p_end}

{phang}
{cmd:COMPARE_REFERENCE_EMPTY} {hline 2} {cmd:dw_compare} has no reference to
compare with, so every row reports as added. A warning.{p_end}

{phang}
{cmd:COPY_DAMAGED} {hline 2} A file is not the one it should be: a copy or a
download is incomplete, or the file does not match the checksum on record. A
stop.{p_end}

{phang}
{cmd:DOWNLOAD_COPY_FAILED} {hline 2} A download, or a file {cmd:dw_unzip}
extracted, is saved in the raw data folder, but its copy to the deposit or to
Z: failed. A warning.{p_end}

{phang}
{cmd:DOWNLOAD_NO_MANIFEST} {hline 2} The files were downloaded, but the
manifest that lists them could not be written. A warning.{p_end}

{phang}
{cmd:DOWNLOAD_RECORD_NOT_COPIED} {hline 2} The record of a download was not
copied to a shared store. The files themselves are not affected. A warning.{p_end}

{phang}
{cmd:DOWNLOAD_REPLACED} {hline 2} A download, or {cmd:dw_unzip}, with
{cmd:overwrite} replaced a file that was different; the file it replaced is
kept. A note.{p_end}

{phang}
{cmd:DRIVE_NOT_MAPPED} {hline 2} {cmd:dw_map_drive} could not connect the
drive letter to the network share. A warning.{p_end}

{phang}
{cmd:FETCH_COPY_CHANGED} {hline 2} The frozen copy is not the file its record
describes: it was edited, damaged, or written only in part. A stop.{p_end}

{phang}
{cmd:FETCH_COPY_NOT_CHECKED} {hline 2} The SHA-256 of the frozen copy could
not be worked out on this computer, so the copy is read without checking that
it is the file its record describes. R and Python work it out themselves. A
warning.{p_end}

{phang}
{cmd:FETCH_DATES_MIXED} {hline 2} The copies of one source that a run read, or
that a file to publish was made from, were fetched far apart: more than
{cmd:$dw_fetch_max_spread} days, 90 when the project does not set it. A rule of
thumb, not proof that they disagree. A warning for a producer, a note for a
reviewer; it stops a publisher's {cmd:dw_publish}, unless {cmd:acknowledge()}
accepts it.{p_end}

{phang}
{cmd:FETCH_METADATA_RESERVED} {hline 2} {cmd:metadata} uses a name that the
toolkit sets itself; the record keeps the toolkit's value. A warning.{p_end}

{phang}
{cmd:FETCH_METADATA_UNNAMED} {hline 2} An entry of {cmd:metadata} has no name,
so the record leaves it out. A warning. R and Python only.{p_end}

{phang}
{cmd:FETCH_NEW} {hline 2} No frozen copy existed: the call reached the API and
froze the answer. A note for a producer, a warning for a reviewer.{p_end}

{phang}
{cmd:FETCH_NOT_DEPOSITED} {hline 2} The session read a copy from its own raw
data folder that the deposit does not have, or has in another version, so a
reviewer gets other data or none. A warning.{p_end}

{phang}
{cmd:FETCH_NOT_UTF8} {hline 2} The source sent text that is not valid UTF-8;
it is read as Latin-1. A warning. R and Python only.{p_end}

{phang}
{cmd:FETCH_NO_RECORD} {hline 2} The frozen copy has no provenance record, so
nothing says who fetched it, when, or whether it has changed since. A warning.{p_end}

{phang}
{cmd:FETCH_OLD} {hline 2} The frozen copy is older than the project's limit for
its source, {cmd:$dw_fetch_max_age}. Without that setting nothing is said. A
warning for a producer, a note for a reviewer; it stops a publisher's
{cmd:dw_publish}, unless {cmd:acknowledge()} accepts it.{p_end}

{phang}
{cmd:FETCH_OLD_FORMAT} {hline 2} The frozen copy is in a format of before
v0.21.0 that only one language reads (.rds or .pkl). A producer's read
converts it; Stata reads neither, and stops with FORMAT_NOT_SUPPORTED. A note for
a producer, a warning for a reviewer. R and Python only.{p_end}

{phang}
{cmd:FETCH_REPLACED} {hline 2} A producer's overwrite called the API again and
replaced the frozen copy; the copy it replaced is kept. A note.{p_end}

{phang}
{cmd:FETCH_REQUEST_DIFFERS} {hline 2} The call asks the source for something
other than what is frozen under this key. A stop.{p_end}

{phang}
{cmd:FETCH_REQUEST_NOT_COMPARED} {hline 2} Some or all of the request in the
record could not be compared with the call, so the copy is read without that
check. A note for a producer, a warning for a reviewer.{p_end}

{phang}
{cmd:FETCH_VERSION_IGNORED} {hline 2} The version of an SDMX flow was given
apart from the flow, and was not sent. A warning. R and Python only.{p_end}

{phang}
{cmd:FILE_DIFFERS} {hline 2} A file is not the same as the one it should equal
or would replace: two copies of the deposit, a staged copy that was edited, a
download, or an output that somebody else has written. A stop.{p_end}

{phang}
{cmd:FILE_EXISTS} {hline 2} The file is there already, and the call does not
say that it may be replaced. A stop.{p_end}

{phang}
{cmd:FILE_NOT_FOUND} {hline 2} The file to read is in none of the places the
call looked in. A stop.{p_end}

{phang}
{cmd:FORMAT_NOT_SUPPORTED} {hline 2} This language does not read or write the
type of the file. A stop.{p_end}

{phang}
{cmd:GROUP_COUNTRY_OUTSIDE} {hline 2} {cmd:dw_aggregate_groupings} got
countries that are in no group, so no group counts them. A warning.{p_end}

{phang}
{cmd:GROUP_SEVERAL_NAMES} {hline 2} The release of country groups gives a
country more than one UNICEF name; the first in byte order is used. A warning.{p_end}

{phang}
{cmd:KEYS_NOT_UNIQUE} {hline 2} The columns that should identify each row do
not: several rows have the same values. A stop.{p_end}

{phang}
{cmd:MANIFEST_NOT_COMMITTED} {hline 2} {cmd:dw_commit_manifests} committed
nothing: git did not answer or refused, or the repository is not on a branch.
Always stops.{p_end}

{phang}
{cmd:MANIFEST_NOT_FINISHED} {hline 2} A record was left out of the commit of
manifests, because Teams does not have the file it describes. Run
{cmd:dw_sync_places} on the folder.{p_end}

{phang}
{cmd:MERGE_HOW_DIFFERS} {hline 2} In {cmd:dw_merge}, one side has repeated
keys where {cmd:how} says that they are unique, or the reverse. A warning.{p_end}

{phang}
{cmd:NESTWEIGHT_MISSING_STRATUM} {hline 2} {cmd:dw_nestweight} got rows
without a stratum; their weight is 0. A warning.{p_end}

{phang}
{cmd:NETWORK_NOT_ALLOWED} {hline 2} This session may not reach the network or
this address: it is not a producer's, {cmd:dw_apis_allowed} is not on, or the
address is not in {cmd:dw_url_allowlist}. A stop.{p_end}

{phang}
{cmd:PLACES_DIFFER} {hline 2} {cmd:dw_sync_places} found files that are not
the same in the repository, on Teams and on Z:, or are not the ones their
records describe. They were left as they are.{p_end}

{phang}
{cmd:PLACES_NO_RECORD} {hline 2} A file has no record of who saved it: no
function of the toolkit wrote it. A note.{p_end}

{phang}
{cmd:POP_AGES_DIFFER} {hline 2} {helpb dw_pop} found countries whose population
by single ages does not add up to their total, by more than rounding explains.
The message says by how much. A warning.{p_end}

{phang}
{cmd:POP_OPTIONS} {hline 2} The options that {helpb dw_pop}, or the population
weights of {helpb dw_aggregate_groupings}, used, the ones left at their defaults
included. A note.{p_end}

{phang}
{cmd:POP_SCENARIOS_DIFFER} {hline 2} The UN's file with the other scenarios and
the warehouse, which has the medium one, do not have the same medium projection
for some countries. The message says by how much. A warning.{p_end}

{phang}
{cmd:POP_SOURCE_DEFAULT} {hline 2} A call did not name the source of the
population. It is the UN's from v0.25.0, and was the World Bank's before. A
warning.{p_end}

{phang}
{cmd:PROJECT_RECORD_NOT_UPDATED} {hline 2} {cmd:dw_set_collaboration} changed
the project's setting, but could not update the provenance record of a file. A
warning.{p_end}

{phang}
{cmd:PROVENANCE_OUTPUT_CHANGED} {hline 2} {cmd:dw_provenance_diff} found the
same inputs as in the previous run, but another output. A warning.{p_end}

{phang}
{cmd:PUBLISH_COPIES_DIFFER} {hline 2} The deposit and Z: hold different
versions of the file to publish, or of its record. Stops a publisher's
session; a warning in a producer's.{p_end}

{phang}
{cmd:PUBLISH_FILE_MISSING} {hline 2} The file to publish is not in the
deposit, or not on Z:. Stops a publisher's session; a warning in a
producer's.{p_end}

{phang}
{cmd:PUBLISH_MANIFEST_DIFFERS} {hline 2} The manifest of the file in this
branch describes another version than the deposit has. Only in a project that
sets {cmd:places}. Stops a publisher's session; a warning in a
producer's.{p_end}

{phang}
{cmd:PUBLISH_MANIFEST_MISSING} {hline 2} This branch has no committed manifest
of the file to publish. Only in a project that sets {cmd:places}. Stops a
publisher's session; a warning in a producer's.{p_end}

{phang}
{cmd:PUBLISH_NOT_CHECKED} {hline 2} One of the two places could not be
checked: the deposit, its raw data folder or Z: cannot be reached, the file
cannot be read, or the file has no place there. Stops a publisher's session; a warning in a
producer's.{p_end}

{phang}
{cmd:PUBLISH_RECORD_DIFFERS} {hline 2} The file to publish is not the one its
record describes: the record has another SHA-256, so the file was changed
after it was saved. For an Office file, which SharePoint changes on upload,
it is raised only when the record has the checksum of an Excel workbook's
content and the content differs. Stops a publisher's session; a warning in a producer's.{p_end}

{phang}
{cmd:PUBLISH_RECORD_MISSING} {hline 2} The record beside the file to publish
is not in the deposit, or not on Z:. Stops a publisher's session; a warning in
a producer's.{p_end}

{phang}
{cmd:RECORD_NOT_READABLE} {hline 2} The record that should be beside a file is
missing, cannot be read, or is of another kind, so the file cannot be checked.
A stop.{p_end}

{phang}
{cmd:REGISTER_FINDINGS} {hline 2} The indicator register has findings of a
kind that warns. The message names the kind and lists the first five. A
warning. R only.{p_end}

{phang}
{cmd:REPORT_COLUMN_NOT_FOUND} {hline 2} {cmd:dw_generate_markdown_report} did
not find the column of values, so the report has no summary statistics. A
warning.{p_end}

{phang}
{cmd:REPORT_NOT_WRITTEN} {hline 2} The file was saved, but the producer's
report in the folder for records could not be brought up to date. A
warning.{p_end}

{phang}
{cmd:REVIEW_CHECK_FAILED} {hline 2} The file was saved, but it could not be
checked against the deposit, or the review file could not be written. A
warning.{p_end}

{phang}
{cmd:REVIEW_MANIFEST_DIFFERS} {hline 2} The deposit has another version of a
file than the manifest in this branch describes. Pull the branch.{p_end}

{phang}
{cmd:REVIEW_NO_FOLDER} {hline 2} The folder for records in the project profile
cannot be used, so no review file was written. A warning.{p_end}

{phang}
{cmd:REVIEW_Z_DIFFERS} {hline 2} A reviewer's run reproduces a file, but Z:
has a different file or record at its place. Nothing on Z: is replaced; when it
has the older one, {helpb dw_replace_z} replaces it. A warning.{p_end}

{phang}
{cmd:REVIEW_Z_FILLED} {hline 2} A reviewer's run reproduces a file that was not
on Z:, or had no record there, so the deposit's copy was added. A
warning.{p_end}

{phang}
{cmd:REVIEW_Z_NOT_FILLED} {hline 2} A reviewer's run reproduces a file that is
not complete on Z:, and the copy could not be added. A warning.{p_end}

{phang}
{cmd:REVIEW_Z_NOT_REPLACED} {hline 2} {cmd:dw_replace_z} did not replace a copy on
Z:: it is not older than the deposit's file, the deposit's file is not one to
copy, or the copy could not be made. Z: is as it was.{p_end}

{phang}
{cmd:REVIEW_Z_NO_DATE} {hline 2} {cmd:dw_replace_z} cannot tell how old the copy on
Z: is. Compare the two files, and call again with {cmd:no_record} if the deposit
has the right one.{p_end}

{phang}
{cmd:REVIEW_Z_REPLACED} {hline 2} A reviewer replaced an old copy on Z: with the
deposit's file and record. The old copy is kept in {bf:_superseded}. A
note.{p_end}

{phang}
{cmd:RUN_OUTPUT_EMPTY} {hline 2} {cmd:dw_run}, asked to load outputs, found
none in the plan for a part of the selection, or found no row of a code in a
deposited file. A warning.{p_end}

{phang}
{cmd:RUN_RECORD_INCOMPLETE} {hline 2} The record of a run could not be
completed or copied, or its lists lack a file that was read or fetched. The
outputs are not affected. A warning.{p_end}

{phang}
{cmd:SAVE_ARGUMENT_IGNORED} {hline 2} An option of a save had no effect: in a
project whose {bf:cso_project.yml} sets {bf:places}, {cmd:nosidecar}; in R and
Python also {cmd:mirror_to_z}. A warning.{p_end}

{phang}
{cmd:SAVE_COPY_FAILED} {hline 2} In a project whose {bf:cso_project.yml} sets
{bf:places}, the file was saved where its original is kept, but the copy to the
deposit on Teams failed. The original is kept. A stop.{p_end}

{phang}
{cmd:SAVE_FILE_IN_GIT} {hline 2} Git would commit the file: its folder in the
repository is not in {bf:.gitignore}. Nothing was saved, or copied there from
the deposit. A stop.{p_end}

{phang}
{cmd:SAVE_MIRROR_FAILED} {hline 2} The file was saved, but its copy to the
deposit or to Z:, or the copy of its record, failed. A warning.{p_end}

{phang}
{cmd:SAVE_NO_Z_COPY} {hline 2} The file was saved in the deposit, but Z: is not
connected, so it has no copy there, or an earlier one. A warning.{p_end}

{phang}
{cmd:SAVE_PLACE_NOT_REACHED} {hline 2} A place that the file must be saved in
cannot be reached: the deposit on Teams, or Z: when the original is kept there.
Nothing was written. A stop.{p_end}

{phang}
{cmd:SAVE_RECORD_INCOMPLETE} {hline 2} The file was written, but its
provenance record was not, or lacks the file's SHA-256. A warning.{p_end}

{phang}
{cmd:SOURCE_NO_ANSWER} {hline 2} The source could not be reached or did not
answer in time. A stop.{p_end}

{phang}
{cmd:SOURCE_REFUSED} {hline 2} The source answered with an error, such as 404
(not found), 401 or 403 (not allowed) or 429 (too many requests). A
stop.{p_end}

{phang}
{cmd:STAGE_SOURCE_CHANGED} {hline 2} The deposited file changed after it was
staged; the staged copy is the one read. A warning.{p_end}

{phang}
{cmd:SYNC_BEHIND_TARGET} {hline 2} The vendored toolkit is older than the
release the repository says it should have. A warning.{p_end}

{phang}
{cmd:SYNC_FILES_REMOVED} {hline 2} The new release no longer has some of the
vendored files; they are kept. A warning.{p_end}

{phang}
{cmd:SYNC_NAMES_REMOVED} {hline 2} Scripts of the repository call functions,
or use arguments, that the newer release removes. A warning. R and Python
only.{p_end}

{phang}
{cmd:SYNC_NEWER_RELEASE} {hline 2} A newer release of the toolkit than the
vendored one is available. Shown only when {cmd:cso_toolkit_check} is asked to
say what it finds. A note.{p_end}

{phang}
{cmd:SYNC_NO_YAML} {hline 2} The package that reads YAML files is not
installed, so the vendored copy was not checked. A warning. R and Python only.{p_end}

{phang}
{cmd:SYNC_PINS_DIFFER} {hline 2} The R, Python and Stata copies in the
repository come from different releases of the toolkit. A warning.{p_end}

{phang}
{cmd:SYNC_TAG_MOVED} {hline 2} The release the repository vendored now points
to another commit. A warning.{p_end}

{phang}
{cmd:UNZIP_FILES_OLD} {hline 2} The zip was replaced since {cmd:dw_unzip}
extracted some of the files in its folder, so those files are of the earlier
zip. A warning.{p_end}

{phang}
{cmd:USE_CELLS_AS_MISSING} {hline 2} In a text file, a column of numbers held
cells such as {cmd:NaN} or {cmd:#N/A}, which are read as missing. A
warning.{p_end}

{phang}
{cmd:USE_COLS_NOT_MATCHED} {hline 2} With {cmd:cols_lenient}, none of the
columns asked for is in the file, or the file's columns could not be listed
first. A warning. R only.{p_end}

{phang}
{cmd:USE_COPIES_DIFFER} {hline 2} The deposited file and its copy on Z: are
not the same, or the copy is missing. The deposited file is the one read. A
warning.{p_end}

{phang}
{cmd:USE_COPY_UPDATED} {hline 2} In a project that sets {cmd:places}, the
deposit had a newer file than the one last read or saved in the repository. It
was copied there and read, and the earlier one is kept in {cmd:_superseded}. A
note.{p_end}

{phang}
{cmd:USE_FILE_CHANGED} {hline 2} The file is not the one its record describes:
its SHA-256 differs, or Stata's data signature. The data were read. A
warning.{p_end}

{phang}
{cmd:USE_FROZEN_ROOT_NOT_SET} {hline 2} The profile does not say where files
frozen from the web are kept, so the working folder is used, where nobody else
finds them. A warning.{p_end}

{phang}
{cmd:USE_LOCAL_CHANGED} {hline 2} In a project that sets {cmd:places}, another
program changed the file in the repository since it was last read or saved. The
changed file was read, and the deposit has the earlier one. A warning.{p_end}

{phang}
{cmd:USE_LOCAL_COPY} {hline 2} The place that has the original could not be
reached, or does not have the file, and a copy that nothing confirms was read:
a reviewer's local copy or, in a project that sets {cmd:places}, the producer's
file in the repository or the copy on Teams. A warning.{p_end}

{phang}
{cmd:USE_RECORD_NOT_WRITTEN} {hline 2} {cmd:dw_use} read the file, or
{cmd:dw_unzip} extracted the zip, but could not write what a read leaves
behind: the record of a file that has none, the list of the files read, or the
report. A warning.{p_end}

{phang}
{cmd:USE_Z_COPY} {hline 2} The copy on Z: was read, because the deposit does
not have the file or cannot be reached. A warning.{p_end}

{phang}
{cmd:WRITE_NOT_ALLOWED} {hline 2} The call would write where this session may
not: in the deposit or on Z: from a reviewer's session, straight on Z: from a
producer's, or in something only a producer changes. A stop.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_warnings}{p_end}
{phang}{cmd:. if r(n_warnings) > 0 display "`r(warning_codes)'"}{p_end}
{phang}{cmd:. dw_warnings, clear}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{p2col 5 22 26 2: Scalars}{p_end}
{synopt:{cmd:r(n_warnings)}}the number of warnings{p_end}
{synopt:{cmd:r(n_notes)}}the number of notes{p_end}
{synopt:{cmd:r(n_stops)}}the number of stops{p_end}

{p2col 5 22 26 2: Macros}{p_end}
{synopt:{cmd:r(warning_codes)}}the code of each warning, in the order they came{p_end}
{synopt:{cmd:r(note_codes)}}the code of each note{p_end}
{synopt:{cmd:r(stop_codes)}}the code of each stop{p_end}
{synopt:{cmd:r(warning}{it:#}{cmd:_}{it:field}{cmd:)}}a field of warning {it:#}{p_end}
{synopt:{cmd:r(note}{it:#}{cmd:_}{it:field}{cmd:)}}a field of note {it:#}{p_end}
{synopt:{cmd:r(stop}{it:#}{cmd:_}{it:field}{cmd:)}}a field of stop {it:#}{p_end}

{pstd}
The fields are {cmd:code}, {cmd:level}, {cmd:function}, {cmd:mode},
{cmd:user}, {cmd:language}, {cmd:toolkit_version}, {cmd:at} (UTC),
{cmd:message}, {cmd:why}, {cmd:fix} and, when the finding is about a file,
{cmd:path}, {cmd:sha256}, {cmd:fetched_at}, {cmd:fetched_by} and
{cmd:fetched_with} (the language). A field that is not known is empty.{p_end}

{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office).{p_end}
