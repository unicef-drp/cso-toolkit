{smcl}
{* *! version 1.5 25DEC2026}{...}
{viewerjumpto "Syntax" "dw_use##syntax"}{...}
{viewerjumpto "Description" "dw_use##description"}{...}
{viewerjumpto "Options" "dw_use##options"}{...}
{viewerjumpto "Mode contract" "dw_use##mode"}{...}
{viewerjumpto "Z: integrity" "dw_use##z_integrity"}{...}
{viewerjumpto "Remote URLs" "dw_use##remote"}{...}
{viewerjumpto "Examples" "dw_use##examples"}{...}
{viewerjumpto "Returns" "dw_use##returns"}{...}
{viewerjumpto "Author" "dw_use##author"}{...}

{title:Title}

{phang}
{bf:dw_use} {hline 2} Read a file under the cso-toolkit IO contract.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_use} {cmd:,} {cmdab:file:name(}{it:string}{cmd:)}
{break}    [ {cmdab:p:ath(}{it:string}{cmd:)} {cmd:as(}{it:string}{cmd:)} {cmdab:col:s(}{it:string}{cmd:)}
{break}      {cmdab:verify_z(}{it:string}{cmd:)} {cmd:case(}{it:string}{cmd:)} {cmd:fillz(}{it:word}{cmd:)} {cmd:norecord}
{break}      {cmd:nofallback_canonical} ]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_use} is the Stata sibling of the R {bf:dw_use()} helper. It
reads a file from the warehouse, dispatching on the extension, and
applies the v0.4.0 mode-contract resolution order plus a non-blocking
Z: drive integrity check on canonical reads.{p_end}

{pstd}
Supported extensions on the Stata side: {bf:.dta}, {bf:.csv},
{bf:.tsv}, {bf:.csv.gz} and {bf:.tsv.gz} (decompressed with Java, Stata 17
or later; {help dw_save} writes all four), {bf:.xlsx} and {bf:.xlsm} (the
first sheet; macros are ignored). For {bf:.parquet} / {bf:.rds} route the producer pipeline
through R or Python and {bf:dw_save()} the result to {bf:.dta} before
calling {cmd:dw_use} from Stata.{p_end}

{pstd}
In a CSV or TSV, a cell that is exactly {bf:NA} is read as missing, as R and
Python read it. So is a cell of whitespace only, quoted or not: spaces,
tabs, a no-break space or any other Unicode space (#320). Each column that
is then wholly numeric becomes numeric. A CSV or TSV is read as UTF-8, as
R and Python read it and {help dw_save:dw_save} writes it.{p_end}

{pstd}
In an {bf:.xlsx} or {bf:.xlsm} the same cells are missing: a blank, a cell
that is exactly {bf:NA} and a cell of whitespace only (#605). A column of
numbers or dates with such a cell is one of numbers or dates; a column that
holds any other text stays text. In such a column a number is written as
{bf:0.5}, a logical value as {bf:TRUE} or {bf:FALSE}, and a date as the
number Excel holds for it (43832 for 2 January 2020), as in R and Python. No
other spelling is missing: {bf:None}, {bf:NULL} or {bf:N/A} is text, in every
file type.{p_end}

{pstd}
In a CSV or TSV, a column whose other cells are all numbers has one more rule:
{bf:NaN}, {bf:nan}, {bf:NAN} and Excel's error values in capitals, such as
{bf:#N/A} and {bf:#DIV/0!}, are missing, as in R and Python. The warning
{bf:USE_CELLS_AS_MISSING} gives the columns, the spellings and how many cells
there are. In a column of text they are text.{p_end}

{marker mode}{...}
{title:Mode contract (v0.4.0)}

{pstd}
The read resolution order depends on {bf:$dw_mode}.{p_end}

{phang}
{bf:Producer / unknown mode (v0.3.0 preserved).} Local-first: try the
literal path first; if missing and {bf:nofallback_canonical} is not
set, retry under the canonical equivalent
({bf:$teamsRawDataCanonical}, {bf:$teamsWrkDataCanonical} or
{bf:$teamsFolderCanonical}).{p_end}

{phang}
{bf:Reviewer and publisher mode.} Network-first: try the Teams canonical
equivalent first, then the Z: drive mirror (when {bf:$dw_z_available} is 1 or
TRUE, and {bf:$dwZDrive} and {bf:$teamsFolderCanonical} are set), also for a
file asked for by its path in the deposit, with the warning {bf:USE_Z_COPY},
then fall back to the repo-local
literal path with an envelope-shaped provenance warning. If all four
miss, the helper aborts with the "contact the sector producer"
envelope (Stata error 601).{p_end}

{marker places}{...}
{title:Places}

{pstd}
From cso-toolkit 0.23.0, in a project whose {bf:cso_project.yml} sets
{bf:places}, a producer reads the file of the repository. {cmd:path()} and
{cmd:filename()} name the file: the same path in the repository, on Teams or on
Z: means the same file. First the read compares it with the deposit's file and
with the one last read or saved here:{p_end}

{phang}
o  The deposit's file is new or has changed: it is copied into the repository
and read. An earlier one is kept in {bf:_superseded} beside it, and the read
says so ({bf:USE_COPY_UPDATED}). Keeping it needs Stata 17 or later; Stata 16
stops instead.{p_end}

{phang}
o  The file here was changed by another program: it is read, with the warning
{bf:USE_LOCAL_CHANGED}.{p_end}

{phang}
o  Both have changed, or the deposit has a different file that was never read
here: the read stops ({bf:FILE_DIFFERS}).{p_end}

{phang}
o  Teams cannot be reached, or does not have the file: the one here is read,
with the warning {bf:USE_LOCAL_COPY}. When neither has it, the copy on Z: is
read ({bf:USE_Z_COPY}).{p_end}

{pstd}
A file whose original is kept on Teams or on Z: is read there. A reviewer and a
publisher read the deposit, as in other projects. {cmd:nofallback_canonical}
reads the path as it is given. Without {bf:places} nothing changes.{p_end}

{marker z_integrity}{...}
{title:Z: drive integrity check}

{pstd}
For canonical reads (path under {bf:$teamsFolderCanonical}), when
{bf:$dw_z_available} is 1 or TRUE, the helper optionally compares the Teams
primary against the Z: mirror. Cheap default {bf:verify_z(size)} compares byte counts; {bf:verify_z(sha256)}
loads both sides in turn and compares Stata-native {bf:datasignature}
content hashes; {bf:verify_z(off)} disables the check. Failures emit a
warning but do NOT abort the read -- the integrity status is surfaced
in {bf:r(z_status)} for callers that want to act on it.{p_end}

{pstd}
The sibling {bf:.provenance.json} sidecar (when present) is parsed
for the recorded {bf:datasignature}; the helper computes the live
signature post-read and reports mismatches via {bf:r(prov_status)}.
This is also non-blocking.{p_end}

{pstd}
In a run of {helpb dw_run} that keeps records, the file is listed in
{bf:inputs.jsonl} in the run's folder, with its size, its SHA-256 and what its
record says.{p_end}

{marker records}{...}
{title:What a read records}

{pstd}
In a session with a {bf:$dw_mode}, a read of a file of the deposit leaves:{p_end}

{phang2}- {bf:A record, when the file has none.} A producer's read writes
{it:file}{bf:.provenance.json} beside the file, and on Z: when the copy there
is the same file. A reviewer or a publisher writes nothing in the deposit:
theirs is {it:dw_records_dir}/{it:folder}/read/{it:file}{bf:.json}. It has the
file's SHA-256, size and date, its rows and columns (of the first sheet, for a
workbook), and who read it, when and with what. Its {bf:record_origin} is
{bf:read}, and {bf:written_at} and {bf:user} are empty: nobody recorded who
saved the file. Such a record does not count as the producer's:
{helpb dw_publish} still stops. A record that is there is never changed;
{helpb dw_save}, a download or a fetch writes its own in its place.{p_end}
{phang2}- {bf:A line in} {it:dw_records_dir}/{it:folder}/{bf:reads.yml}, and in
the section "Files read" of that folder's report for the session's mode, which
is written when it is not there. Neither says that the file was reproduced or
compared. A file that {helpb dw_unzip} extracted gets no line when its zip is
listed for the same role.{p_end}

{pstd}
When the file is not the one its record describes, the read warns with
{bf:USE_FILE_CHANGED}; SharePoint changes Office files on upload, so an Excel
workbook is judged by the checksum of its content in the record
({bf:content_sha256}), and nothing is said of a workbook whose record has none. What cannot be written warns
with {bf:USE_RECORD_NOT_WRITTEN}, and the data are read all the same. The
option {cmd:norecord}, or {bf:$dw_record_reads} set to 0, turns the records
off.{p_end}

{marker remote}{...}
{title:Remote URLs (the URL freeze)}

{pstd}
A {cmd:filename()} (or {cmd:path()}{bf:/}{cmd:filename()}) that starts
with {bf:http://} or {bf:https://} is read through the remote-URL freeze,
as in R and Python:{p_end}

{phang2}- The region release file, {bf:country_region.csv} of the Country
and Region Metadata release (a raw GitHub URL, at any ref), stops with
error 459 in every mode, before the allowlist: {helpb dw_groupings} reads
it, and a copy frozen here would sit unchecked at the path it reads.
Stata does not fetch the release; a producer fetches it once with R's or
Python's {bf:dw_groupings()}.{p_end}
{phang2}- The URL must match a pattern in {bf:$dw_url_allowlist}, a list of
quoted regular expressions; an empty list reads no URL. {helpb dw_default_unicef_allowlist}{cmd:, set}
puts the two unicef-drp GitHub patterns there. Otherwise it stops with
error 459.{p_end}
{phang2}- The frozen copy is {it:root}{bf:/}{it:URL without its scheme},
where {it:root} is {bf:$dw_frozen_root}, else
{bf:$githubFolder/_frozen}, else {it:<pwd>}{bf:/_frozen}. A frozen copy
on disk is read as it is ({bf:r(resolution)} = {bf:frozen_url}).{p_end}
{phang2}- In reviewer mode a missing copy stops with error 459: a reviewer
never fetches.{p_end}
{phang2}- Otherwise the URL is downloaded once with Stata's {cmd:copy}, and a
{it:copy}{bf:.provenance.json} sidecar records {bf:url}, {bf:sha256},
{bf:bytes}, {bf:fetched_at}, {bf:fetched_by} and {bf:dw_mode}, as R and
Python write it. Commit the frozen file and its sidecar so later runs
read the same bytes.{p_end}

{marker options}{...}
{title:Options}

{phang}
{cmdab:filename(}{it:string}{cmd:)} -- file basename (may include
extension); resolved against {bf:path()} if both are given, or used as
an absolute path when {bf:path()} is empty.{p_end}

{phang}
{cmdab:path(}{it:string}{cmd:)} -- optional source directory. Use
either this + {bf:filename()} or pass an absolute path through
{bf:filename()}.{p_end}

{phang}
{cmd:as(}{it:string}{cmd:)} -- documented for R / Python parity. Stata
always returns the read dataset in memory; passing
{bf:as(data.frame)} is a no-op, anything else emits an advisory.{p_end}

{phang}
{cmdab:cols(}{it:string}{cmd:)} -- whitespace-separated subset of
variables to keep. Only honoured for {bf:.dta} reads (passed as the
{bf:varlist} argument to {bf:use}).{p_end}

{phang}
{cmdab:verify_z(}{it:string}{cmd:)} -- one of {bf:size} (default),
{bf:sha256}, or {bf:off}. Controls the Z: drive integrity check.{p_end}

{phang}
{cmd:case(}{it:string}{cmd:)} -- the variable names of a CSV or TSV:
{bf:preserve} (the default) keeps the header's case, as R and Python do;
{bf:lower} or {bf:upper} change it. {bf:Changed in v1.3} (cso-toolkit
0.16.0): the names used to be lower-cased; pass {bf:case(lower)} to keep a
script that relies on that working.{p_end}

{phang}
{cmd:fillz(}{it:word}{cmd:)} -- reviewer mode only: what to do with a file of
the deposit that this run only reads and that is not complete on Z:.
{bf:reproduced} (the default) and {bf:none} list it, in
the {bf:reads.yml} of its folder and in the reviewer's report;
{bf:all} adds the deposit's file and record to Z:, with a mark that says it
was not reproduced. Without the option, {bf:$dw_fill_z} decides. Another word
stops with error 198.{p_end}

{phang}
{cmd:norecord} -- leave no record of this read, and no line in {bf:reads.yml}
or in the report ({help dw_use##records:What a read records}).
{bf:$dw_record_reads} set to 0 does the same for the session.{p_end}

{phang}
{cmd:nofallback_canonical} -- in producer mode, skip the canonical
fallback when the literal path is missing. In reviewer mode, skip the
local fallback so a missing Teams / Z: artefact aborts immediately
rather than reading an unverified local copy.{p_end}

{marker examples}{...}
{title:Examples}

{phang}
Producer-mode read of a working file:{p_end}
{phang2}
{cmd:. dw_use , filename("dw_ed_edu.dta") path("$teamsWrkData/ed")}{p_end}

{phang}
Reviewer-mode read with full provenance + Z: integrity check:{p_end}
{phang2}
{cmd:. dw_use , filename("dw_ed_edu.dta") path("$teamsWrkData/ed") verify_z(sha256)}{p_end}

{phang}
Subset columns (Stata .dta only):{p_end}
{phang2}
{cmd:. dw_use , filename("dw_ed_edu.dta") path("$teamsWrkData/ed") cols(REF_AREA INDICATOR OBS_VALUE)}{p_end}

{marker returns}{...}
{title:Returns}

{pstd}
{cmd:r(resolved)} -- final path actually read{break}
{cmd:r(resolution)} -- which branch the resolver picked
({bf:literal}, {bf:teams_canonical}, {bf:z_mirror},
{bf:local_fallback}, or {bf:repository} in a project that sets
{bf:places}){break}
{cmd:r(sidecar)} -- expected sibling sidecar path (whether or not it
exists){break}
{cmd:r(prov_datasignature)} -- datasignature recorded in the sidecar
(empty when no sidecar){break}
{cmd:r(live_datasignature)} -- datasignature of the dataset just read
(empty for non-.dta){break}
{cmd:r(prov_status)} -- one of {bf:no_sidecar}, {bf:match},
{bf:mismatch}, {bf:stata_live_failed}{break}
{cmd:r(z_status)} -- one of {bf:skipped}, {bf:z_missing},
{bf:match_size}, {bf:size_mismatch}, {bf:match_sha256},
{bf:sha256_mismatch}, {bf:sha256_unavailable},
{bf:sha256_unsupported_for_ext}{break}
{cmd:r(n_rows)}, {cmd:r(n_cols)} -- shape of the read dataset.{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Data & Analytics, Office of Strategy and Evidence).
Mirrors the R / Python {bf:dw_use()} contract documented in
{bf:docs/dw_io_reference.md} and {bf:docs/dw_io_python_reference.md}.{p_end}
