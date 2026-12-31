{smcl}
{* *! version 1.1 30DEC2026}{...}
{viewerjumpto "Syntax" "dw_api_inventory##syntax"}{...}
{viewerjumpto "Description" "dw_api_inventory##description"}{...}
{viewerjumpto "Examples" "dw_api_inventory##examples"}{...}
{viewerjumpto "Stored results" "dw_api_inventory##stored_results"}{...}
{viewerjumpto "Author" "dw_api_inventory##author"}{...}

{title:Title}

{phang}
{bf:dw_api_inventory} {hline 2} List the frozen API fetches in the canonical deposit.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_api_inventory} [{it:api}] [{cmd:,} {cmdab:hist:ory}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_api_inventory} replaces the data in memory with one row per frozen
file under {cmd:$teamsRawDataCanonical}{bf:/_apis}, or under
{bf:_apis/}{it:api} only when {it:api} is given. The variables are:{p_end}

{synoptset 16 tabbed}{...}
{synopt:{cmd:api}}the api folder{p_end}
{synopt:{cmd:fetch_key}}the file name without its last extension{p_end}
{synopt:{cmd:ext}}the last extension{p_end}
{synopt:{cmd:size_bytes}}the file size{p_end}
{synopt:{cmd:mtime}}the modification time, {bf:YYYY-MM-DD HH:MM:SS}{p_end}
{synopt:{cmd:fetched_at}}from the file's {bf:.provenance.json} sidecar
({bf:metadata.fetched_at}, else {bf:written_at}); empty without one{p_end}
{synopt:{cmd:age_days}}the whole days since then; missing when the time is not
known{p_end}
{synopt:{cmd:path}}the file, for {helpb dw_use}; empty when only the record was
kept{p_end}

{pstd}
Dotfiles and {bf:.provenance.json} sidecars are skipped, and rows are
sorted by {cmd:api} and {cmd:fetch_key}. Every listed key reads back with
{cmd:dw_api_fetch} {it:api}{cmd:, fetchkey(}{it:fetch_key}{cmd:) ext(}{it:ext}{cmd:)}.
An unset {cmd:$teamsRawDataCanonical} or an api with no folder gives no
rows.{p_end}

{pstd}
{cmd:history} also lists the earlier copies, which an {cmd:overwrite} of
{helpb dw_api_fetch} replaced and the folder {bf:_superseded} keeps, sorted by
their fetch time, and adds {cmd:fetched_by}, {cmd:sha256} (both from the record)
and {cmd:current} (1 or 0). A fetch that brought the same data as the one after
it has size 0: only its record is kept, and the file with the same
{cmd:sha256} holds its data, so do not delete that file. Without {cmd:history}, a message says
how many earlier copies there are.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_api_inventory}{p_end}
{phang}{cmd:. dw_api_inventory wb}{p_end}
{phang}{cmd:. dw_api_inventory, history}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(N)}}the number of frozen copies listed{p_end}
{synopt:{cmd:r(n_earlier)}}the number of earlier copies{p_end}
{synopt:{cmd:r(bytes_earlier)}}their size in bytes{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_api_inventory()} in {bf:r/R/dw_api.R} and
{bf:python/src/dw_api.py}.{p_end}
