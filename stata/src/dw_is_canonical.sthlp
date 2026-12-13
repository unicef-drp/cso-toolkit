{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_is_canonical##syntax"}{...}
{viewerjumpto "Description" "dw_is_canonical##description"}{...}
{viewerjumpto "Examples" "dw_is_canonical##examples"}{...}
{viewerjumpto "Stored results" "dw_is_canonical##stored_results"}{...}
{viewerjumpto "Author" "dw_is_canonical##author"}{...}

{title:Title}

{phang}
{bf:dw_is_canonical} {hline 2} Is a path in the canonical deposit?

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_is_canonical} {cmd:"}{it:path}{cmd:"}

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_is_canonical} tells whether {it:path} (which need not exist) is in
the canonical deposit: a root, or under one, among
{cmd:$teamsWrkDataCanonical}, {cmd:$teamsRawDataCanonical},
{cmd:$teamsFolderCanonical} and the Z: copy {cmd:$dwZDrive}; or in the
OneDrive-synced Teams library ({it:.../UNICEF/<team> - Documents/060.DW-MASTER/...}).
{help dw_save} uses it to keep a reviewer's writes out of the deposit.{p_end}

{pstd}
Paths are compared in one form: forward slashes, a relative path read from
the working folder, "." and ".." resolved, no trailing slash, and on Windows
any letter case. A root matches whole folder names only, so
{it:.../wrk-canary} is not under {it:.../wrk}.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_is_canonical "$teamsWrkDataCanonical/ed/dw_ed_edu.csv"}{p_end}
{phang}{cmd:. if r(canonical) == 1 display "in the deposit"}{p_end}
{phang}{cmd:. dw_is_canonical "`c(tmpdir)'/x.csv"}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(canonical)}}1 or 0{p_end}
{synopt:{cmd:r(where)}}when 1: the canonical (Teams) deposit or the Z: drive{p_end}
{synopt:{cmd:r(root)}}when 1: the root the path is under, as set{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_is_canonical()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}: the same
behaviour, checked by the parity certificate.{p_end}
