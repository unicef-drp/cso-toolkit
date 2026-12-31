{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_provenance_read##syntax"}{...}
{viewerjumpto "Description" "dw_provenance_read##description"}{...}
{viewerjumpto "Options" "dw_provenance_read##options"}{...}
{viewerjumpto "Examples" "dw_provenance_read##examples"}{...}
{viewerjumpto "Stored results" "dw_provenance_read##stored_results"}{...}
{viewerjumpto "Author" "dw_provenance_read##author"}{...}

{title:Title}

{phang}
{bf:dw_provenance_read} {hline 2} Read the provenance sidecar of an output.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_provenance_read} {cmd:"}{it:path}{cmd:"} [{cmd:,} {cmdab:inp:utskey(}{it:name}{cmd:)} {cmdab:sav:ing(}{it:file}{cmd:)} {cmd:replace}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_save} writes a {it:<file>}{bf:.provenance.json} sidecar beside each
output: its SHA-256, schema, id variables, user, mode and a {bf:metadata}
block. {cmd:dw_provenance_read} reads it; {it:path} is the output itself or
its sidecar. The JSON is read in Mata, so neither Python nor a plugin is
needed.{p_end}

{pstd}
Stata has no list to return, so the sidecar comes back in {cmd:r()}: the
top-level fields, the schema, the id variables and the input record (the
files and SHA-256 that {cmd:dw_save}'s {cmd:inputs()}, or R and Python's
{bf:metadata = list(inputs = ...)}, recorded). When there is no sidecar,
{cmd:r(found)} is 0 and nothing else is returned.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:inputskey(}{it:name}{cmd:)} names the input record inside
{bf:metadata}; default {bf:inputs}.{p_end}

{phang}{cmd:saving(}{it:file}{cmd:)} keeps a copy of the sidecar, so that it
can be passed to {help dw_provenance_diff:dw_provenance_diff} as
{cmd:previous()} after the next run has replaced the output. A name that
does not end in {bf:.provenance.json} gets it added. Without a sidecar
nothing is copied, and {cmd:dw_provenance_diff} then reports a first run.
{cmd:replace} replaces an existing copy.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_provenance_read "$teamsWrkData/ed/dw_ed_edu.csv"}{p_end}
{phang}{cmd:. display "`r(sha256)'  `r(n_inputs)' inputs: `r(inputs_files)'"}{p_end}
{phang}{cmd:. dw_provenance_read "$teamsWrkData/ed/dw_ed_edu.csv", saving("`c(tmpdir)'/previous") replace}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 24 tabbed}{...}
{p2col 5 24 28 2: Scalars}{p_end}
{synopt:{cmd:r(found)}}1 when the sidecar exists{p_end}
{synopt:{cmd:r(rows)}, {cmd:r(cols)}}the schema{p_end}
{synopt:{cmd:r(has_inputs)}}1 when the input record is usable: an array of records, each with a {bf:file} and a {bf:sha256}{p_end}
{synopt:{cmd:r(n_inputs)}}the number of input records (0 when not usable){p_end}

{p2col 5 24 28 2: Macros}{p_end}
{synopt:{cmd:r(sidecar)}}the sidecar's path{p_end}
{synopt:{cmd:r(format)}, {cmd:r(path)}, {cmd:r(written_at)}, {cmd:r(user)}, {cmd:r(dw_mode)}, {cmd:r(sha256)}, {cmd:r(datasignature)}, {cmd:r(vintage)}, {cmd:r(collaboration)}}the top-level fields (empty when absent){p_end}
{synopt:{cmd:r(written_with_language)}, {cmd:r(written_with_version)}, {cmd:r(written_with_toolkit)}}what wrote the file: R, Python or Stata, its version, and the toolkit's; empty in a record written before v0.21.0{p_end}
{synopt:{cmd:r(isid)}}the id variables{p_end}
{synopt:{cmd:r(meta_title)}, {cmd:r(meta_producer)}, {cmd:r(meta_sources)}, {cmd:r(meta_contact)}, {cmd:r(meta_vintage)}}the named metadata fields, when present{p_end}
{synopt:{cmd:r(inputs_files)}, {cmd:r(inputs_sha256)}}the input files (a name with spaces in double quotes) and their SHA-256, in the same order{p_end}
{synopt:{cmd:r(saved)}}{cmd:saving()}: the copy's path{p_end}

{pstd}
A sidecar that is not valid JSON stops with error 610 and the
{bf:[cso_toolkit.dw_provenance_read]} envelope.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_provenance_read()} in {bf:r/R/dw_provenance.R} and
{bf:python/src/dw_provenance.py}. See also {help dw_save:dw_save},
{help dw_provenance_diff:dw_provenance_diff}.{p_end}
