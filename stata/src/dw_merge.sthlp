{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_merge##syntax"}{...}
{viewerjumpto "Description" "dw_merge##description"}{...}
{viewerjumpto "Options" "dw_merge##options"}{...}
{viewerjumpto "Examples" "dw_merge##examples"}{...}
{viewerjumpto "Stored results" "dw_merge##stored_results"}{...}
{viewerjumpto "Author" "dw_merge##author"}{...}

{title:Title}

{phang}
{bf:dw_merge} {hline 2} A left join that checks the keys' cardinality

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_merge} {c -(}{cmd:m:1}|{cmd:1:1}|{cmd:1:m}|{cmd:m:m}{c )-} {it:keys} {cmd:using} {cmd:"}{it:file}{cmd:"}

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_merge} joins {it:file} to the data in memory on {it:keys}, as R's and
Python's {bf:dw_merge()} do. It differs from Stata's {help merge}:{p_end}

{p 8 12 2}- it is a left join: every observation in memory is kept, in its order, and joined to every observation of {it:file} with the same keys; observations of {it:file} that match nothing are dropped;{p_end}
{p 8 12 2}- {cmd:m:m} pairs every match, as {help joinby} does (not {cmd:merge m:m}'s pairing by order);{p_end}
{p 8 12 2}- when a side's duplicates contradict the cardinality (the side marked 1 has duplicates, or the side marked m has none), it warns and still joins, where {cmd:merge} stops;{p_end}
{p 8 12 2}- no {cmd:_merge} variable is left.{p_end}

{pstd}
{it:file} is read with {help dw_use} (any format it reads) unless it is a
.dta. A variable in both that is not a key comes back twice, as in R and
Python: {it:name}{cmd:_x} has the value in memory and {it:name}{cmd:_y} the
value of {it:file}. Before v0.21.0 only the value in memory was kept; to keep
only that one, drop the variable from {it:file} first.{p_end}

{marker options}{...}
{title:Options}

{pstd}None. An unknown cardinality, or a key missing from either side,
stops with the {bf:[cso_toolkit.dw_merge]} message.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. clear}{p_end}
{phang}{cmd:. set obs 2}{p_end}
{phang}{cmd:. gen str3 REF_AREA = cond(_n == 1, "AAA", "BBB")}{p_end}
{phang}{cmd:. gen region = cond(_n == 1, "North", "South")}{p_end}
{phang}{cmd:. save "`c(tmpdir)'/regions.dta", replace}{p_end}
{phang}{cmd:. replace REF_AREA = "AAA"}{p_end}
{phang}{cmd:. drop region}{p_end}
{phang}{cmd:. gen OBS_VALUE = _n}{p_end}
{phang}{cmd:. dw_merge m:1 REF_AREA using "`c(tmpdir)'/regions.dta"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(warnings)}}left, right, both or empty: the sides whose duplicates contradicted the cardinality{p_end}
{synopt:{cmd:r(how)}}the cardinality{p_end}
{synopt:{cmd:r(N)}}observations after the join{p_end}

{pstd}
Also what it raised, in the names of {helpb dw_warnings}: {cmd:r(n_warnings)},
{cmd:r(warning_codes)} and the fields of each.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_merge()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}: the same
behaviour, checked by the parity certificate.{p_end}
