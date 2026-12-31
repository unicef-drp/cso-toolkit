{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_provenance_diff##syntax"}{...}
{viewerjumpto "Description" "dw_provenance_diff##description"}{...}
{viewerjumpto "Options" "dw_provenance_diff##options"}{...}
{viewerjumpto "Examples" "dw_provenance_diff##examples"}{...}
{viewerjumpto "Stored results" "dw_provenance_diff##stored_results"}{...}
{viewerjumpto "Author" "dw_provenance_diff##author"}{...}

{title:Title}

{phang}
{bf:dw_provenance_diff} {hline 2} Did a new run reproduce the previous one?

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_provenance_diff} {cmd:,} {cmdab:cur:rent(}{it:path}{cmd:)} [{cmdab:prev:ious(}{it:path}{cmd:)} {cmdab:inp:utskey(}{it:name}{cmd:)} {cmd:nowarn}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_provenance_diff} answers, from the {help dw_save:dw_save} sidecars
alone, whether a new run of a pipeline reproduced the previous one. The
inputs are compared through each sidecar's input record (the files and
SHA-256 that {cmd:dw_save}'s {cmd:inputs()} wrote); the outputs through the
sidecars' SHA-256. {cmd:r(status)} is one of{p_end}

{synoptset 20 tabbed}{...}
{synopt:{cmd:reproduced}}same inputs and a byte-identical output{p_end}
{synopt:{cmd:output_changed}}same inputs but a different output: the code or the environment changed (a warning with the envelope, unless {cmd:nowarn}){p_end}
{synopt:{cmd:inputs_changed}}inputs were added, removed or changed; the lists are returned{p_end}
{synopt:{cmd:first_run}}there is no previous sidecar{p_end}
{synopt:{cmd:no_input_record}}a sidecar has no usable input record, so only the outputs are compared ({cmd:r(same_output)}){p_end}

{pstd}
Use {help dw_compare:dw_compare} next to see which records changed.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:current(}{it:path}{cmd:)} is the new output, or its sidecar. It
must have a sidecar: otherwise error 601 with the envelope.{p_end}

{phang}{cmd:previous(}{it:path}{cmd:)} is the previous output's sidecar, read
before the new run replaced it: keep a copy with
{cmd:dw_provenance_read ..., saving()}. Omitted, or without a sidecar, the
status is {cmd:first_run}.{p_end}

{phang}{cmd:inputskey(}{it:name}{cmd:)} names the input record inside the
sidecar's {bf:metadata}; default {bf:inputs}.{p_end}

{phang}{cmd:nowarn} does not warn when the status is {cmd:output_changed}.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. local out "$teamsWrkData/ed/dw_ed_edu.csv"}{p_end}
{phang}{cmd:. dw_provenance_read "`out'", saving("`c(tmpdir)'/previous") replace}{p_end}
{phang}{cmd:. * ... the pipeline runs and saves `out' again with dw_save, inputs() ...}{p_end}
{phang}{cmd:. dw_provenance_diff, previous("`c(tmpdir)'/previous") current("`out'")}{p_end}
{phang}{cmd:. if "`r(status)'" == "inputs_changed" display "changed: `r(inputs_changed)'"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 24 tabbed}{...}
{p2col 5 24 28 2: Scalars}{p_end}
{synopt:{cmd:r(same_inputs)}}1 or 0; missing when unknown (first run, no input record){p_end}
{synopt:{cmd:r(same_output)}}1 or 0; missing on a first run{p_end}

{p2col 5 24 28 2: Macros}{p_end}
{synopt:{cmd:r(status)}}see above{p_end}
{synopt:{cmd:r(inputs_added)}, {cmd:r(inputs_removed)}, {cmd:r(inputs_changed)}}input file names (a name with spaces in double quotes), in the current run's order{p_end}
{synopt:{cmd:r(previous_sha256)}, {cmd:r(current_sha256)}}the outputs' hashes{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_provenance_diff()} in {bf:r/R/dw_provenance.R} and
{bf:python/src/dw_provenance.py}: the same statuses, checked by the parity
certificate. R and Python also take a parsed sidecar; Stata takes the saved
copy.{p_end}
