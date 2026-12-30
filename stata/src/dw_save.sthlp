{smcl}
{* *! version 1.14 30DEC2026}{...}
{viewerjumpto "Syntax" "dw_save##syntax"}{...}
{viewerjumpto "Description" "dw_save##description"}{...}
{viewerjumpto "Options" "dw_save##options"}{...}
{viewerjumpto "Mode contract" "dw_save##mode"}{...}
{viewerjumpto "Places" "dw_save##places"}{...}
{viewerjumpto "Overwrite" "dw_save##overwrite"}{...}
{viewerjumpto "The reviewer's check" "dw_save##review"}{...}
{viewerjumpto "Provenance sidecar" "dw_save##sidecar"}{...}
{viewerjumpto "Examples" "dw_save##examples"}{...}
{viewerjumpto "Returns" "dw_save##returns"}{...}
{viewerjumpto "Author" "dw_save##author"}{...}

{title:Title}

{phang}
{bf:dw_save} {hline 2} Save the data in memory (.dta, CSV or TSV) under the cso-toolkit IO contract.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_save} {cmd:,} {cmdab:file:name(}{it:string}{cmd:)} {cmdab:p:ath(}{it:string}{cmd:)} {cmdab:id:vars(}{it:string}{cmd:)}
{break}    [ {cmdab:meta:data(}{it:string asis}{cmd:)} {cmdab:inp:uts(}{it:file sha256} [{it:file sha256} ...]{cmd:)} {cmdab:ti:tle(}{it:string asis}{cmd:)} {cmdab:pro:ducer(}{it:string asis}{cmd:)}
{break}      {cmdab:so:urces(}{it:string asis}{cmd:)} {cmdab:con:tact(}{it:string}{cmd:)} {cmdab:vi:ntage(}{it:string}{cmd:)}
{break}      {cmdab:over:write}|{cmd:nooverwrite} {cmd:force} {cmd:allow_canonical_write} {cmd:nocompress} {cmd:nosidecar} {cmdab:take:over} {cmdab:orig:inal(}{it:word}{cmd:)} {cmd:noreview} {cmd:fillz(}{it:word}{cmd:)} ]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_save} is the Stata sibling of the R {bf:dw_save()} helper. It
enforces a five-step quality contract before writing:{p_end}

{phang}
1. {bf:Mode contract}: if {bf:$dw_mode == "reviewer"} and {it:path}
   resolves under a canonical root ({bf:$teamsWrkDataCanonical} /
   {bf:$teamsRawDataCanonical} / {bf:$teamsFolderCanonical}), under the
   Z: drive root ({bf:$dwZDrive}; v0.4.0 broadening) or in the
   OneDrive-synced Teams library ({it:.../UNICEF/<team> - Documents/060.DW-MASTER/...}),
   the call is BLOCKED (Stata error 459) unless {bf:allow_canonical_write}
   is passed. Slashes, a trailing slash, {it:.} and {it:..}, a relative
   path or root (read from the working folder) and, on Windows, letter
   case do not matter; a root matches whole folder names only (v1.4).{p_end}

{phang}
2. {bf:Path validation}: {it:path} must already exist; create it first
   with {help dw_mkdir:dw_mkdir} if needed.{p_end}

{phang}
3. {bf:Overwrite}: an existing file is replaced only when the overwrite
   rule allows it (see {help dw_save##overwrite:Overwrite}); otherwise the
   save stops with error 602 and writes nothing.{p_end}

{phang}
4. {bf:Row uniqueness}: {help dw_isid} checks {it:idvars}, as R's and
   Python's {bf:dw_save()} check theirs, and the save stops, writing
   nothing, if they do not identify every observation. One observation
   with a missing key is accepted; two with the same missing key are
   duplicates. The message names the file and lists up to five
   duplicates.{p_end}

{phang}
5. {bf:Write}: by the extension of {it:filename}: {bf:.csv}, {bf:.tsv},
   {bf:.csv.gz} and {bf:.tsv.gz} are written as text, the bytes R and
   Python write (LF line endings on every system, a field quoted only when
   it needs it, missing as an empty field, numbers to 15 significant
   digits; a gzipped file records no time and no name, so two saves of the
   same data are the same bytes; Java, Stata 17 or later); anything else
   is {bf:compress}ed (unless {bf:nocompress}) and saved as
   {it:path}/{it:filename}.dta. A value label is not written to a text
   file, its code is; a date or time variable is written as its display
   text.{p_end}

{pstd}
After saving, {cmd:dw_save} emits a {bf:.provenance.json} sidecar next
to the {bf:.dta} file recording when, who, mode, schema, idvars, isid
(the id variables as a JSON array of names, the key R and Python write),
and any caller-supplied metadata. It records Stata's native
{bf:datasignature} (a hash of the variables and values) and, when
{help shell} can run, the file's SHA-256 ({bf:sha256}), the key R and
Python compare.{p_end}

{pstd}
In producer mode the file and its sidecar are then copied to the deposit
(the same place below {bf:$teamsWrkDataCanonical} or
{bf:$teamsRawDataCanonical}) and to Z: ({bf:$dwZDrive}, when
{bf:$dw_z_available} is set), as R's and Python's {bf:dw_save()} do (since
v0.22.0; before, Stata wrote to {it:path} only). A copy that fails gives the
warning {bf:SAVE_MIRROR_FAILED}, and the save stands. So does one while Z: is
not connected ({bf:$dw_z_available} is 0), with the warning
{bf:SAVE_NO_Z_COPY}. When neither has a place
for the file, a producer's save stops with error 459 and writes nothing: for a
scratch file use Stata's {helpb save}. A producer's save to a path on Z: itself
stops too, because Z: holds the copy of the deposit. In reviewer mode, and with
no mode, nothing is copied, except a file written into the deposit with
{cmd:allow_canonical_write}, which goes to Z: with its record.{p_end}

{pstd}
The sidecar is written before the file takes its final name: {cmd:dw_save}
writes the file to Stata's temporary folder first, and copies it into place
last. A save that is cut short can leave a sidecar that does not match the
file, which every check reports, but never a new file without one.{p_end}

{marker options}{...}
{title:Options}

{phang}
{cmdab:filename(}{it:string}{cmd:)} — the file's name. Ending in
{bf:.csv}, {bf:.tsv}, {bf:.csv.gz} or {bf:.tsv.gz} it is written as text;
otherwise as {bf:.dta}, the extension added if omitted.{p_end}

{phang}
{cmdab:overwrite} and {cmd:nooverwrite} — replace an existing file, or
refuse to. With neither, the default of R and Python applies (see
{help dw_save##overwrite:Overwrite}).{p_end}

{phang}
{cmd:force} — with {cmd:overwrite}, replace a producer's deposit without
asking. A do-file that re-deposits on purpose passes both.{p_end}

{phang}
{cmdab:path(}{it:string}{cmd:)} — target directory (must exist).{p_end}

{phang}
{cmdab:idvars(}{it:string}{cmd:)} — variables that uniquely identify a
row, checked with {help dw_isid}; failure stops the save. After a comma,
{bf:isid}'s two options are accepted, as they were when {bf:dw_save}
called {bf:isid}: {cmd:missok} changes nothing, since one missing key is
already accepted, and {cmd:sort} sorts the data by {it:idvars} before
the save. Any other option stops the save (error 198).{p_end}

{phang}
{cmdab:metadata(}{it:string asis}{cmd:)} — pass-through key/value pairs,
semicolon-separated. Example: {cmd:metadata("key1 value1; key2 value2")}.
Written verbatim into the {bf:metadata} block of the sidecar.{p_end}

{phang}
{cmdab:inputs(}{it:file sha256} [{it:file sha256} ...]{cmd:)} — the input
files this output was built from, each followed by its SHA-256 (a name with
spaces in double quotes). Written to the sidecar as {bf:metadata.inputs},
an array of {bf:{"file": ..., "sha256": ...}} records, the record R and
Python write from {bf:metadata = list(inputs = ...)}.
{help dw_provenance_diff:dw_provenance_diff} compares it between two runs
to say whether the new run reproduced the previous one. The hashes can come
from the manifest of R or Python's {bf:dw_fetch_inputs()}, or from the
internal {cmd:_dw_sha256 using} {it:file}, which returns {cmd:r(sha256)}.{p_end}

{phang}
{cmdab:title(}{it:string asis}{cmd:)},
{cmdab:producer(}{it:string asis}{cmd:)},
{cmdab:sources(}{it:string asis}{cmd:)},
{cmdab:contact(}{it:string}{cmd:)},
{cmdab:vintage(}{it:string}{cmd:)} — named convenience metadata fields.{p_end}

{phang}
{cmd:allow_canonical_write} — escape hatch for reviewer-mode writes
under canonical roots (DBM bootstraps only; never use in regular
review work), and for a producer's save straight on Z:.{p_end}

{phang}
{cmd:nocompress} — skip the {bf:compress} step.{p_end}

{phang}
{cmd:nosidecar} — skip writing the {bf:.provenance.json} sidecar (not
recommended; use only for one-off scratch saves). Ignored, with the warning
{bf:SAVE_ARGUMENT_IGNORED}, in a project that sets {bf:places}.{p_end}

{phang}
{cmdab:take:over} — in a multi-producer project ({bf:cso_project.yml},
see {help dw_collaboration}), replace the output even though its sidecar
shows an out-of-band change (the file's SHA-256 no longer matches) or a
concurrent write (another user wrote it after this session started, and
it did not arrive through git). Without it, {cmd:dw_save} stops with error
459. The takeover is recorded in the new sidecar. Reviewer sessions skip
the guards. In a project that sets {bf:places} it replaces, whatever the
collaboration model, a file of the deposit that has changed since this copy of
the repository last read or saved it (see {help dw_save##places:Places}).{p_end}

{phang}
{cmdab:orig:inal(}{it:word}{cmd:)} — {bf:teams} or {bf:z}: where the original of
this file is kept, for this call only, in a project whose
{bf:cso_project.yml} sets {bf:places}. Without it, the home of the file's folder
applies.{p_end}

{phang}
{cmd:noreview} — reviewer mode only: skip the check of the file against
the deposit (see {help dw_save##review:The reviewer's check}). Ignored in
any other mode, where there is no check.{p_end}

{phang}
{cmd:fillz(}{it:word}{cmd:)} — reviewer mode only: which files the check may
add to Z: when they are missing there. {bf:reproduced} (the default) adds
those the run reproduces, {bf:none} adds nothing, and {bf:all} does here
the same as {bf:reproduced} (it matters for {help dw_use}). Without the option, {bf:$dw_fill_z} decides.
Another word stops with error 198.{p_end}

{marker places}{...}
{title:Places}

{pstd}
From cso-toolkit 0.23.0, in a project whose {bf:cso_project.yml} sets
{bf:places}, a producer's save goes first to where the original of the file is
kept (the repository, unless the file or {cmd:original()} says Teams or Z:), and
is then copied to the other places. The record says where the original is and
where the copies are, and the repository always has a copy of the record.
{cmd:path()} and {cmd:filename()} name the file: the same path in the
repository, on Teams or on Z: means the same file.{p_end}

{pstd}
The save stops when the deposit has a version that this copy of the repository
has not read ({bf:FILE_DIFFERS}: read it first with {helpb dw_use}, or pass
{cmd:takeover}), when git would commit the file ({bf:SAVE_FILE_IN_GIT}), when
Teams cannot be reached ({bf:SAVE_PLACE_NOT_REACHED}) and when the copy to Teams
fails ({bf:SAVE_COPY_FAILED}). Without {bf:places} nothing changes.{p_end}

{marker overwrite}{...}
{title:Overwrite}

{pstd}
The rule R and Python follow (step 4, decision 1; #320). {cmd:overwrite}
replaces an existing file and {cmd:nooverwrite} refuses to. With neither, a
reviewer's write to the sandbox replaces the file (scratch outputs are
re-run freely), and every other write refuses to replace one: in producer
mode, in a session without {bf:$dw_mode}, and to a canonical target even
with {cmd:allow_canonical_write}. A refusal is error 602 with the
{bf:[cso_toolkit.dw_save]} message, and nothing is written.{p_end}

{pstd}
{bf:Changed in v1.8} (cso-toolkit 0.16.0): {cmd:dw_save} used to replace
every existing file. A script that re-runs a producer save, or runs without
{bf:$dw_mode}, now passes {cmd:overwrite}.{p_end}

{pstd}
{bf:Changed in v1.12} (cso-toolkit 0.21.0): in producer mode
{cmd:overwrite} alone no longer replaces a deposit. An interactive Stata
asks at the prompt; batch or console Stata stops with error 602. Pass
{cmd:force} as well to replace it without the question. The rule is the
same in R and Python.{p_end}

{pstd}
{bf:Shell.} The multi-producer guards, the sidecar's {bf:sha256} and its
ISO-8601 UTC {bf:written_at} need no Python (#334). Through {help shell}
they run the operating system's hasher ({bf:certutil} on Windows,
{bf:shasum} on macOS, {bf:sha256sum} on Linux; when the hasher fails,
Stata 17 or later hashes the file with the Java that ships with Stata,
and otherwise a file up to 1 MB is hashed in Mata), read the UTC time
({bf:reg query}
for the time-zone offset on Windows, or PowerShell's UTC clock when the
registry cannot be read or a {bf:TZ} variable is set; {bf:date -u}
elsewhere) and ask git; the
sidecar is read in Mata. They are internal {bf:_dw_*.ado} files, vendored
with the others. Each {help shell} call takes about a second and may
flash a console window on Windows. Where {help shell} cannot run, a
single-producer save still works (no {bf:sha256}; {bf:written_at} in
local time), and a multi-producer save stops unless {cmd:takeover} is
passed. It also stops when the UTC clock cannot be read (the concurrent
guard compares UTC times) or neither the operating system's hasher nor
Java runs (Mata hashes only files up to 1 MB, and the new file's size is
not known before saving). If the new file cannot be hashed after the save (another
program holding it), its data and sidecar are kept, the sidecar without
{bf:sha256}, and a multi-producer save stops with error 459: run it again
once the file is free.{p_end}

{pstd}
Unlike R and Python, Stata gives git no time limit
({bf:CSO_GIT_TIMEOUT} does not apply): {help shell} waits for the
command. The git calls are local and run with {bf:GIT_TERMINAL_PROMPT=0}
and {bf:--no-optional-locks}, so they cannot wait on a remote, a prompt
or a lock.{p_end}

{marker examples}{...}
{title:Examples}

{phang}
Producer-mode save with full metadata:{p_end}
{phang2}
{cmd:. dw_save, filename(dw_ws_water) path("$teamsWrkData/ws") idvars(REF_AREA INDICATOR TIME_PERIOD) ///}
{break}{cmd:    title("WASH indicators - UNICEF DW format") ///}
{break}{cmd:    producer("01_dw_prep/012_codes/ws/02_aggregate.do") ///}
{break}{cmd:    sources("JMP 2024; MICS6 latest") ///}
{break}{cmd:    contact("@karavan88") ///}
{break}{cmd:    vintage("2026-05")}
{p_end}

{phang}
The same data as CSV, replacing an earlier run's file:{p_end}
{phang2}
{cmd:. dw_save, filename(dw_ws_water.csv) path("$teamsWrkData/ws") idvars(REF_AREA INDICATOR TIME_PERIOD) overwrite force}
{p_end}

{phang}
Reviewer-mode bootstrap (rare):{p_end}
{phang2}
{cmd:. dw_save, filename(seed) path("$teamsRawDataCanonical/_apis/bootstrap") ///}
{break}{cmd:    idvars(key) allow_canonical_write}
{p_end}

{marker review}{...}
{title:The reviewer's check}

{pstd}
In reviewer mode {cmd:dw_save} writes to the sandbox and then checks the
file it wrote against the deposited file of the same place (the same path
under {bf:$teamsWrkDataCanonical}, or {bf:$teamsRawDataCanonical}), as R
and Python's {bf:dw_save()} do. One line says the result:{p_end}

{phang2}{bf:same} — the two files have the same bytes;{p_end}
{phang2}{bf:same rows} — the bytes differ, the rows and the columns do not (the rows compared by {cmd:idvars()} with {help dw_compare}, numbers within its default tolerance);{p_end}
{phang2}{bf:differs} — the bytes differ, and the rows or the columns differ, or the rows were not compared;{p_end}
{phang2}{bf:not deposited} — the deposit has no such file;{p_end}
{phang2}{bf:not checked} — the file could not be checked here, and the line says why: the deposit's folder is not on this machine (a library that is not synced); the deposited file has no provenance record and is too large to hash, or could not be hashed; its record holds no SHA-256 and the file is not there; or the file just written could not be hashed (no hasher runs). Its entry is written to the review file all the same.{p_end}

{pstd}
The deposited file's SHA-256, rows and user come from its provenance
record ({it:file}.provenance.json), so the file itself is not read. A
deposited file without a record is hashed when it is at most
{bf:$dw_review_hash_max} bytes (1 GiB unless set). When the bytes differ,
the rows of a .dta, .csv or .tsv are compared when both files are at most
{bf:$dw_review_compare_max} bytes (200 MiB unless set). A .dta holds the
time it was written, so two saves of the same data never have the same
bytes: its verdict rests on the rows. What reproduces is said like the
rest of {cmd:dw_save} (not with {bf:$dw_verbose} 0); what does not is said
always.{p_end}

{pstd}
When the profile sets {bf:$dw_records_dir} (a full path, or a folder under
{bf:$projectFolder}), each check of the working data is also written into
{it:dw_records_dir}/{it:folder}/review.yml, one file per folder of the
working data and one entry per file: the status, the producer (the user in
the deposit's record), the reviewer (the user of the session), the two
checksums and row counts, when the rows were compared how many were
added, removed and changed, and, when the columns differ, how many
columns were added and removed. The file covers the parts of the folder
the files written are in ({bf:covers}: each one's first subfolder, a
vintage, or {bf:.} for the folder's own files). It lists the deposited files
of those parts that were not rerun ({bf:not_rerun}) and the deposit's other
parts ({bf:not_covered}), and gives a verdict on the parts covered:
{bf:reproduces}, {bf:differs} or {bf:incomplete}. An entry stays while its
file is in the sandbox; one whose file is gone (an output renamed or
removed) is dropped, and said. The only date in it is the deposit's, and it holds no path. R,
Python and Stata write the same bytes, so a rerun with the same result
leaves it as it was (but for a {bf:.dta}, whose checksum changes with the
time it holds), and it can be committed. The reviewer's report,
report_reviewer.md, is written beside it from the same entries, with the time
of the review.{p_end}

{pstd}
In producer mode, with the same setting, each save of the working data puts an
entry into {it:dw_records_dir}/{it:folder}/produced.yml: who saved the file and
when, its rows, id variables and vintage, whether it changed since the last
deposit, whether it is in the deposit and on Z:, the codes of the warnings of
that save, and the files of {opt inputs()}. The producer's report,
report_producer.md, is written beside it from these entries. If they cannot be
written, the save stands and {bf:REPORT_NOT_WRITTEN} warns.{p_end}

{pstd}
A file that is {bf:same} or {bf:same rows} is also looked for on Z:, at the
same path below {bf:$dwZDrive}. If it is not there, the deposit's file and
its record are copied to Z:, and the record there gets the block
{bf:z_copy}, which says who added the copy, when and why (code
{bf:REVIEW_Z_FILLED}). Nothing on Z: is ever replaced: another file or
another record warns ({bf:REVIEW_Z_DIFFERS}), and a copy that cannot be
made warns too ({bf:REVIEW_Z_NOT_FILLED}). The verdict does not depend on
it. The entry's line {bf:z} says what Z: has: {bf:same}, {bf:filled} (a
review added it), {bf:differs}, {bf:missing}, {bf:no record},
{bf:not checked} or {bf:no Z:}.{p_end}

{pstd}
The check never stops a save: the file is written first, and a check that
fails is a warning. It does not run in producer mode, where the file
written is the deposit.{p_end}

{marker returns}{...}
{title:Returns}

{pstd}
{cmd:r(path)} — full path written{break}
{cmd:r(format)} — dta, csv, tsv, csv.gz or tsv.gz{break}
{cmd:r(overwrite)} — 1 if an existing file could be replaced{break}
{cmd:r(sidecar)} — path of the .provenance.json sidecar{break}
{cmd:r(n_rows)} — row count at write time{break}
{cmd:r(n_cols)} — column count at write time{break}
{cmd:r(datasignature)} — content hash from {bf:datasignature}{break}
{cmd:r(review)} — the reviewer's check: same, same rows, differs, not deposited or not checked; empty when there was no check{break}
{cmd:r(review_file)} — the review file the check was written into, when one was{break}
{cmd:r(z)} — in reviewer mode, what Z: has at the file's place{break}
{cmd:r(z_filled_by)} — who added the copy on Z:, when a review did{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (port).{p_end}
{pstd}
Original {bf:edukit_save} / {bf:savemetadata} by Diana Goldemberg,
World Bank EduAnalyticsToolkit
({browse "https://github.com/worldbank/EduAnalyticsToolkit":github.com/worldbank/EduAnalyticsToolkit}).{p_end}
