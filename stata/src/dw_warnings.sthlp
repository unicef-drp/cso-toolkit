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
{helpb dw_api_fetch}, {helpb dw_download_raw} and {helpb dw_download_files} also
return, in the same names, what they raised themselves.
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

{phang}
{cmd:DOWNLOAD_REPLACED} {hline 2} A download with {cmd:overwrite} replaced a file
that was different; the file it replaced is kept. A note.{p_end}

{phang}
{cmd:FETCH_COPY_CHANGED} {hline 2} The frozen copy is not the file its record
describes: it was edited, damaged, or written only in part. A stop.{p_end}

{phang}
{cmd:FETCH_NEW} {hline 2} No frozen copy existed: the call reached the API and
froze the answer. A note for a producer.{p_end}

{phang}
{cmd:FETCH_NO_RECORD} {hline 2} The frozen copy has no provenance record, so
nothing says who fetched it, when, or whether it has changed since.{p_end}

{phang}
{cmd:FETCH_OLD_FORMAT} {hline 2} R and Python only: the copy is in a format of
before v0.21.0 that one language alone reads. In Stata such a copy stops the
command, without a code.{p_end}

{phang}
{cmd:FETCH_NOT_DEPOSITED} {hline 2} The session read a copy from its own raw
data folder that the deposit does not have, or has in another version, so a
reviewer gets other data or none. Stata writes a fetch to that folder only, so
this is shown until somebody deposits the file. A warning.{p_end}

{phang}
{cmd:FETCH_REPLACED} {hline 2} A producer's {cmd:overwrite} called the API again
and replaced the frozen copy; the copy it replaced is kept. A note.{p_end}

{phang}
{cmd:FETCH_REQUEST_DIFFERS} {hline 2} The call asks the source for something
other than what is frozen under this key. A stop.{p_end}

{phang}
{cmd:FETCH_REQUEST_NOT_COMPARED} {hline 2} Some or all of the request in the
record could not be compared with the call. A note for a producer.{p_end}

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
