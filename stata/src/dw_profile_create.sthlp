{smcl}
{* *! version 1.0 29DEC2026}{...}
{viewerjumpto "Syntax" "dw_profile_create##syntax"}{...}
{viewerjumpto "Description" "dw_profile_create##description"}{...}
{viewerjumpto "Options" "dw_profile_create##options"}{...}
{viewerjumpto "Examples" "dw_profile_create##examples"}{...}
{viewerjumpto "Stored results" "dw_profile_create##stored_results"}{...}
{viewerjumpto "Author" "dw_profile_create##author"}{...}

{title:Title}

{phang}
{bf:dw_profile_create} {hline 2} Write a project profile do-file for a CSO pipeline.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_profile_create} {it:repo} [{cmd:,} {opt ti:tle(string)} {opt out:putpath(folder)}
{opt nodw:mode} {opt zdrive:check} {opt auth:or(string)} {opt overwrite}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_profile_create} writes {bf:profile_}{it:repo}{bf:.do}, the script a
session in the repository runs first. It holds the standard CSO
blocks:{p_end}

{phang2}- a reproducibility seed ({cmd:set seed});{p_end}
{phang2}- the user, from {bf:USERNAME}, then {bf:LOGNAME}, {bf:USER},
{bf:LNAME}, then {cmd:c(username)}, in {cmd:$USERNAME};{p_end}
{phang2}- the repository name ({cmd:$repo_name}) and root
({cmd:$rootFolder}, the working directory unless set first, and
{cmd:$projectFolder});{p_end}
{phang2}- with {opt zdrivecheck}, a Z: drive advisory
({cmd:$dw_z_available}) that never stops the profile;{p_end}
{phang2}- {help dw_load_config}{cmd:, project(}{it:repo}{cmd:)}: the user's
block of {bf:~/.config/user_config.yml} first, then top-level keys;
{cmd:$dw_mode} as {bf:dw_mode_by_project} for this repository, then
{bf:dw_mode}, with no default;{p_end}
{phang2}- the producer / reviewer / publisher block: {cmd:$dw_apis_allowed}, the
notice when a Claude Code session runs as producer, and the
{help dw_require_no_api} guard a script runs before a live call;{p_end}
{phang2}- {help dw_collaboration}, which resolves and shows the project's
collaboration model;{p_end}
{phang2}- a packages block that stops when the toolkit is not on the
adopath;{p_end}
{phang2}- the sentinel {cmd:$profile_}{it:repo} = 1, runs of {bf:-} and
{bf:.} in {it:repo} turned into {bf:_}, which sector scripts check.{p_end}

{pstd}
{help dw_profile_review} audits a profile for the same blocks.{p_end}

{marker options}{...}
{title:Options}

{phang}
{opt title(string)} is the title in the header; default {it:repo}.{p_end}

{phang}
{opt outputpath(folder)} is the folder written to, created if missing;
default the working directory.{p_end}

{phang}
{opt nodwmode} leaves out the producer / reviewer / publisher block.
{help dw_load_config} still resolves {cmd:$dw_mode}.{p_end}

{phang}
{opt zdrivecheck} adds the Z: drive advisory. The Z: drive is the legacy
file-share mirror of the deposit.{p_end}

{phang}
{opt author(string)} is the author in the header; default the
user.{p_end}

{phang}
{opt overwrite} replaces an existing profile; without it an existing file
stops with error 602. It was {opt replace} before v0.21.0; that name stops
with error 198.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_profile_create My-Sector-Project, title("My Sector Project") outputpath("$tempdir/review")}{p_end}
{phang}{cmd:. dw_profile_create DW-Production, title("UNICEF DW Production") zdrivecheck outputpath("$tempdir/review") overwrite}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(path)}}the file written{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_profile_create()} in {bf:r/R/profile_helpers.R} and
{bf:python/src/profile_helpers.py}, which write {bf:profile_}{it:repo}{bf:.R}
and {bf:.py}.{p_end}
