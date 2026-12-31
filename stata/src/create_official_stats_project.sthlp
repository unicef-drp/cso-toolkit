{smcl}
{* *! version 1.0 14DEC2026}{...}
{viewerjumpto "Syntax" "create_official_stats_project##syntax"}{...}
{viewerjumpto "Description" "create_official_stats_project##description"}{...}
{viewerjumpto "Options" "create_official_stats_project##options"}{...}
{viewerjumpto "Examples" "create_official_stats_project##examples"}{...}
{viewerjumpto "Stored results" "create_official_stats_project##stored_results"}{...}
{viewerjumpto "Author" "create_official_stats_project##author"}{...}

{title:Title}

{phang}
{bf:create_official_stats_project} {hline 2} Start an official-statistics repository (production pipeline)

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:create_official_stats_project} {it:path}{cmd:,} {cmdab:collab:oration(}{bf:single-producer}|{bf:multi-producer}{cmd:)}
[{cmdab:mem:bers(}{it:handles}{cmd:)} {cmdab:ti:tle(}{it:text}{cmd:)} {cmdab:vend:or}
{cmdab:vendorf:iles(}{it:files}{cmd:)} {cmdab:toolkits:ource(}{it:clone}{cmd:)}
{cmdab:toolkitv:ersion(}{it:tag}{cmd:)} {cmdab:vendorl:ayout(}{bf:language}|{bf:flat}{cmd:)} {cmdab:work:flows} {cmd:git} {cmdab:over:write}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:create_official_stats_project} writes the skeleton of an official-statistics repository (a DW sector pipeline, an SDMX or data.unicef.org publication pipeline, a survey-processing repository): outputs live in the deposit and are embargoed until publication, so the {bf:.gitignore} ignores output folders and {bf:tools/check.R} fails on anything tracked in {bf:013_wrkdata/}, {bf:output/}, {bf:outputs/}, {bf:results/} or {bf:wrk/}, and on data tracked in {bf:011_rawdata/}; the contract audit reads {bf:01_dw_prep/012_codes/}. It writes the same files, with the
same bytes, as {bf:create_official_stats_project()} in R and Python.{p_end}

{pstd}
Every project gets {bf:.gitignore}, {bf:.gitattributes},
{bf:profile_}{it:project}{bf:.R} (the script every session sources first;
{it:project} is the folder name), {bf:.githooks/pre-push},
{bf:cso_project.yml} (the collaboration model), {bf:README.md},
{bf:CONTRIBUTING.md}, {bf:00_functions/README.md}, a testthat suite,
{bf:tools/check.R} and {bf:tools/check} (the checks; {bf:sh tools/check --record}),
{bf:.checks/README.md}, {bf:.github/workflows/check-record.yml}, and the
files for AI coding agents ({bf:AGENTS.md}, {bf:CLAUDE.md}, {bf:decisions.md},
{bf:.claude/settings.json}). This kind adds:{p_end}
{phang2}{bf:_config_template/user_config.yml}, {bf:00_documentation/README.md}, {bf:01_dw_prep/} with {bf:010_metadata/}, {bf:011_rawdata/} and {bf:012_codes/} READMEs, {bf:inputs/README.md}, {bf:inputs/input_manifest.csv}, {bf:releases/README.md}{p_end}

{pstd}
Nothing is written when a target file exists with different content,
unless {cmd:overwrite}; a file that already holds exactly the bytes to be
written is left alone and reported as {bf:unchanged}, so a second identical
call changes nothing. Every file is decided before any is written.{p_end}

{pstd}
The templates are the cso-toolkit repository's {bf:templates/} folder: that
of the clone whose {bf:stata/src} folder holds this command, else
{cmd:toolkitsource()}{bf:/templates} (or {bf:CSO_TOOLKIT_ROOT}). R and
Python ship a copy inside their package; {cmd:net install} copies no
folders, so a net-installed Stata needs {cmd:toolkitsource()}.{p_end}

{marker options}{...}
{title:Options}

{phang}
{cmd:collaboration()} is required and has no default (as {bf:dw_mode} has
none): {bf:single-producer} (one person produces, the others review) or
{bf:multi-producer} (several co-authors produce). It is written to
{bf:cso_project.yml}; change it later with {helpb dw_set_collaboration}.{p_end}

{phang}
{cmd:members()} lists the collaborators' user names or GitHub handles under
{bf:members:} in {bf:cso_project.yml} (informational).{p_end}

{phang}
{cmd:title()} is the README's title; the folder name by default.{p_end}

{phang}
{cmd:vendor} copies the default helper set, as it is at the release tag
{cmd:toolkitversion()}, from a cso-toolkit clone's {bf:r/R/} into
{bf:00_functions/R/} and writes {bf:00_functions/R/.toolkit_manifest.yml}. The
set is the research set ({bf:dw_io.R}, {bf:dw_api.R}, {bf:cso_toolkit_sync.R}, {bf:dw_provenance.R}, {bf:dw_deposit.R}, {bf:dw_project.R}, {bf:dw_publish.R}, {bf:dw_review.R}, {bf:test_scripts.R}, {bf:zzz.R}) plus {bf:profile_helpers.R} and {bf:create_sector_script.R}. Helpers the tag does not have yet are skipped and named.
{cmd:vendorfiles()} names the files instead, all of which must exist at the
tag; {bf:dw_io.R}, {bf:cso_toolkit_sync.R} and {bf:test_scripts.R} are
always added, because {bf:tools/check.R} needs them. Without either,
{bf:tools/check.R} leaves out the {bf:contract-audit} and {bf:vintage}
checks until the helpers are vendored.{p_end}

{phang}
{cmd:toolkitsource()} is the root of a git clone of cso-toolkit, with its
tags. Its working tree may be on any branch and carry local edits: the
helpers are read from the tag's commit ({bf:git cat-file}), never from the
working tree. By default, the {bf:CSO_TOOLKIT_ROOT} environment variable,
else the clone whose {bf:stata/src} holds this command.{p_end}

{phang}
{cmd:toolkitversion()} is the release tag to vendor, such as {bf:v0.16.0}
({bf:0.16.0} gets the {bf:v}); by default the clone's latest release tag
(pre-release tags passed over).{p_end}

{phang}
{cmd:vendorlayout()} says where the helpers go: {bf:language} (the default) puts
them in {bf:00_functions/R/}, with room for {bf:python/} and {bf:stata/} beside
it; {bf:flat} puts them in {bf:00_functions/} itself, the only layout before
v0.21.0. The profile, {bf:tools/check.R} and {bf:tests/testthat.R} name the
folder you choose, with or without {cmd:vendor}.{p_end}

{phang}
{cmd:workflows} also writes the opt-in GitHub Actions workflows to
{bf:.github/workflows/}. {bf:check-record.yml} is always written.{p_end}

{phang}
{cmd:git} runs {bf:git init} (when {it:path} is not a repository yet) with
{bf:develop} as the first branch, sets {bf:core.hooksPath} to
{bf:.githooks}, and stages {bf:.githooks/pre-push} and {bf:tools/check}
with their executable bit. It never commits, creates a remote or pushes.
Git must be on the PATH and {cmd:shell} allowed.{p_end}

{phang}
{cmd:overwrite} replaces existing files whose content differs.{p_end}

{pstd}
The command stops with a {bf:[cso_toolkit.create_official_stats_project]} envelope, before writing
anything, when {cmd:collaboration()} is missing or unknown, when a target
file exists with different content and {cmd:overwrite} is not given, when
vendoring has no git clone to copy from, the tag does not exist there or a
named file is not in it, or when {cmd:git} (or vendoring) is asked for and
git is not installed.{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. create_official_stats_project "$tempdir/dw-nutrition", collaboration(single-producer) title("Nutrition indicators pipeline")}{p_end}
{phang}{cmd:. display r(nwritten) " files; " r(path1) ": " r(status1)}{p_end}
{phang}{cmd:. create_official_stats_project "C:/GitHub/dw-nutrition", collaboration(multi-producer) members(alice bob) vendor toolkitsource("C:/GitHub/cso-toolkit") git}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 26 tabbed}{...}
{synopt:{cmd:r(n)}}number of files (scalar){p_end}
{synopt:{cmd:r(path}{it:#}{cmd:)}}each file, relative to {it:path}, sorted{p_end}
{synopt:{cmd:r(status}{it:#}{cmd:)}}{bf:written}, {bf:overwritten} or {bf:unchanged}{p_end}
{synopt:{cmd:r(nwritten)}, {cmd:r(noverwritten)}, {cmd:r(nunchanged)}}the counts (scalars){p_end}
{synopt:{cmd:r(project)}}the project's name (the folder's){p_end}
{synopt:{cmd:r(templates)}}the templates folder read{p_end}
{synopt:{cmd:r(pulled_version)}, {cmd:r(pulled_commit)}}the tag vendored and its commit (with {cmd:vendor}){p_end}
{synopt:{cmd:r(nvendored)}}number of helpers vendored (scalar){p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:create_official_stats_project()} in {bf:r/R/create_project.R} and
{bf:python/src/create_project.py}. See also {helpb create_research_project},
{helpb dw_set_collaboration}, {helpb cso_toolkit_check},
{helpb create_dw_sector_script}.{p_end}
