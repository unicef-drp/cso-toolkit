{smcl}
{* *! version 1.0 26DEC2026}{...}
{viewerjumpto "Syntax" "dw_run##syntax"}{...}
{viewerjumpto "Description" "dw_run##description"}{...}
{viewerjumpto "Options" "dw_run##options"}{...}
{viewerjumpto "The run plan" "dw_run##plan"}{...}
{viewerjumpto "Settings" "dw_run##settings"}{...}
{viewerjumpto "The verdict" "dw_run##verdict"}{...}
{viewerjumpto "The log and the run's record" "dw_run##records"}{...}
{viewerjumpto "Differences from R" "dw_run##differences"}{...}
{viewerjumpto "Examples" "dw_run##examples"}{...}
{viewerjumpto "Returns" "dw_run##returns"}{...}
{viewerjumpto "See also" "dw_run##seealso"}{...}
{viewerjumpto "Author" "dw_run##author"}{...}

{title:Title}

{phang}
{bf:dw_run} {hline 2} Run any part of the pipeline from the run plan: every sector, one sector, one domain or some indicators.

{marker syntax}{...}
{title:Syntax}

{p 8 17 2}
{cmd:dw_run} [{cmd:,} {cmdab:sec:tor(}{it:names}{cmd:)} {cmdab:dom:ain(}{it:names}{cmd:)} {cmdab:ind:icator(}{it:codes}{cmd:)}
{break}    {cmdab:act:ion(}{bf:export}|{bf:plan}|{bf:load}{cmd:)} {cmd:on_error(}{bf:stop}|{bf:continue}{cmd:)}
{break}    {cmd:plan(}{it:file}{cmd:)} {cmd:log_file(}{it:file}{cmd:)} {cmd:nolog} {cmd:strict} {cmdab:ver:bose} {cmd:debug}]

{pstd}
Several sectors, domains or codes are given separated by spaces:
{cmd:sector(gn cpd)}.{p_end}

{marker description}{...}
{title:Description}

{pstd}
{cmd:dw_run} is the Stata sibling of R's {bf:dw_run()}. It reads the run
plan ({bf:run_plan.yml} in the repository root), works out the steps the
selection asks for, runs them in the plan's order, compares the outputs
the plan lists with their references, and ends with a verdict:
{bf:clean}, {bf:differs}, {bf:unverified} or {bf:errors}.{p_end}

{pstd}
A step is a do-file. Each one is run with {cmd:do}, from the repository
root ({cmd:$projectFolder}). The working directory is put back after each
step and when the run ends, whatever the step did and however the run
ended.{p_end}

{pstd}
What is run depends on the selection:{p_end}
{phang}
  - no selection: every sector, in the plan's order.{p_end}
{phang}
  - {cmd:sector()}: those sectors, with their domains.{p_end}
{phang}
  - {cmd:sector()} and {cmd:domain()}: the sector's setup, then those
domains. The sector's finish and its comparisons are not run.{p_end}
{phang}
  - {cmd:indicator()} with codes that have a script of their own in the
plan: the setup of their sector and domain, the scripts the codes need
({bf:needs}), then the scripts of the codes. The node's finish is not run,
and a note says which assembled output was not remade.{p_end}
{phang}
  - {cmd:sector()} [{cmd:domain()}] and {cmd:indicator()} with codes that the
node's shared steps make: the node's steps, which read the codes with
{help dw_run_indicators:dw_run_indicators} and make only those. The node
must say {bf:selects: indicators} in the plan. The comparison is kept to
the rows of those codes.{p_end}

{pstd}
Inside a step, {help dw_run_indicators:dw_run_indicators} gives the codes
the step is asked for and {help dw_run_scope:dw_run_scope} the sector, the
domains and the codes of the run.{p_end}

{pstd}
Everything about the plan is checked before a step runs. A plan with an
unknown key, two siblings of one name, a code listed twice, a {bf:needs}
that cannot be met, a comparison without {bf:output}, {bf:reference} or
{bf:by}, or a step whose file is not there stops the call with return code
198 and says every problem it found. A selection the plan cannot serve is
refused in the same way.{p_end}

{marker options}{...}
{title:Options}

{phang}
{opt sector(names)} the sectors to run, as the plan names them.{p_end}

{phang}
{opt domain(names)} the domains to run. Needs {cmd:sector()}.{p_end}

{phang}
{opt indicator(codes)} the indicator codes to run. A code with a script of
its own is found in the plan. A code that a node's shared steps make needs
{cmd:sector()} (and {cmd:domain()}, when the node is a domain): the Stata
command does not read the indicator register, so it cannot find the node
from the code alone.{p_end}

{phang}
{opt action(export|plan|load)} {bf:export}, the default, runs the steps.
{bf:plan} lists the steps the selection would run, and runs nothing.
{bf:load} runs nothing either: it reads the deposited outputs of the
selection with {help dw_use:dw_use} and leaves their rows in memory, kept
to the codes asked for.{p_end}

{phang}
{opt on_error(stop|continue)} what a failed step does. {bf:stop} ends the
run at the step, with the step's return code. {bf:continue} ends the node
of the step, skips what depends on it (the domains of a sector whose step
failed; the finish of a sector one of whose domains failed) and goes on
with the other nodes; the run then ends with the verdict {bf:errors} and
return code 0. A step that ends with return code 1 (Break, or {cmd:exit 1})
stops the run whichever is set. The default is {bf:continue} in batch mode
and {bf:stop} in an interactive session.{p_end}

{phang}
{opt plan(file)} the plan's file, relative to the repository root or
absolute. The default is {cmd:$dw_run_plan} when it is set, else
{bf:run_plan.yml}.{p_end}

{phang}
{opt log_file(file)} the file of the run's log, relative to the repository
root or absolute. With it no run folder is made.{p_end}

{phang}
{opt nolog} writes no log and no run folder.{p_end}

{phang}
{opt strict} accepted so that a call reads the same in the three
languages. It has no effect: in R it turns the indicator register's
warnings into errors, and Stata does not read the register.{p_end}

{phang}
{opt verbose}, {opt debug} more on the console. See
{help dw_verbosity:dw_verbosity}.{p_end}

{marker plan}{...}
{title:The run plan}

{pstd}
The plan is the YAML file R reads. Its top level has {bf:code_root} (the
folder of the scripts, relative to the repository root) and {bf:sectors}.
A sector has any of {bf:setup}, {bf:steps}, {bf:indicators}, {bf:finish},
{bf:compare}, {bf:selects} and {bf:domains}; a domain has the same parts,
without {bf:domains}.{p_end}

{phang}
  - {bf:setup}, {bf:steps}, {bf:finish}: lists of do-files, relative to
{bf:code_root}.{p_end}
{phang}
  - {bf:indicators}: a list of entries {c -(}{bf:code}, {bf:script},
{bf:output}{c )-}, with {bf:needs} (codes of the same node, listed before)
and, to compare the indicator's own output, {bf:reference} and {bf:by}.{p_end}
{phang}
  - {bf:compare}: a list of entries {c -(}{bf:output}, {bf:reference},
{bf:by}{c )-}, with {bf:value_cols}, {bf:numeric_value_cols}, {bf:tol},
{bf:label}, {bf:indicator_col} and {bf:report}; with {bf:report: true},
also {bf:unit_col}, {bf:base_units}, {bf:base_units_pattern},
{bf:group_col}, {bf:level_names}, {bf:max_lines} and {bf:refresh}
({bf:false} keeps a report that is there).{p_end}
{phang}
  - {bf:selects: indicators}: the node's steps read
{cmd:dw_run_indicators} and make only the codes asked for.{p_end}

{pstd}
An {bf:output} is relative to the working-data root
({cmd:$teamsWrkData}), and stays inside it: an absolute output, or one that
goes up a folder ({bf:..}), is refused, as are a {bf:label} that is a path
(it names the report file) and a sector named {bf:.} or {bf:..} or with a
slash or a backslash in its name (it names the sector's folder of records).
A {bf:reference} is {bf:canonical} (the same path
under {cmd:$teamsWrkDataCanonical}), a path relative to that root, or an
absolute path. A node's steps run in this order: setup, steps, the
indicators in the order of the list, finish, the comparisons.{p_end}

{pstd}
The reader takes the YAML a plan is written in: maps and lists in block
or flow form, quoted and plain values, comments. What it does not read it
refuses, with the line, and never reads as something else: block scalars
({bf:|} and {bf:>}); anchors, aliases and tags; in double quotes, an
escape other than {bf:\\ \" \/ \n \t \r \xHH \uHHHH} (write a path
with backslashes in single quotes); a plain value with a colon at its end
or a colon and a space inside it. A name with a space in a list of names
({bf:by}, {bf:value_cols}, {bf:numeric_value_cols}, {bf:base_units},
{bf:level_names}, {bf:needs}) or in a {bf:code} is refused too, since a
Stata list is split on spaces; R reads such a name. So is a value written
on the line below its key, which R reads: write it on the key's line. A
flow list with an empty item ({bf:[a, , b]}) is refused, as in R.{p_end}

{marker settings}{...}
{title:Settings}

{pstd}
{cmd:dw_run} reads the globals the project profile sets:{p_end}

{phang}
{cmd:$projectFolder} the repository root. Required.{p_end}
{phang}
{cmd:$teamsWrkData}, {cmd:$teamsWrkDataCanonical} the working-data root
and the canonical one. The first is required by {cmd:action(export)}.{p_end}
{phang}
{cmd:$dw_mode} {bf:producer} or {bf:reviewer}. In producer mode a code
that a node's shared steps make cannot be run on its own: the steps would
write a file with those codes only over the deposit.{p_end}
{phang}
{cmd:$dw_run_plan} the plan's file, when it is not {bf:run_plan.yml}.{p_end}
{phang}
{cmd:$dw_records_dir} the records folder. When it is set, a run keeps a
folder of its own under it; see below.{p_end}
{phang}
{cmd:$teamsFolderCanonical}, {cmd:$dwZDrive}, {cmd:$dw_z_available},
{cmd:$dw_records_mirror} the shared stores a run's folder is copied to;
{cmd:$dw_records_mirror} set to {bf:0}, {bf:false}, {bf:no} or {bf:off}
keeps it local.{p_end}
{phang}
{cmd:$repoBranch}, {cmd:$repoCommit} the branch and the commit when the
profile was run. When either is set and the checkout has moved since, the
call stops with return code 459.{p_end}
{phang}
{cmd:$dw_verbose} the verbosity; see {help dw_verbosity:dw_verbosity}.{p_end}

{marker verdict}{...}
{title:The verdict}

{pstd}
Each node that ran a producing step gets a verdict, and the run gets the
worst of them:{p_end}

{phang}
{bf:errors} a step failed.{p_end}
{phang}
{bf:differs} a comparison found rows added, removed or changed.{p_end}
{phang}
{bf:unverified} nothing differs, but something could not be checked: a
comparison could not be made (no reference, no canonical root, an output
that was not written), or the node wrote no output the plan lists, or
compared nothing.{p_end}
{phang}
{bf:clean} every output the plan lists was written and reproduces its
reference.{p_end}

{pstd}
The outputs of a node are those its plan entries list: the {bf:output} of
each indicator that ran and of each {bf:compare} entry. A difference is a
signal, not a failure: the call ends with return code 0 and the verdict
says what was found.{p_end}

{marker records}{...}
{title:The log and the run's record}

{pstd}
The log is plain text, with the lines of R's log: the call, the branch,
the commit, the user and the mode, a heading for each node, each step with
its duration, each output and comparison, the run summary, a line for each
node and the verdict. It is written line by line, and each line is saved
before the next step runs: a step that closes every log
({cmd:log close _all}) or clears the session ({cmd:clear all}) loses
nothing of it. What a step itself prints goes to Stata's own log, not to
the run's; when a step fails, its last lines are copied into the run's
log, unless the step closed the logs, which the log then says.{p_end}

{pstd}
Without {cmd:$dw_records_dir} the log is
{bf:logs/dw_run_<branch>_<user>.txt} in the repository root.{p_end}

{pstd}
With {cmd:$dw_records_dir} each run keeps a folder,
{bf:<records>/<sector>/runs/<UTC time>_<mode>_<user>/}
({bf:<records>/_all/runs/} for a run of more than one sector), with:{p_end}

{phang}
  - {bf:log.txt}, the log;{p_end}
{phang}
  - {bf:compare/}, the detailed reports of the comparisons that ask for
one ({bf:report: true});{p_end}
{phang}
  - {bf:records/<folder>/}, the {bf:manifest.yml}, {bf:review.yml}, {bf:reads.yml} and
{bf:produced.yml} of each data folder the run writes to, and the producer's
and the reviewer's report, as they were when the run ended;{p_end}
{phang}
  - {bf:run.json}, the record of the run, with the keys, the order and
the formats of R's: the call, the nodes, the folders, the mode, the user,
the branch, the commit, the toolkit version, the verdict, each node's
verdict, each step, each file {helpb dw_use} read ({bf:inputs}, also in
{bf:inputs.jsonl}), each file fetched or read from a frozen copy
({bf:fetches}, also in {bf:fetches.jsonl}), both also at the end of the log,
and each file of the folder with its SHA-256.{p_end}

{pstd}
The folder of a producer's run is then copied to the same place under
{cmd:$teamsFolderCanonical} and, when {cmd:$dw_z_available} is true, under
{cmd:$dwZDrive}. Run folders are only added: a run folder a store already
has is never replaced, and earlier finished producer runs a store lacks
are copied too. A run is finished when its {bf:run.json} reads, with the
time it ended: a run whose {bf:run.json} a crash cut short is not copied.
The run also copies the {bf:manifest.yml} of each data folder it writes
to, in place of the store's copy: under another name first, then moved,
so a store never holds half a manifest. A reviewer's run copies
nothing to the stores, as {cmd:dw_save} writes nothing there in reviewer
mode. A copy that fails
is said, and stops nothing: the next run that reaches the store copies it.
A records folder outside the repository is not copied.{p_end}

{marker differences}{...}
{title:Differences from R}

{pstd}
The selection, the order of the steps, the codes each step is given, the
verdicts, the log's lines, the run folder and {bf:run.json} are R's. These
parts differ:{p_end}

{phang}
{bf:Steps are do-files.} A step of a selected node that is not a do-file
stops the call before anything runs, saying that it is an R script and
that R's {bf:dw_run()} runs it. Steps of nodes outside the selection are
only checked to exist. (R refuses a plan that lists a do-file, so a plan
serves one language.) Each do-file runs under the version of this Stata,
{cmd:c(stata_version)}, as one typed in a new session does; a step that
needs another version sets it with its own {cmd:version} line.{p_end}

{phang}
{bf:The indicator register is not read.} R finds the node of a code that
shared steps make in the indicator register; Stata needs {cmd:sector()}
(and {cmd:domain()}) with such a code. The register's findings are not
part of the run summary, and {cmd:strict} has no effect.{p_end}

{phang}
{bf:There is no quit_on_failure.} A batch Stata ends with exit code 0
whatever a do-file did, so the caller reads {cmd:r(verdict)} (or
{bf:run.json}) to know how the run ended. With {cmd:on_error(stop)} the
command ends with the failed step's return code.{p_end}

{phang}
{bf:There is no dw_log_output and no dw_log_compare.} In R a step can log
an output or a comparison of its own, and mark an output as not compared
on purpose. In Stata the outputs of a node are those the plan lists, and
the comparisons are the plan's. No output is "not compared, on purpose";
an output the plan lists with no reference is counted as not compared, as
in R. An output the plan lists is always
written in the log (R writes the line when verbose), with the rows and
columns of a {bf:.dta} file only.{p_end}

{phang}
{bf:A dw_run inside a step is refused.} The command keeps one run's
selection and log at a time; R's can nest. The call inside the step ends
with return code 198, which fails the step.{p_end}

{phang}
{bf:Comparisons are made by} {help dw_compare:dw_compare}. An output that
is not a {bf:.dta} file is read with {help dw_use:dw_use} and its columns
of digits are made numeric before it is compared. As in R,
{bf:value_cols} gives the columns to compare (none given: every column the
two files share) and {bf:numeric_value_cols} does not narrow them: it
names the columns whose drift the profile measures. A column of either
list that one of the two files lacks is left out, and the rest compared;
when no column of {bf:value_cols} is left, R compares the keys alone and
Stata refuses the comparison, so the node is unverified. The tolerance differs:
Stata applies {bf:tol} to every numeric column it compares, and R only to
the columns in {bf:numeric_value_cols}, comparing the others as text. The
detailed report is the Markdown file, with the profile of the differences
beside it.{p_end}

{phang}
{bf:A run of some indicators returns no rows.} R's result holds the fresh
rows of the codes that ran ({bf:rows}); Stata's {cmd:r()} does not. Read
them with {cmd:action(load)}, or from the outputs.{p_end}

{phang}
{bf:There is no log_message() for the steps.} R binds a
{bf:log_message()} that writes a step's lines in the run's log. In Stata
what a step prints stays in Stata's own log; the run's log holds the
lines of {cmd:dw_run}, and the last lines of a step that failed.{p_end}

{phang}
{bf:The log} names the call in Stata's syntax and the version of Stata.
The name of the run folder and the times in {bf:run.json} are UTC; when
the machine gives no UTC clock, they are local, and {bf:run.json} gives
them without the Z of UTC.{p_end}

{phang}
{bf:The project profile's hooks are not called.} R calls the profile's
{bf:dw_run_summary()} after a run of one sector, and copies the run's
records into the profile's record globals ({bf:dw_created_files},
{bf:dw_compare_log}, {bf:dw_repro_problems}) when they exist. Stata does
neither: the run's records are {cmd:r()}, the log and {bf:run.json}.{p_end}

{phang}
{bf:The results} come back in {cmd:r()}, numbered, in place of R's list.{p_end}

{marker examples}{...}
{title:Examples}

{pstd}
In a project whose profile has been run ({cmd:$projectFolder} and the
working-data roots are set) and whose plan has a sector {bf:gn}:{p_end}

{pstd}
List the steps of the whole plan, and run nothing:{p_end}

{phang2}{cmd:. dw_run, action(plan)}{p_end}

{pstd}
Run one sector, and read the verdict:{p_end}

{phang2}{cmd:. dw_run, sector(gn)}{p_end}
{phang2}{cmd:. display "`r(verdict)': `r(n_ok)' of `r(n_steps)' steps, `r(n_differing)' comparisons differ"}{p_end}

{pstd}
Run one code of a sector whose steps make only the codes asked for, going
on after a failed step:{p_end}

{phang2}{cmd:. dw_run, sector(gn) indicator(GN_A) on_error(continue)}{p_end}

{pstd}
Read the deposited output of the sector, running nothing:{p_end}

{phang2}{cmd:. dw_run, sector(gn) action(load)}{p_end}

{marker returns}{...}
{title:Returns}

{pstd}
Every action returns:{p_end}

{pstd}
{cmd:r(action)} — {bf:export}, {bf:plan} or {bf:load}{break}
{cmd:r(call)} — the call, as the log names it{break}
{cmd:r(plan)} — the plan's file{break}
{cmd:r(n_steps)} — the number of steps of the selection{break}
{cmd:r(step}{it:i}{cmd:)} — the {it:i}-th step: its do-file, or the output of a comparison{break}
{cmd:r(step}{it:i}{cmd:_node)} — its node: {bf:gn}, {bf:cpd/cm}{break}
{cmd:r(step}{it:i}{cmd:_kind)} — {bf:setup}, {bf:steps}, {bf:indicator}, {bf:finish} or {bf:compare}{break}
{cmd:r(step}{it:i}{cmd:_indicators)} — the codes the step is given; empty for all{break}
{cmd:r(step}{it:i}{cmd:_output)} — the output the plan lists for it{break}
{cmd:r(n_notes)}, {cmd:r(note}{it:j}{cmd:)} — what a run of some indicators leaves out{p_end}

{pstd}
{cmd:action(export)} also returns:{p_end}

{pstd}
{cmd:r(verdict)} — {bf:clean}, {bf:differs}, {bf:unverified} or {bf:errors}{break}
{cmd:r(log_file)} — the log; empty with {cmd:nolog}{break}
{cmd:r(run_dir)} — the run's folder; empty without {cmd:$dw_records_dir}{break}
{cmd:r(n_ok)}, {cmd:r(n_error)}, {cmd:r(n_skipped)} — the steps that ran, failed and were skipped{break}
{cmd:r(n_nodes)} — the nodes that have a verdict{break}
{cmd:r(n_outputs)}, {cmd:r(n_comparisons)}, {cmd:r(n_differing)}, {cmd:r(n_problems)} — outputs written, comparisons made, comparisons that differ, and outputs or comparisons that could not be checked{break}
{cmd:r(step}{it:i}{cmd:_status)} — {bf:ok}, {bf:error} or {bf:skipped}{break}
{cmd:r(step}{it:i}{cmd:_duration)} — seconds{break}
{cmd:r(step}{it:i}{cmd:_message)} — the error, or why the step was skipped{break}
{cmd:r(node}{it:j}{cmd:)}, {cmd:r(node}{it:j}{cmd:_verdict)}, {cmd:r(node}{it:j}{cmd:_outputs)}, {cmd:r(node}{it:j}{cmd:_comparisons)}, {cmd:r(node}{it:j}{cmd:_reason)} — each node with a verdict, and why{p_end}

{pstd}
{cmd:action(load)} also returns {cmd:r(n_files)}, {cmd:r(files)} and
{cmd:r(n_rows)}, and leaves the rows in memory.{p_end}

{pstd}
A run that stops at a step ({cmd:on_error(stop)}) returns nothing: it ends
with the step's return code, the log says where it stopped, and its
{bf:run.json} has the verdict {bf:STOPPED}.{p_end}

{pstd}
{cmd:r(warning_codes)} has the codes of the warnings raised during the call;
{helpb dw_warnings} has the rest of each.{p_end}

{marker seealso}{...}
{title:See also}

{phang}
{help dw_run_indicators:dw_run_indicators} — the codes a step is asked for.{p_end}
{phang}
{help dw_run_scope:dw_run_scope} — the sector, the domains and the codes of the run.{p_end}
{phang}
{help dw_compare:dw_compare} — the comparison a run makes.{p_end}
{phang}
{help dw_use:dw_use} — the reader {cmd:action(load)} uses.{p_end}
{phang}
{help dw_verbosity:dw_verbosity} — how much is printed.{p_end}

{marker author}{...}
{title:Author}

{pstd}
João Pedro Azevedo. A port of R's {bf:dw_run()}.{p_end}
