{smcl}
{* *! version 1.1 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_publish##syntax"}{...}
{viewerjumpto "Description" "dw_publish##description"}{...}
{viewerjumpto "The check of the two places" "dw_publish##check"}{...}
{viewerjumpto "Examples" "dw_publish##examples"}{...}
{viewerjumpto "Stored results" "dw_publish##stored_results"}{...}
{viewerjumpto "Author" "dw_publish##author"}{...}

{title:Title}

{phang}
{bf:dw_publish} {hline 2} Check that a file may be published, and validate its Helix submission; submit nothing yet.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_publish} {cmd:"}{it:path}{cmd:"}{cmd:,}
{cmdab:ind:icator(}{it:code}{cmd:)}
{cmdab:vint:age(}{it:tag}{cmd:)}
{cmdab:sec:tor(}{it:code}{cmd:)}
[{cmdab:end:point(helix)} {cmd:live} {cmdab:ack:nowledge(}{it:codes}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_publish} is a dry-run stub until live submission lands (issue
#15). It checks the arguments and the file, builds the payload the live
submission will send, and returns it in {cmd:r()} without any network
call, so call sites can be wired today.{p_end}

{pstd}
{it:path} is an existing file, typically the output of {helpb dw_save}.
{cmd:indicator()}, {cmd:vintage()} and {cmd:sector()} are required, each
one non-empty word. Only the {bf:helix} endpoint is recognised.
{cmd:live} asks for a live submission, which only a publisher's session may do,
and which stops until #15 lands.{p_end}

{pstd}
The checks run in R's and Python's order, each stopping with the
{bf:[cso_toolkit.dw_publish]} envelope: reviewer mode (459); a missing
argument, one that is not a single word or an empty one (198); a path that
is not an existing file, or is a folder (601); another endpoint (198);
{cmd:live} outside publisher mode (459); the check of the two places (459 in
a publisher's session); {cmd:live} (498).{p_end}

{marker check}{...}
{title:The check of the two places}

{pstd}
A file is ready to be published when the deposit and Z: both hold it and its
record ({it:file}{bf:.provenance.json}), and the two copies are the same: the
files byte for byte, the records apart from the mark of a copy that a review
added to Z: ({bf:z_copy}). The script that made the file is not run again, and
nothing is copied. A project whose profile names no Z: is checked in the
deposit only, and the report says so. The codes are {bf:PUBLISH_NOT_CHECKED},
{bf:PUBLISH_FILE_MISSING}, {bf:PUBLISH_RECORD_MISSING},
{bf:PUBLISH_COPIES_DIFFER} and {bf:PUBLISH_RECORD_DIFFERS} (the record has
another SHA-256 than the file, so the file was changed after it was saved);
see {helpb dw_warnings}. SharePoint changes an Office file on upload. An
Excel workbook is therefore judged by the checksum of its content in the record
({bf:content_sha256}, from v0.23.0), and two copies with the same content are
the same. For a record without one, and for other Office files, another SHA-256
does not stop the file, and the report says so.{p_end}

{pstd}
In a project that sets {bf:places} (from v0.23.0) the branch must have the file's
manifest, committed, and it must say the same as the deposit's record:
{bf:PUBLISH_MANIFEST_MISSING} and {bf:PUBLISH_MANIFEST_DIFFERS}. See
{helpb dw_commit_manifests}. A manifest that {bf:.gitignore} leaves out is not
asked for.{p_end}

{pstd}
When the record names inputs that are frozen fetches of {helpb dw_api_fetch},
their dates are looked at too: {bf:FETCH_OLD} for one that is older than the
project's limit for its source ({cmd:$dw_fetch_max_age}; not set, no limit), and
{bf:FETCH_DATES_MIXED} when those of one source were fetched more than
{cmd:$dw_fetch_max_spread} days apart (90 when not set). Whoever publishes can
accept these two, and no other code, with {cmd:acknowledge()}, such as
{cmd:acknowledge(FETCH_OLD)}; the record and the report keep what was accepted,
and by whom. The report lists the fetches behind each file with their age, or
says that the record names no inputs. When the project's raw data folder in the
deposit is not there, the dates cannot be looked at:
{bf:PUBLISH_NOT_CHECKED}.{p_end}

{phang2}- {bf:A publisher's session} ({bf:$dw_mode} is {bf:publisher}): a
problem stops with error 459. When {cmd:$dw_records_dir} is set, each check is
kept, also when it stops, in
{it:records}{bf:/}{it:folder}{bf:/publish/}{it:file}{bf:.json}, and
{bf:report_publisher.md} in {it:records}{bf:/}{it:folder} is written from all
of them.{p_end}
{phang2}- {bf:A producer's session, or one with no mode}: the same problems are
warnings, nothing is written, and only the dry run is allowed.{p_end}
{phang2}- {bf:A reviewer's session} stops before anything else.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_publish "$teamsWrkData/hva/dw_hva_u5mr.csv", indicator(U5MR) vintage(2025) sector(hva)}{p_end}
{phang}{cmd:. display `"`r(response_body)'"'}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(status)}}{bf:dry_run}{p_end}
{synopt:{cmd:r(submission_id)}, {cmd:r(idempotent)}}missing (scalars) in a dry run{p_end}
{synopt:{cmd:r(response_body)}}the payload, one line of JSON with the keys
R and Python use: {bf:path}, {bf:indicator}, {bf:vintage}, {bf:sector},
{bf:endpoint}, {bf:sha256}, {bf:bytes}, {bf:built_at} (UTC),
{bf:built_by}, {bf:toolkit}{p_end}
{synopt:{cmd:r(path)} ... {cmd:r(toolkit)}}each payload field ({cmd:r(bytes)} a scalar){p_end}
{synopt:{cmd:r(decision)}}{bf:ready}, or {bf:stopped} when a publisher's
session would stop{p_end}
{synopt:{cmd:r(codes)}}the codes of the problems found, without those
{cmd:acknowledge()} accepted{p_end}
{synopt:{cmd:r(report)}}the publisher's report; empty when none was written{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_publish()} in {bf:r/R/dw_publish.R} and {bf:python/src/dw_publish.py}.{p_end}
