{smcl}
{* *! version 1.0 13DEC2026}{...}
{viewerjumpto "Syntax" "dw_verbosity##syntax"}{...}
{viewerjumpto "Description" "dw_verbosity##description"}{...}
{viewerjumpto "Options" "dw_verbosity##options"}{...}
{viewerjumpto "Examples" "dw_verbosity##examples"}{...}
{viewerjumpto "Stored results" "dw_verbosity##stored_results"}{...}
{viewerjumpto "Author" "dw_verbosity##author"}{...}

{title:Title}

{phang}
{bf:dw_verbosity} {hline 2} Set the session's progress and debug messages

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_verbosity} [{cmd:,} {cmd:verbose}|{cmd:noverbose} {cmd:debug}|{cmd:nodebug}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_verbosity} turns the {bf:dw_*} commands' progress lines on or off
({cmd:verbose}), and their troubleshooting detail ({cmd:debug}), for the rest
of the session. The switches are kept in the globals {cmd:$dw_verbose} and
{cmd:$dw_debug} ("1" or "0"). A switch you do not give stays as it was;
unset, verbose is on and debug is off.{p_end}

{pstd}
Debug implies verbose: the stored results give the {it:effective} settings,
so after {cmd:dw_verbosity, noverbose debug} {cmd:r(verbose)} is 1 although
{cmd:$dw_verbose} is "0". Errors and warnings print whatever the
settings.{p_end}

{marker options}{...}
{title:Options}

{phang}
{cmd:verbose} and {cmd:noverbose} show or hide the progress lines
("dw_save: wrote ...", "dw_use: read ...").{p_end}

{phang}
{cmd:debug} and {cmd:nodebug} show or hide the troubleshooting detail
(resolved paths and the like).{p_end}

{marker examples}{...}
{title:Examples}

{phang}Quiet the progress lines for the session:{p_end}
{phang2}{cmd:. dw_verbosity, noverbose}{p_end}

{phang}Troubleshooting detail (debug implies verbose):{p_end}
{phang2}{cmd:. dw_verbosity, debug}{p_end}

{phang}Back to the defaults:{p_end}
{phang2}{cmd:. dw_verbosity, verbose nodebug}{p_end}

{marker stored_results}{...}
{title:Stored results}

{pstd}{cmd:dw_verbosity} stores the following in {cmd:r()}:{p_end}

{synoptset 16 tabbed}{...}
{synopt:{cmd:r(verbose)}}1 if progress lines print (debug included){p_end}
{synopt:{cmd:r(debug)}}1 if debug detail prints{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_verbosity()} in {bf:r/R/dw_io.R} and {bf:python/src/dw_io.py}: the same
behaviour, checked by the parity certificate.{p_end}
