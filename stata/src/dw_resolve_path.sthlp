{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_resolve_path##syntax"}{...}
{viewerjumpto "Description" "dw_resolve_path##description"}{...}
{viewerjumpto "Options" "dw_resolve_path##options"}{...}
{viewerjumpto "Examples" "dw_resolve_path##examples"}{...}
{viewerjumpto "Stored results" "dw_resolve_path##stored_results"}{...}
{viewerjumpto "Author" "dw_resolve_path##author"}{...}

{title:Title}

{phang}
{bf:dw_resolve_path} {hline 2} Build a warehouse path from a kind's root

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_resolve_path} {cmd:,} {cmd:name(}{it:file}{cmd:)} [{cmd:sector(}{it:s}{cmd:)} {cmd:vintage(}{it:v}{cmd:)} {cmd:kind(}{it:kind}{cmd:)}]

{p 8 17 2}
{cmd:dw_resolve_path} {cmd:,} {cmd:path(}{it:subpath}{cmd:)} [{cmd:kind(}{it:kind}{cmd:)}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_resolve_path} builds the full path of a warehouse file under the root
{help dw_root} gives for {it:kind}: {it:root}/{it:sector}/{it:vintage}/{it:name},
leaving out what you do not give, or {it:root}/{it:subpath}. Repeated
slashes in the subpath become one and a leading slash is dropped. With both
{cmd:name()} and {cmd:path()}, {cmd:name()} is used.{p_end}

{pstd}
It stops, with the {bf:[cso_toolkit.dw_resolve_path]} message, when the
root's global is not set (the profile has not run) or when neither
{cmd:name()} nor {cmd:path()} is given.{p_end}

{marker options}{...}
{title:Options}

{phang}{cmd:kind(}{it:kind}{cmd:)}: {cmd:wrk} (the default), {cmd:raw} or {cmd:meta}.{p_end}
{phang}{cmd:name(}{it:file}{cmd:)}: the file's name.{p_end}
{phang}{cmd:sector(}{it:s}{cmd:)}: the sector folder, e.g. {cmd:ed}.{p_end}
{phang}{cmd:vintage(}{it:v}{cmd:)}: a vintage folder between the sector and the name, e.g. {cmd:2026-05}.{p_end}
{phang}{cmd:path(}{it:subpath}{cmd:)}: the path under the root, as given.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_resolve_path, name(dw_ed_edu.csv) sector(ed) kind(wrk)}{p_end}
{phang}{cmd:. dw_resolve_path, name(uis.csv) sector(ed) vintage(2026-05) kind(raw)}{p_end}
{phang}{cmd:. dw_resolve_path, path(ed/dw_ed_edu.csv)}{p_end}
{phang}{cmd:. display "`r(path)'"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(path)}}the full path{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_resolve_path()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}: the same
behaviour, checked by the parity certificate.{p_end}
