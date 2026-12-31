{smcl}
{* *! version 1.1 30DEC2026}{...}
{viewerjumpto "Syntax" "dw_api_fetch##syntax"}{...}
{viewerjumpto "Description" "dw_api_fetch##description"}{...}
{viewerjumpto "A source of your own" "dw_api_fetch##own"}{...}
{viewerjumpto "How old a copy is" "dw_api_fetch##age"}{...}
{viewerjumpto "Places" "dw_api_fetch##places"}{...}
{viewerjumpto "Examples" "dw_api_fetch##examples"}{...}
{viewerjumpto "Stored results" "dw_api_fetch##stored_results"}{...}
{viewerjumpto "Author" "dw_api_fetch##author"}{...}

{title:Title}

{phang}
{bf:dw_api_fetch} {hline 2} Fetch from an API once, as a producer, and read the frozen copy from then on.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_api_fetch} {it:api}{cmd:,} {cmdab:fetch:key(}{it:string}{cmd:)}
[{cmd:ext(}{it:string}{cmd:)} {cmd:overwrite}
{cmd:url(}{it:string}{cmd:)} {cmdab:owner:repo(}{it:owner/repo}{cmd:)}
{cmd:ref(}{it:string}{cmd:)} {cmd:path(}{it:string}{cmd:)}
{cmdab:ignore:args(}{it:names}{cmd:)} {cmdab:fetched:at(}{it:time}{cmd:)}
{cmd:fetch(}{it:command}{cmd:)} {cmdab:req:uest(}{it:name}{cmd:=}{it:value ...}{cmd:)}
{cmdab:id:vars(}{it:varlist}{cmd:)} {cmdab:meta:data(}{it:string}{cmd:)}
{cmdab:take:over}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_api_fetch} has the same frozen copies and the same rules in Stata, R
and Python:{p_end}

{phang2}1. Without {cmd:overwrite}, a frozen copy is read with {helpb dw_use}:
the sandbox's {bf:$teamsRawData/_apis/}{it:api}{bf:/}{it:fetchkey}{bf:.}{it:ext}
first, then the deposit's under {bf:$teamsRawDataCanonical} (a reviewer reads
the deposit's first). A table reads here whichever language fetched it.{p_end}
{phang2}2. Before it is read, the copy is checked against its provenance
record. It stops when the file is not the one the record describes
({bf:FETCH_COPY_CHANGED}), and when the call asks for something other than
what was frozen under this key ({bf:FETCH_REQUEST_DIFFERS}). See
{helpb dw_warnings} for the codes.{p_end}
{phang2}3. With no copy, or with {cmd:overwrite}, a live fetch needs a
producer's session: {bf:$dw_mode} is {bf:producer} and {bf:$dw_apis_allowed}
is {bf:true}, as the profile sets them. Otherwise it stops with the
{bf:[cso_toolkit.dw_api]} envelope (459). {cmd:overwrite} always stops in a
reviewer's session: only a producer replaces a frozen fetch.{p_end}
{phang2}4. Stata fetches two sources itself, with Stata's {cmd:copy}:
{bf:csv} ({cmd:url()}: a CSV at a URL, or a local path; write a dollar sign in
it as {cmd:\$}, or Stata takes the word for a global) and
{bf:github_raw} ({cmd:ownerrepo()}, {cmd:ref()} (default {bf:main}) and
{cmd:path()}: a .csv or .tsv file). The other sources (uis, sdmx,
sdmx_codelist, wb, ilo, unsd_sdg, http, json_get) stop with error 198: fetch
them with R or Python, then read the copy here. For a source the toolkit does
not know, see {help dw_api_fetch##own:A source of your own}.{p_end}
{phang2}5. The answer is written with {helpb dw_save} to the sandbox, with the
record R and Python write, and both are copied to the deposit and to Z:, as in
R and Python (since v0.22.0). The frozen copy is read back, so that the
first run and every later one compute from the same data. A place that cannot
be written gives the warning {bf:SAVE_MIRROR_FAILED}, and the fetch goes on.
Passwords and keys in a URL are not written to the record. A reviewer's session
never writes to the deposit or to Z:.{p_end}
{phang2}6. {cmd:overwrite} keeps the copy it replaces, with its record, in the
folder {bf:_superseded} beside it, in each of the three places, and the toolkit
never deletes it. When the answer is the same as before, only the record is
kept. The new record names the kept copy. When the only copy is on Z:, a fetch
without {cmd:overwrite} stops with error 602.{p_end}
{phang2}7. {cmd:fetchedat()} reads the copy of that fetch time (UTC), the
current one or an earlier one, in any mode, and never calls the API. Write the
time as in the record, {bf:2026-12-29T05:31:00Z}, or the start of it that names
one copy, {bf:2026-12-29}. {cmd:dw_api_inventory, history} lists the times in
the deposit. Two copies of the same second are told apart by the start of their
SHA-256, after two underscores: {bf:2026-12-29T05:31:00Z__4a7f58ea}. A reviewer
reads the deposit's copies when it has any.{p_end}

{pstd}
Stata reads tables only. A copy that is text ({bf:http}, {bf:json_get}, and a
{bf:github_raw} file that is neither .csv nor .tsv) stops with error 198, and
so does a .rds or .pkl copy of before v0.21.0: read it once in R or Python,
in a producer's session, which writes it in an open format.{p_end}

{pstd}
{cmd:ext()} defaults to {bf:csv} ({bf:github_raw}: the extension of
{cmd:path()}). {cmd:ignoreargs()} names arguments that are meant to change
from run to run, such as {cmd:url}, and leaves them out of the comparison with
the record. {cmd:idvars()} names the
copy's key for {helpb dw_save}'s check; by default every variable, so
only an exact duplicate row stops the save. {cmd:metadata()} adds
{it:key value} pairs, separated by semicolons, and {cmd:takeover} is
passed to {helpb dw_save}.{p_end}

{pstd}
Use {helpb dw_api_inventory} to list the frozen copies, and
{helpb dw_use_fetch} in a do-file that only uses one: it never calls the
API.{p_end}

{pstd}
{cmd:cachekey()} and {cmd:refresh}, the names of {cmd:fetchkey()} and
{cmd:overwrite} before v0.21.0, stop with error 198 and the new name.{p_end}

{marker own}{...}
{title:A source of your own}

{pstd}
{cmd:fetch()} takes a Stata command, or a program of yours, that leaves the data
in memory. {it:api} is then a name you choose for the source: letters, digits,
- and _, with a letter first, and not the name of a source above. The command
runs only where a live call is allowed: in a producer's session that has no
frozen copy, or with {cmd:overwrite}. The copy follows the same rules as any
other. When the command stops, its own error and return code are shown and
nothing is frozen, and the data that were in memory come back.{p_end}

{pstd}
{cmd:request()} says what the command asks for, as pairs
{it:name}{cmd:=}{it:value}; put a value that holds a space in quotes, and repeat
a name to give it several values. The toolkit cannot read it out of the
command. It is kept in the record, and a later call with another request stops
with {bf:FETCH_REQUEST_DIFFERS}; without it nothing is compared. Passwords and
keys are not written to the record.{p_end}

{marker age}{...}
{title:How old a copy is}

{pstd}
A copy never expires, and {helpb dw_api_inventory} gives its age in days. Two
settings of the project profile, also used by {helpb dw_publish}:{p_end}

{phang2}- {cmd:$dw_fetch_max_age}: days for each source, such as
{cmd:global dw_fetch_max_age "uis 365 wb 180"}, or one number for all. A read of
an older copy gives {bf:FETCH_OLD}: a warning for a producer, a note for a
reviewer. Not set, nothing is said.{p_end}
{phang2}- {cmd:$dw_fetch_max_spread}: in a run of {helpb dw_run} that keeps
records, {bf:FETCH_DATES_MIXED} says when the copies of one source that the run
read were fetched more than this many days apart. 90 when not set.{p_end}

{pstd}
Such a run lists every copy it read or fetched in {bf:fetches.jsonl}, in its
folder.{p_end}

{marker places}{...}
{title:Places}

{pstd}
From cso-toolkit 0.23.0, in a project whose {bf:cso_project.yml} sets
{bf:places}, a producer's copy is kept as {help dw_save##places:dw_save} keeps a
file: in the repository, on Teams and on Z:, with one record. A read follows the
rule of {help dw_use##places:dw_use}: a newer copy in the deposit is brought to
the repository first ({bf:USE_COPY_UPDATED}), and one that Teams lacks is read
where it is ({bf:USE_LOCAL_COPY}). {cmd:overwrite} stops, before the API is
called, when a colleague's copy was never read here ({bf:FILE_DIFFERS};
{cmd:takeover} replaces it). Without {bf:places} nothing changes.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_api_fetch wb, fetchkey(wb_population_sp_pop_totl)}{p_end}
{phang}{cmd:. dw_api_fetch csv, fetchkey(targets) url("$teamsWrkData/targets.csv")}{p_end}
{phang}{cmd:. dw_api_fetch csv, fetchkey(targets) fetchedat(2026-12-29)}{p_end}
{phang}{cmd:. dw_api_fetch my_source, fetchkey(births_2025) fetch(import delimited using "https://example.org/births.csv?year=2025", clear) request(year=2025)}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(status)}}{bf:cache} (a frozen copy was read) or {bf:fetched}{p_end}
{synopt:{cmd:r(path)}}the file read or written{p_end}
{synopt:{cmd:r(api)}, {cmd:r(fetch_key)}}the arguments{p_end}
{synopt:{cmd:r(N)}}the number of rows{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)}, {cmd:r(warning1_message)} and so on. After a stop,
{cmd:dw_warnings} has them.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_api_fetch()} in {bf:r/R/dw_api.R} and {bf:python/src/dw_api.py}.{p_end}
