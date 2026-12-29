{smcl}
{* *! version 1.0 14DEC2026}{...}
{viewerjumpto "Syntax" "dw_test_scripts##syntax"}{...}
{viewerjumpto "Description" "dw_test_scripts##description"}{...}
{viewerjumpto "Options" "dw_test_scripts##options"}{...}
{viewerjumpto "Rules" "dw_test_scripts##rules"}{...}
{viewerjumpto "Examples" "dw_test_scripts##examples"}{...}
{viewerjumpto "Stored results" "dw_test_scripts##stored_results"}{...}
{viewerjumpto "Author" "dw_test_scripts##author"}{...}

{title:Title}

{phang}
{bf:dw_test_scripts} {hline 2} The contract auditor: flag raw IO and network commands in do-files and ado-files.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_test_scripts} {it:path} [{cmd:,} {opt pat:tern(regex)} {opt norec:ursive}
{opt ignoref:iles(names)} {opt ignored:irs(names)}
{opt custom:rules(rules)} {opt error:onviolation} {opt clear}]

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_test_scripts} scans the do-files and ado-files under {it:path} (a
folder, or one file) for direct calls to the raw file-IO and network
commands that cso-toolkit wraps. A script should read and write files with
{help dw_use} and {help dw_save}, and reach external data with
{help dw_api_fetch}; each raw call it makes is a
violation, reported with its file, line, rule, family, message, suggested
replacement and the line itself.{p_end}

{pstd}
Each line is matched after its string literals ({bf:"..."} and compound
quotes) are blanked to {bf:""} and its comments ({bf:*} at the start of a
line, {bf://} and block comments) are removed, so a string or a comment
never matches; a rule marked {bf:raw} sees the strings. Add the comment
{bf:// cso-allow:} {it:rule-id}[{bf:,} {it:rule-id}] to a line to silence
those rules on it, for the rare call that is meant to be raw, such as a
merge with a tempfile. Files and folders whose name starts with a dot are not
read.{p_end}

{pstd}
Only {bf:io} and {bf:api} violations fail the audit; a custom rule in
another family ({bf:style}, say) is reported but never fails it.{p_end}

{marker options}{...}
{title:Options}

{phang}
{opt pattern(regex)} is the file names to scan; default {bf:\.(do|ado)$},
case ignored.{p_end}

{phang}
{opt norecursive} scans {it:path} only, not its subfolders.{p_end}

{phang}
{opt ignorefiles(names)} are file names skipped wherever they are. The
default lists the toolkit's own ado files that wrap the raw commands
({bf:dw_use.ado}, {bf:dw_save.ado}, {bf:dw_api_fetch.ado}, ...), so a
vendored copy is not flagged.{p_end}

{phang}
{opt ignoredirs(names)} are folder names skipped below {it:path}; default
{bf:.git node_modules}.{p_end}

{phang}
{opt customrules(rules)} adds rules, each written in parentheses as five
quoted words, id, family, pattern (a regular expression), message and
suggestion, and {bf:raw} as a sixth word for a rule that sees string
literals: {cmd:customrules(("my-rule" "style" "print\(" "print() in a script." "use display"))}.
A malformed rule stops with error 198.{p_end}

{phang}
{opt erroronviolation} stops with error 459 when there is an {bf:io} or
{bf:api} violation, naming up to five offending files.{p_end}

{phang}
{opt clear} replaces the data in memory with the violations, one row
each: {cmd:file}, {cmd:line}, {cmd:rule}, {cmd:family}, {cmd:message},
{cmd:suggest}, {cmd:snippet}.{p_end}

{marker rules}{...}
{title:Rules}

{pstd}
A command is the first word of a line, after {cmd:quietly},
{cmd:noisily} or {cmd:capture}.{p_end}

{synoptset 22 tabbed}{...}
{synopt:{bf:io-use}}{cmd:use}{p_end}
{synopt:{bf:io-save}}{cmd:save}, {cmd:saveold}{p_end}
{synopt:{bf:io-merge}}{cmd:merge}, {cmd:joinby}, {cmd:cross}{p_end}
{synopt:{bf:io-append}}{cmd:append}{p_end}
{synopt:{bf:io-import-delimited}}{cmd:import delimited}, {cmd:insheet}{p_end}
{synopt:{bf:io-export-delimited}}{cmd:export delimited}, {cmd:outsheet}{p_end}
{synopt:{bf:io-xlsx}}{cmd:import excel}, {cmd:export excel}{p_end}
{synopt:{bf:io-import-other}}{cmd:import} or {cmd:export} of {cmd:sas}, {cmd:sasxport5}, {cmd:sasxport8}, {cmd:spss} or {cmd:dbase}; {cmd:infile}, {cmd:infix}{p_end}
{synopt:{bf:io-file-open}}{cmd:file open}{p_end}
{synopt:{bf:io-yaml}}{cmd:yaml read}, {cmd:yaml write}{p_end}
{synopt:{bf:api-copy-url}}{cmd:copy} from a URL (raw){p_end}
{synopt:{bf:api-url-read}}{cmd:use}, {cmd:import}, {cmd:insheet}, {cmd:infile} or {cmd:infix} of a URL (raw){p_end}
{synopt:{bf:api-sdmx}}{cmd:sdmxuse}{p_end}
{synopt:{bf:api-wbopendata}}{cmd:wbopendata}{p_end}
{synopt:{bf:api-download}}{cmd:shell}, {cmd:winexec} or {cmd:!} running curl, wget or Invoke-WebRequest{p_end}
{synopt:{bf:api-mode}}{cmd:global dw_mode}, except {cmd:reviewer}, and {cmd:global dw_apis_allowed}, except {cmd:false} (raw); not in a file named {bf:profile}...{p_end}

{marker examples}{...}
{title:Examples}

{phang}{cmd:. dw_test_scripts "$tempdir/review/scripts"}{p_end}
{phang}{cmd:. dw_test_scripts "$tempdir/review/scripts/01_prep.do", customrules(("custom-print" "style" "\bprint\(" "print() in a pipeline script." "use display"))}{p_end}
{phang}{cmd:. dw_test_scripts "$tempdir/review/scripts", clear}{p_end}
{phang}{cmd:. capture noisily dw_test_scripts "$tempdir/review/scripts", erroronviolation}{p_end}

{marker stored_results}{...}
{title:Stored results}

{synoptset 22 tabbed}{...}
{synopt:{cmd:r(N)}}the number of violations{p_end}
{synopt:{cmd:r(nfiles)}}the number of files scanned{p_end}
{synopt:{cmd:r(file}{it:#}{cmd:)}, {cmd:r(line}{it:#}{cmd:)}}the file and line of violation {it:#}{p_end}
{synopt:{cmd:r(rule}{it:#}{cmd:)}, {cmd:r(family}{it:#}{cmd:)}}its rule and family{p_end}
{synopt:{cmd:r(message}{it:#}{cmd:)}, {cmd:r(suggest}{it:#}{cmd:)}}what it is and what to use{p_end}
{synopt:{cmd:r(snippet}{it:#}{cmd:)}}the line{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo (UNICEF Chief Statistician Office). The Stata sibling of
{bf:dw_test_scripts()} in {bf:r/R/test_scripts.R} and
{bf:python/src/test_scripts.py}, which audit {bf:.R} and {bf:.py}
scripts.{p_end}
