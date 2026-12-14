{smcl}
{* *! version 1.0 14DEC2026}{...}
{viewerjumpto "Syntax" "dw_profile_review##syntax"}{...}
{viewerjumpto "Description" "dw_profile_review##description"}{...}
{viewerjumpto "Examples" "dw_profile_review##examples"}{...}
{viewerjumpto "Stored results" "dw_profile_review##stored_results"}{...}
{viewerjumpto "Author" "dw_profile_review##author"}{...}

{title:Title}

{phang}
{bf:dw_profile_review} {hline 2} Audit a profile do-file for the blocks the toolkit contract expects.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_profile_review} {it:"profile.do"} [{cmd:,} {opt norequiredw:mode} {opt requirez:drive}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_profile_review} reads a profile do-file, one
{help dw_profile_create} wrote or one written by hand, and runs ten
presence checks. Each is {bf:pass}, {bf:warn} or {bf:fail}:{p_end}

{synoptset 40 tabbed}{...}
{synopt:Profile sentinel object}{cmd:global profile_}{it:repo} {cmd:1}{p_end}
{synopt:Cross-platform user identification}{cmd:: env USERNAME} or {cmd:USER}{p_end}
{synopt:Reproducibility seed}{cmd:set seed} (warn){p_end}
{synopt:user_config.yml load}{help dw_load_config}{p_end}
{synopt:User block in user_config.yml}{help dw_load_config} reads it (warn){p_end}
{synopt:dw_mode (producer/reviewer) resolution}{bf:dw_mode}, {bf:producer} and {bf:reviewer}{p_end}
{synopt:dw_require_no_api guard}{help dw_require_no_api}{p_end}
{synopt:Z: drive availability advisory}{cmd:$dw_z_available} (warn){p_end}
{synopt:Collaboration model block}{help dw_collaboration}; a warning only when the project's {bf:cso_project.yml} sets multi-producer or cannot be read{p_end}
{synopt:Packages block}{cmd:adopath}, {cmd:which}, {cmd:net install} or {cmd:ssc install} (warn){p_end}

{pstd}
The checks match patterns, not a parse, so a profile written before this
helper passes when it holds the blocks. {opt norequiredwmode} turns a
missing {bf:dw_mode} block or guard into a warning; {opt requirezdrive}
makes a missing Z: advisory a failure. The session's collaboration globals
are left as they were. A missing file stops with error 601, one that is
not UTF-8 with error 610.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_profile_review "$tempdir/review/profile_My-Sector-Project.do"}{p_end}
{phang}{cmd:. dw_profile_review "$tempdir/review/profile_My-Sector-Project.do", norequiredwmode requirezdrive}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(n)}}the number of checks, 10{p_end}
{synopt:{cmd:r(check}{it:#}{cmd:)}}the name of check {it:#}{p_end}
{synopt:{cmd:r(status}{it:#}{cmd:)}}{bf:pass}, {bf:warn} or {bf:fail}{p_end}
{synopt:{cmd:r(detail}{it:#}{cmd:)}}what was found{p_end}
{synopt:{cmd:r(npass)}, {cmd:r(nwarn)}, {cmd:r(nfail)}}the counts{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_profile_review()} in {bf:r/R/profile_helpers.R} and
{bf:python/src/profile_helpers.py}, which audit {bf:.R} and {bf:.py}
profiles.{p_end}
