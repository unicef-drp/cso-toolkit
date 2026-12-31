*! version 1.0 26DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_run -- run any part of the pipeline from the run plan (#462).
*
* The Stata sibling of R's dw_run(): one command for every level of a
* repository's pipeline (the whole of it, one sector, one domain of a
* sector, some indicators), from the same run plan (run_plan.yml). It runs
* the plan's .do steps, logs and compares the outputs the plan names, and
* gives a verdict for each node (a sector, or a domain of one) and for the
* run. See the help file for what differs from R.
*
*   dw_run [, sector() domain() indicator() action() on_error() plan()
*             log_file() nolog strict verbose debug]
*
* How it is built. Everything a call needs is worked out before a step
* runs, in Mata: the plan is read (a YAML reader for the plan's subset of
* YAML), checked, the selection resolved and the steps listed. The steps
* are then published as locals of _dw_run_main, which runs them. The state
* of a run lives in those locals, never in Mata globals or in open file
* handles: a step may -clear all- or -log close _all-, and the run goes on.
* The run log is written one line at a time (open, append, close).
*
* While a step runs, the selection is in globals that dw_run_indicators and
* dw_run_scope read: DW_RUN_ACTIVE, DW_RUN_NODE, DW_RUN_SECTOR,
* DW_RUN_DOMAINS, DW_RUN_INDICATORS. dw_run drops every DW_RUN_* global when
* it ends, however it ends.

cap program drop dw_run
program define dw_run, rclass
    version 16
    syntax [, SECtor(string) DOMain(string) INDicator(string) ACTion(string) ///
              ON_error(string) PLAN(string) LOG_file(string) noLOG STRICT VERbose DEBUG]

    * A step that calls dw_run: refused (the outer run's selection and log
    * are in globals that the inner call would take over, then drop).
    if "$DW_RUN_ACTIVE" == "1" {
        di as error `"{p 0 4 2}[cso_toolkit.dw_run] dw_run was called inside a step of $DW_RUN_NODE, while a run is on; nothing was run by this call.{p_end}"'
        di as error "{p 2 6 2}Why: the Stata dw_run keeps one run's selection and log at a time, so a run inside a run would take them over (R's dw_run() can nest; this one cannot).{p_end}"
        di as error "{p 2 6 2}Fix: list the other node's steps in the run plan, or call dw_run for it after this run has ended.{p_end}"
        exit 198
    }

    local pwd0 `"`c(pwd)'"'
    local run_dir0 `"$CSO_RUN_DIR"'
    local n_before = 0$DW_WARN_N
    capture noisily _dw_run_main `0'
    local rc = _rc
    if `rc' == 0 {
        return add
        * The codes only: r(n_notes) and r(note#) are the plan's notes.
        quietly dw_warnings, from(`n_before')
        return local warning_codes "`r(warning_codes)'"
    }
    * Whatever happened: no selection left behind, the step log closed, the
    * working directory as it was.
    capture log close __dw_run_step
    capture log close __dw_run_cmp
    capture macro drop DW_RUN_*
    global CSO_RUN_DIR `"`run_dir0'"'
    capture cd `"`pwd0'"'
    if `rc' exit `rc'
end

cap program drop _dw_run_main
program define _dw_run_main, rclass
    version 16
    syntax [, SECtor(string) DOMain(string) INDicator(string) ACTion(string) ///
              ON_error(string) PLAN(string) LOG_file(string) noLOG STRICT VERbose DEBUG]

    local v = ("$dw_verbose" != "0") | ("$dw_debug" == "1") | ("`verbose'" != "") | ("`debug'" != "")
    local d = ("$dw_debug" == "1") | ("`debug'" != "")
    if `"`action'"' == "" local action "export"
    if `"`action'"' == "export" _dw_mode, fn(dw_run) notpublisher("runs no code")
    if `"`on_error'"' == "" local on_error = cond("`c(mode)'" == "batch", "continue", "stop")
    local nolog = ("`log'" == "nolog")

    * 1. The arguments, the root and the plan file.
    mata: _dwrun_prep1()
    if `d' di as text `"[cso_toolkit.dw_run:debug] root=`root' | plan=`planfile' | action=`action'"'

    * 2. What git says about the root, for the check that the checkout has
    *    not moved and for the header of the log.
    local gitbranch ""
    local gitcommit ""
    if "`action'" == "export" | ("`action'" == "plan" & `"$repoBranch$repoCommit"' != "") {
        capture _dw_git info using `"`root'/run_plan.yml"'
        if _rc == 0 {
            local gitbranch `"`r(branch)'"'
            local gitcommit `"`r(commit)'"'
        }
    }

    * 3. The plan, the selection and the steps; action(plan) is printed here.
    mata: _dwrun_prep2()

    if "`strict'" != "" & `v' {
        di as text "{p 0 4 2}[cso_toolkit.dw_run] note: strict has no effect in Stata, which does not read the indicator register (R's dw_run(strict = TRUE) does).{p_end}"
    }

    *------------------------------------------------------------------
    * action(plan): the steps, and nothing run
    *------------------------------------------------------------------
    if "`action'" == "plan" {
        forvalues i = `N'(-1)1 {
            return local step`i'_output `"`R`i'_output'"'
            return local step`i'_indicators `"`R`i'_inds'"'
            return local step`i'_kind "`R`i'_kind'"
            return local step`i'_node `"`R`i'_node'"'
            return local step`i' `"`R`i'_step'"'
        }
        forvalues j = `NN'(-1)1 {
            return local note`j' `"`note`j''"'
        }
        return scalar n_notes = `NN'
        return scalar n_steps = `N'
        return local plan `"`planfile'"'
        return local call `"`calltxt'"'
        return local action "plan"
        exit
    }

    *------------------------------------------------------------------
    * action(load): the deposited outputs of the selection, in memory
    *------------------------------------------------------------------
    if "`action'" == "load" {
        local files ""
        local have 0
        tempfile acc cur
        forvalues j = 1/`LN' {
            global CSO_UNLISTED 1
            quietly dw_use, filename(`"`wrk'/`L`j'_out'"')
            if !`L`j'_whole' {
                capture confirm variable `L`j'_col'
                if _rc {
                    di as error `"{p 0 4 2}[cso_toolkit.dw_run] `L`j'_out' has no column `L`j'_col', so the rows of `L`j'_codes' cannot be picked.{p_end}"'
                    di as error "{p 2 6 2}Why: the codes' rows are picked by the column that holds the indicator codes.{p_end}"
                    di as error "{p 2 6 2}Fix: set indicator_col in the plan's compare entry for this output.{p_end}"
                    exit 111
                }
                _dw_run_keepcodes `L`j'_col', codes(`L`j'_codes')
                if _N == 0 {
                    _dw_warn RUN_OUTPUT_EMPTY, fn(dw_run) ///
                        message(`"`L`j'_out' has no row of `L`j'_codes'."') ///
                        why("the deposited file holds none of those codes.") ///
                        fix("check the codes, and that the node makes them.")
                }
            }
            * The files read before this one first: the plan's order, as R's
            * bind_rows keeps it (#581).
            if `have' {
                quietly save `"`cur'"', replace
                quietly use `"`acc'"', clear
                capture noisily append using `"`cur'"'
                if _rc {
                    local rc = _rc
                    di as error `"{p 0 4 2}[cso_toolkit.dw_run] `L`j'_out' cannot be stacked under the files read before it.{p_end}"'
                    di as error "{p 2 6 2}Why: action(load) leaves the rows of every file in one dataset, and a column has text in one file and numbers in another.{p_end}"
                    di as error "{p 2 6 2}Fix: read the files one at a time with dw_use.{p_end}"
                    exit `rc'
                }
            }
            quietly save `"`acc'"', replace
            local have 1
            local files `"`files'`=cond(`j' > 1, ", ", "")'`L`j'_out'"'
        }
        if `v' di as text `"[cso_toolkit.dw_run] Loaded `=_N' row(s) from `LN' file(s): `files'"'
        return scalar n_rows = _N
        return scalar n_files = `LN'
        return local files `"`files'"'
        return local plan `"`planfile'"'
        return local call `"`calltxt'"'
        return local action "load"
        exit
    }

    *------------------------------------------------------------------
    * action(export): run the steps
    *------------------------------------------------------------------
    * Who runs it, and on what.
    _dw_current_user user, session
    local br `"$repoBranch"'
    local cm `"$repoCommit"'
    if `"`br'"' == "" local br `"`gitbranch'"'
    if `"`cm'"' == "" local cm = substr(`"`gitcommit'"', 1, 7)
    local mode `"$dw_mode"'

    * The log: in the run's own folder under the records folder, else
    * logs/ in the root; log_file() names another; nolog writes none.
    local run_dir ""
    local logfile ""
    local started ""
    if !`nolog' {
        if `"`log_file'"' == "" & `"`recdir'"' != "" {
            capture quietly _dw_utc
            if _rc == 0 local started `"`r(now)'"'
            mata: _dwrun_folder()
            local logfile `"`run_dir'/log.txt"'
        }
        else mata: _dwrun_logname()
        mata: (void) _dwrun_mkdirs(_dwrun_dirname(st_local("logfile")))
        mata: _dwrun_truncate(st_local("logfile"))
    }
    if `"`run_dir'"' != "" local reportdir `"`run_dir'/compare"'
    else if `"`logfile'"' != "" mata: st_local("reportdir", _dwrun_dirname(st_local("logfile")) + "/compare")
    else local reportdir `"`root'/logs/compare"'

    global DW_RUN_ACTIVE 1
    global DW_RUN_LOG `"`logfile'"'
    global DW_RUN_QUIET = !`v'
    * Warnings with a code are added to warnings.jsonl in the run's folder (#602).
    if `"`run_dir'"' != "" global CSO_RUN_DIR `"`run_dir'"'
    local w_from = 0$DW_WARN_N
    local w_codes ""
    local n_codes ""
    quietly cd `"`root'"'

    mata: _dwrun_say(_dwrun_icon("start") + " Starting " + st_local("calltxt"), 1, 1)
    local m "Branch: `=cond(`"`br'"' == "", "unknown", `"`br'"')' | Commit: `=cond(`"`cm'"' == "", "unknown", `"`cm'"')' | User: `user' | Mode: `=cond(`"`mode'"' == "", "not set", `"`mode'"')' | Stata: `c(stata_version)' | Plan: `planfile'"
    mata: _dwrun_say(st_local("m"), 0, 1)
    if `"`checknote'"' != "" mata: _dwrun_say(_dwrun_icon("info") + " Note: " + st_local("checknote"), 0, 1)

    local own_failed ""
    local child_failed ""
    local finish_ran ""
    local last_node ""
    local NO 0
    local NC 0
    local NP 0
    local LK 0
    local stopped_at ""
    local stop_rc 0

    forvalues i = 1/`N' {
        local node `"`R`i'_node'"'
        local kind "`R`i'_kind'"
        local parent `"`R`i'_parent'"'
        local S`i'_status "skipped"
        local S`i'_dur ""
        local S`i'_msg ""
        if `"`node'"' != `"`last_node'"' {
            local m "=== `=cond("`parent'" == "", "Sector", "Domain")' `node' ==="
            mata: _dwrun_say(st_local("m"), 0, 1)
            local last_node `"`node'"'
        }
        local skip ""
        if `: list node in own_failed' local skip "an earlier step of this node failed"
        else if "`parent'" != "" & `: list parent in own_failed' local skip "a step of `parent' failed"
        else if "`kind'" == "finish" & `: list node in child_failed' local skip "a domain of this sector failed"
        else if `R`i'_af' & !`: list node in finish_ran' local skip "its finish did not run"
        if "`skip'" != "" {
            local S`i'_msg "`skip'"
            mata: _dwrun_say("   skipped " + st_local("kind") + " " + st_local("R" + st_local("i") + "_txt") + ": " + st_local("skip"), 0, 1)
            continue
        }

        global DW_RUN_ACTIVE 1
        global DW_RUN_NODE `"`node'"'
        global DW_RUN_SECTOR `"`R`i'_sector'"'
        global DW_RUN_DOMAINS `"`R`i'_sd'"'
        global DW_RUN_INDICATORS `"`R`i'_inds'"'

        local t0 = clock("`c(current_date)' `c(current_time)'", "DMYhms")
        capture local t0 = now()
        local ok 1
        local do_cmp 0
        local cmp_inds ""
        if "`kind'" == "compare" {
            local do_cmp 1
            local cmp_inds `"`R`i'_inds'"'
        }
        else {
            local step `"`R`i'_step'"'
            mata: _dwrun_say(_dwrun_icon("run") + " Running " + st_local("step"), 0, 1)
            tempfile steplog
            capture log close __dw_run_step
            capture quietly log using `"`steplog'"', text replace name(__dw_run_step)
            local haslog = (_rc == 0)
            * Under this Stata's version, as a do-file typed in a new session
            * runs, not under the version dw_run is written for (review of #579).
            capture noisily version `=c(stata_version)': do `"`R`i'_file'"'
            local rc = _rc
            capture quietly log close __dw_run_step
            local caught = `haslog' & (_rc == 0)
            * A step may have moved the working directory, or dropped the
            * globals: both are put back.
            capture quietly cd `"`root'"'
            global DW_RUN_ACTIVE 1
            global DW_RUN_LOG `"`logfile'"'
            global DW_RUN_QUIET = !`v'
            global DW_RUN_NODE `"`node'"'
            if `"`run_dir'"' != "" global CSO_RUN_DIR `"`run_dir'"'
            * What the step raised; a step that dropped the globals starts again at 0.
            if 0$DW_WARN_N < `w_from' local w_from 0
            quietly dw_warnings, from(`w_from')
            local w_codes "`w_codes' `r(warning_codes)'"
            local n_codes "`n_codes' `r(note_codes)'"
            local w_from = 0$DW_WARN_N
            local t1 = clock("`c(current_date)' `c(current_time)'", "DMYhms")
            capture local t1 = now()
            local dur = strtrim(string(round((`t1' - `t0') / 1000, 0.1), "%12.1f"))
            if `rc' == 0 {
                mata: _dwrun_say(_dwrun_icon("ok") + " Completed " + st_local("step") + " | Duration: " + st_local("dur") + " seconds", 0, 1)
            }
            else {
                local ok 0
                mata: _dwrun_step_failed()
                local S`i'_msg `"`stepmsg'"'
                if `rc' == 1 | "`on_error'" == "stop" {
                    local S`i'_status "error"
                    local S`i'_dur "`dur'"
                    local stopped_at `"`step'"'
                    local stop_rc `rc'
                    continue, break
                }
            }
            if `ok' & "`kind'" == "indicator" local do_cmp 1
        }

        if `do_cmp' {
            * The output is logged once per node a run; then compared, as
            * the plan says.
            local cur `"`wrk'/`R`i'_output'"'
            local seen 0
            forvalues k = 1/`LK' {
                if `"`LK`k''"' == `"`node'|`cur'"' local seen 1
            }
            capture confirm file `"`cur'"'
            local there = (_rc == 0)
            if !`seen' {
                local ++LK
                local LK`LK' `"`node'|`cur'"'
                if `there' {
                    mata: _dwrun_say_output(st_local("cur"))
                    local ++NO
                    local O`NO'_node `"`node'"'
                    local O`NO'_path `"`cur'"'
                }
                else {
                    mata: _dwrun_alert("dw_run", "OUTPUT MISSING: expected output was not written: " + st_local("cur"), ("Why: the plan lists this output, but there is no file at that path." \ "Fix: check the step that writes it; until the file is there, the run is unverified."))
                    local ++NP
                    local P`NP'_node `"`node'"'
                    local P`NP'_path ""
                    local P`NP'_label `"`cur'"'
                }
            }
            if `there' & `R`i'_hascmp' {
                local rd ""
                if `R`i'_report' local rd `"`reportdir'"'
                capture noisily _dw_run_compare, current(`"`cur'"') output(`"`R`i'_output'"') ///
                    reference(`"`R`i'_ref'"') by(`R`i'_by') valuecols(`R`i'_vcols') numcols(`R`i'_ncols') ///
                    tol(`R`i'_tol') label(`"`R`i'_label'"') indicators(`cmp_inds') icol(`R`i'_icol') ///
                    reportdir(`"`rd'"') unit(`R`i'_unit') base(`R`i'_base') basepat(`"`R`i'_basepat'"') ///
                    group(`R`i'_group') levels(`R`i'_levels') maxlines(`R`i'_maxlines') refresh(`R`i'_refresh') verbose(`v')
                local crc = _rc
                capture quietly cd `"`root'"'
                if `crc' == 1 {
                    local stopped_at `"`R`i'_output'"'
                    local stop_rc 1
                    local S`i'_status "error"
                    continue, break
                }
                if `crc' {
                    * The comparison itself broke: recorded as one that
                    * could not be checked, and the run goes on.
                    local m "COMPARE FAILED for `R`i'_output': the comparison stopped with r(`crc')"
                    mata: _dwrun_alert("dw_run", st_local("m"), ("Why: reproducibility cannot be verified." \ "Fix: read the message above; compare the two files by hand with dw_compare."))
                    local ++NP
                    local P`NP'_node `"`node'"'
                    local P`NP'_path `"`cur'"'
                    local P`NP'_label `"`R`i'_output'"'
                }
                else if "`r(kind)'" == "comparison" {
                    local ++NC
                    local C`NC'_node `"`node'"'
                    local C`NC'_path `"`cur'"'
                    local C`NC'_label `"`r(label)'"'
                    local C`NC'_diff = r(diff)
                }
                else {
                    local ++NP
                    local P`NP'_node `"`node'"'
                    local P`NP'_path `"`cur'"'
                    local P`NP'_label `"`r(label)'"'
                }
            }
            local t1 = clock("`c(current_date)' `c(current_time)'", "DMYhms")
            capture local t1 = now()
            local dur = strtrim(string(round((`t1' - `t0') / 1000, 0.1), "%12.1f"))
        }

        local S`i'_status = cond(`ok', "ok", "error")
        local S`i'_dur "`dur'"
        if !`ok' {
            local own_failed `"`own_failed' `node'"'
            if "`parent'" != "" local child_failed `"`child_failed' `parent'"'
        }
        else if "`kind'" == "finish" local finish_ran `"`finish_ran' `node'"'
    }
    capture macro drop DW_RUN_NODE DW_RUN_SECTOR DW_RUN_DOMAINS DW_RUN_INDICATORS

    *------------------------------------------------------------------
    * A run that stopped at a step (on_error(stop), or Break)
    *------------------------------------------------------------------
    if `"`stopped_at'"' != "" {
        local m "dw_run stopped at `stopped_at': it ends with the step's return code, r(`stop_rc'); the data in memory are as the step left them."
        mata: _dwrun_say(_dwrun_icon("err") + " " + st_local("m"), 1, 1)
        if `"`logfile'"' != "" mata: _dwrun_say(_dwrun_icon("log") + " Log saved to: " + st_local("logfile"), 1, 1)
        local verdict "STOPPED"
        local NV 0
        if `"`run_dir'"' != "" {
            capture noisily mata: _dwrun_records(0)
            if _rc _dw_warn RUN_RECORD_INCOMPLETE, fn(dw_run) ///
                message("The record of this run could not be completed.") ///
                why(`"a file could not be written in the run's folder, `run_dir', or copied to the shared stores. The run itself is not affected."') ///
                fix("check that you can write there; the next run writes its own record.")
        }
        exit `stop_rc'
    }

    *------------------------------------------------------------------
    * The verdict, the record of the run, and what is returned
    *------------------------------------------------------------------
    * The manifests that wait for a commit are said among the notes.
    _dw_manifest waiting
    local more = `"`r(text)'"' != ""
    if `more' {
        local ++NN
        local note`NN' `"`r(text)'"'
    }
    mata: _dwrun_verdict()
    if `more' local --NN
    if `"`run_dir'"' != "" {
        quietly _dw_run_list summary `"`run_dir'"'
        foreach w in fetch input {
            local n_`w' = r(n_`w's)
            forvalues i = 1/`n_`w'' {
                local `w'`i' `"`r(`w'`i')'"'
            }
        }
        foreach w in fetch input {
            local what = cond("`w'" == "fetch", "Files fetched, or read from a frozen copy", "Files read with dw_use")
            if `n_`w'' mata: _dwrun_say(st_local("what") + ": " + st_local("n_`w'"), 0, 1)
            forvalues i = 1/`n_`w'' {
                mata: _dwrun_say("   " + st_local("`w'`i'"), 0, 1)
            }
        }
    }
    if `"`logfile'"' != "" mata: _dwrun_say(_dwrun_icon("log") + " Log saved to: " + st_local("logfile"), 1, 1)
    if `"`run_dir'"' != "" {
        capture noisily mata: _dwrun_records(1)
        if _rc _dw_warn RUN_RECORD_INCOMPLETE, fn(dw_run) ///
            message("The record of this run could not be completed.") ///
            why(`"a file could not be written in the run's folder, `run_dir', or copied to the shared stores. The run itself is not affected."') ///
            fix("check that you can write there; the next run writes its own record.")
    }

    local n_ok 0
    local n_error 0
    local n_skipped 0
    forvalues i = `N'(-1)1 {
        local n_`S`i'_status' = `n_`S`i'_status'' + 1
        return local step`i'_message `"`S`i'_msg'"'
        return local step`i'_duration "`S`i'_dur'"
        return local step`i'_status "`S`i'_status'"
        return local step`i'_output `"`R`i'_output'"'
        return local step`i'_indicators `"`R`i'_inds'"'
        return local step`i'_kind "`R`i'_kind'"
        return local step`i'_node `"`R`i'_node'"'
        return local step`i' `"`R`i'_step'"'
    }
    forvalues j = `NV'(-1)1 {
        return local node`j'_reason `"`V`j'_reason'"'
        return scalar node`j'_comparisons = `V`j'_comparisons'
        return scalar node`j'_outputs = `V`j'_outputs'
        return local node`j'_verdict "`V`j'_verdict'"
        return local node`j' `"`V`j'_node'"'
    }
    forvalues j = `NN'(-1)1 {
        return local note`j' `"`note`j''"'
    }
    return scalar n_notes = `NN'
    return scalar n_problems = `NP'
    return scalar n_differing = `n_differing'
    return scalar n_comparisons = `NC'
    return scalar n_outputs = `NO'
    return scalar n_nodes = `NV'
    return scalar n_skipped = `n_skipped'
    return scalar n_error = `n_error'
    return scalar n_ok = `n_ok'
    return scalar n_steps = `N'
    return local run_dir `"`run_dir'"'
    return local log_file `"`logfile'"'
    return local plan `"`planfile'"'
    return local call `"`calltxt'"'
    return local action "export"
    return local verdict "`verdict'"
end

* Keep the rows whose <varname>, read as text, is one of the codes.
cap program drop _dw_run_keepcodes
program define _dw_run_keepcodes
    version 16
    syntax varname, codes(string)
    tempvar k
    quietly gen byte `k' = 0
    capture confirm string variable `varlist'
    local isstr = (_rc == 0)
    foreach c of local codes {
        if `isstr' quietly replace `k' = 1 if `varlist' == `"`c'"'
        else quietly replace `k' = 1 if strtrim(strofreal(`varlist', "%18.0g")) == `"`c'"'
    }
    quietly keep if `k'
end

* Compare one output with its reference, as the plan says; never stops for
* a comparison that cannot be made, which is said and returned as a problem.
*   r(kind): comparison | problem      r(diff): 1 when the output differs
*   r(label)                           r(report): the report's file
cap program drop _dw_run_compare
program define _dw_run_compare, rclass
    version 16
    syntax , CURrent(string) OUTput(string) REFerence(string) BY(string) ///
        [ VALuecols(string) NUMcols(string) TOL(string) LABel(string) INDicators(string) ICol(string) ///
          REPortdir(string) UNIT(string) BASE(string) BASEPat(string) GROUP(string) ///
          LEVels(string) MAXLines(string) REFResh(string) Verbose(integer 1) ]

    * The output's file name, for the messages: not `base', which holds the
    * plan's base_units for dw_compare (review of #579).
    mata: st_local("fname", _dwrun_basename(st_local("current")))
    if `"`label'"' == "" local label `"`fname'"'
    if "`tol'" == "" local tol "1e-05"
    if "`icol'" == "" local icol "INDICATOR"
    return local label `"`label'"'
    return local kind "problem"
    return scalar diff = 0

    * Where the reference is.
    mata: st_local("isabs", strofreal(_dwrun_isabs(st_local("reference"))))
    if `isabs' local ref `"`reference'"'
    else if `"$teamsWrkDataCanonical"' == "" {
        mata: _dwrun_alert("dw_run", "COMPARE SKIPPED for " + st_local("fname") + ": the canonical working-data root is not set", ("output: " + st_local("current") \ "Why: teamsWrkDataCanonical, which the project profile sets, is where the reference is." \ "Fix: run the project profile, or give the reference as an absolute path in the plan."))
        exit
    }
    else if `"`reference'"' == "canonical" local ref `"$teamsWrkDataCanonical/`output'"'
    else local ref `"$teamsWrkDataCanonical/`reference'"'

    mata: st_local("same", strofreal(_dwrun_norm(st_local("current")) == _dwrun_norm(st_local("ref"))))
    if `same' {
        mata: _dwrun_alert("dw_run", "COMPARE SKIPPED for " + st_local("fname") + ": the output is its own reference", ("output: " + st_local("current") \ "Why: the run wrote the reference itself (in producer mode the output is the deposit), so a comparison would find no change whatever the data." \ "Fix: check a rerun in reviewer mode, which writes to the sandbox and compares with the deposit."))
        exit
    }
    capture confirm file `"`ref'"'
    if _rc {
        mata: _dwrun_alert("dw_run", "COMPARE SKIPPED for " + st_local("label") + ": canonical reference not found", ("reference: " + st_local("ref") \ "Why: reproducibility cannot be verified without the deposit." \ "Fix: confirm the canonical path and the vintage."))
        exit
    }

    * The two files as .dta, which is what dw_compare reads: a .dta file is
    * compared where it is; any other format, and any comparison of some
    * indicators only, goes through memory (and comes back out of it).
    local filt = (`"`indicators'"' != "")
    local cur_dta `"`current'"'
    local ref_dta `"`ref'"'
    local need_cur = `filt' | `"`basepat'"' != "" | lower(substr(`"`current'"', -4, .)) != ".dta"
    local need_ref = `filt' | `"`basepat'"' != "" | lower(substr(`"`ref'"', -4, .)) != ".dta"
    local fail ""
    local faillines ""
    local scope_txt ""
    local n_refcodes 0
    local n_in 0
    tempfile t_cur t_ref
    if `need_cur' | `need_ref' {
        local mode0 `"$dw_mode"'
        preserve
        capture noisily {
            foreach side in cur ref {
                if !`need_`side'' continue
                local path = cond("`side'" == "cur", `"`current'"', `"`ref'"')
                * Read where it is: with no mode, dw_use does not look for
                * the file in the deposit.
                global dw_mode ""
                global CSO_UNLISTED 1
                quietly dw_use, filename(`"`path'"') verify_z(off)
                global dw_mode `"`mode0'"'
                if lower(substr(`"`path'"', -4, .)) != ".dta" capture quietly destring, replace
                if `filt' {
                    capture confirm variable `icol'
                    if _rc {
                        if "`fail'" == "" local fail "the `=cond("`side'" == "cur", "output", "reference")' has no column `icol'"
                        continue
                    }
                    if "`side'" == "ref" {
                        capture quietly levelsof `icol', local(refcodes) clean
                        local n_refcodes : word count `refcodes'
                        local n_in : word count `: list indicators & refcodes'
                    }
                    _dw_run_keepcodes `icol', codes(`indicators')
                }
                if `"`basepat'"' != "" & "`unit'" != "" {
                    capture confirm variable `unit'
                    if _rc == 0 {
                        tempvar u
                        capture confirm string variable `unit'
                        if _rc == 0 quietly gen `u' = strtrim(`unit')
                        else quietly gen `u' = strtrim(strofreal(`unit', "%18.0g"))
                        capture quietly levelsof `u' if ustrregexm(`u', `"`basepat'"'), local(b_`side') clean
                        drop `u'
                    }
                }
                local n_`side' = _N
                quietly save `"`t_`side''.dta"', replace
                local `side'_dta `"`t_`side''.dta"'
            }
        }
        local rc = _rc
        global dw_mode `"`mode0'"'
        restore
        if `rc' == 1 exit 1
        if `rc' & "`fail'" == "" local fail "a file could not be read, r(`rc')"
        if "`fail'" == "" & `filt' {
            if `n_cur' == 0 & `n_ref' == 0 {
                local fail "none of the indicators is in either file"
                local faillines "indicators (`icol'): `indicators'"
            }
            local n_codes : word count `indicators'
            local n_out = `n_refcodes' - `n_in'
            local scope_txt "scope: `n_in' of the `n_refcodes' indicators in the reference (`icol')"
            if `n_out' > 0 local scope_txt "`scope_txt'; the other `n_out' `=cond(`n_out' == 1, "was", "were")' not compared"
            if `n_codes' > `n_in' local scope_txt "`scope_txt'; `=`n_codes' - `n_in'' more not in the reference"
        }
        if `"`basepat'"' != "" local base : list b_cur | b_ref
    }
    if "`fail'" != "" {
        mata: _dwrun_alert("dw_run", "COMPARE FAILED for " + st_local("label") + ": " + st_local("fail"), (st_local("faillines") != "" ? ("reference: " + st_local("ref") \ st_local("faillines")) : ("reference: " + st_local("ref"))) \ "Why: reproducibility cannot be verified; a key or schema mismatch, or a file that cannot be read, is the usual cause." \ "Fix: check that both files can be read and hold the by columns, and the codes and indicator_col of the plan.")
        capture erase `"`t_cur'.dta"'
        capture erase `"`t_ref'.dta"'
        exit
    }

    * A value column that one of the two files lacks is left out and the
    * rest compared, as R's dw_compare does (#581). With none left, the
    * columns given go to dw_compare, which refuses them (R compares the
    * keys alone): see Differences from R in the help.
    if `"`valuecols'`numcols'"' != "" {
        quietly describe using `"`cur_dta'"', varlist
        local v_cur `"`r(varlist)'"'
        quietly describe using `"`ref_dta'"', varlist
        local v_ref `"`r(varlist)'"'
        local v_both : list v_cur & v_ref
        local v_keep : list valuecols & v_both
        if `"`v_keep'"' != "" local valuecols `"`v_keep'"'
        local numcols : list numcols & v_both
    }
    local opts `"current(`"`cur_dta'"') reference(`"`ref_dta'"') idvars(`by') tol(`tol') label(`"`label'"') diagnose"'
    * value_cols are the columns compared (none given: every column the two
    * files share, as in R); numeric_value_cols are those whose drift the
    * profile measures. They do not narrow the comparison.
    if `"`valuecols'"' != "" local opts `"`opts' valuevars(`valuecols')"'
    if `"`numcols'"' != "" local opts `"`opts' numericvars(`numcols')"'
    local report_file ""
    local kept 0
    if `"`reportdir'"' != "" {
        mata: st_local("sub", _dwrun_dirname(st_local("output")))
        local rdir `"`reportdir'"'
        if `"`sub'"' != "." & `"`sub'"' != "" local rdir `"`reportdir'/`sub'"'
        mata: (void) _dwrun_mkdirs(st_local("rdir"))
        local report_file `"`rdir'/`label'_compare.md"'
        * The record of the deposit names the producer: the reference compared
        * may be a copy, read into a .dta.
        local opts `"`opts' report(`"`report_file'"') refsource(`"`ref'"')"'
        if "`refresh'" == "false" {
            local opts `"`opts' norefresh"'
            mata: st_local("kept", strofreal(fileexists(st_local("report_file"))))
        }
        if "`unit'" != "" local opts `"`opts' unitvar(`unit')"'
        if `"`base'"' != "" local opts `"`opts' baseunits(`base')"'
        if "`group'" != "" local opts `"`opts' groupvar(`group')"'
        if `"`levels'"' != "" local opts `"`opts' levelnames(`levels')"'
        if "`maxlines'" != "" local opts `"`opts' maxlines(`maxlines')"'
    }
    * The comparison, with what it prints kept, so that a refusal's first
    * line can go into the run log.
    tempfile cmplog
    capture log close __dw_run_cmp
    capture quietly log using `"`cmplog'"', text replace name(__dw_run_cmp)
    if `verbose' capture noisily dw_compare, `opts'
    else capture dw_compare, `opts'
    local rc = _rc
    foreach s in n_added n_removed n_changed_rows n_ref n_cur diag_nlines {
        local `s' = r(`s')
    }
    forvalues k = 1/50 {
        local diag`k' `"`r(diag_line`k')'"'
    }
    capture quietly log close __dw_run_cmp
    capture erase `"`t_cur'.dta"'
    capture erase `"`t_ref'.dta"'
    if `rc' == 1 exit 1
    if `rc' {
        mata: st_local("emsg", _dwrun_tail_msg(st_local("cmplog"), strtoreal(st_local("rc"))))
        mata: _dwrun_alert("dw_run", "COMPARE FAILED for " + st_local("label") + ": dw_compare stopped", ("reference: " + st_local("ref") \ "error: " + st_local("emsg") \ "Why: reproducibility cannot be verified; a key or schema mismatch, or a file that cannot be read, is the usual cause." \ "Fix: read the error; check that both files can be read and hold the by columns."))
        exit
    }

    local n_diff = `n_added' + `n_removed' + `n_changed_rows'
    local report_txt `"report: `report_file'`=cond(`kept', " (of an earlier run, kept: refresh is false)", "")'"'
    return local kind "comparison"
    return scalar diff = (`n_diff' > 0)
    return local report `"`report_file'"'
    if `verbose' {
        mata: _dwrun_say("[cso_toolkit.dw_run] Compared " + st_local("label") + " against: " + st_local("ref"), 0, 1)
        if "`scope_txt'" != "" mata: _dwrun_say("  " + st_local("scope_txt"), 0, 1)
        local m `"  dw_compare code: dw_compare, current("`current'") reference("`ref'") idvars(`by')`=cond(`"`valuecols'"' != "", " valuevars(`valuecols')", "")'`=cond(`"`numcols'"' != "", " numericvars(`numcols')", "")' tol(`tol')`=cond(`filt', " -- on the rows of `indicators' (`icol')", "")'"'
        mata: _dwrun_say(st_local("m"), 0, 1)
        local m "  result: added=`n_added' removed=`n_removed' changed=`n_changed_rows' (reference=`n_ref' rows, current=`n_cur' rows)"
        mata: _dwrun_say(st_local("m"), 0, 1)
        if `"`report_file'"' != "" mata: _dwrun_say("  " + st_local("report_txt"), 0, 1)
    }
    if `n_diff' > 0 {
        mata: st_local("refshort", _dwrun_basename(st_local("ref")))
        local l1 "`n_added' added / `n_removed' removed / `n_changed_rows' changed   (reference = `n_ref' rows, current = `n_cur' rows, tol = `tol')"
        local fixl "Fix: investigate before relying on this output; take the differences to the sector lead."
        if `"`report_file'"' != "" & !`kept' local fixl "Fix: read the report, which lists the units that differ; take the differences to the sector lead."
        mata: _dwrun_alert("dw_run", "REPRODUCIBILITY ALERT: " + st_local("label") + " DIFFERS from the canonical reference", _dwrun_nonempty(st_local("l1") \ st_local("scope_txt") \ "reference: " + st_local("refshort") \ (st_local("report_file") != "" ? st_local("report_txt") : "") \ "Why: the code or the input vintage may have moved since the deposit." \ st_local("fixl")))
        if `verbose' & "`diag_nlines'" != "." & "`diag_nlines'" != "" {
            mata: _dwrun_say("  --- diff profile (where the differences are) ---", 0, 1)
            forvalues k = 1/`=min(`diag_nlines', 50)' {
                mata: _dwrun_say("  " + st_local("diag" + st_local("k")), 0, 1)
            }
        }
    }
    else if `verbose' {
        mata: _dwrun_say("  reproducibility: " + st_local("label") + " is IDENTICAL to the reference (no differences at tol=" + st_local("tol") + ")", 0, 1)
    }
end

* ============================================================================
* Mata: the lines, the plan (a YAML reader, the rules), the selection, the
* steps, the verdict and the record of a run
* ============================================================================

version 16
mata:
mata set matastrict off

// ---------------------------------------------------------------- small tools

// Text as SMCL shows it, character for character.
string scalar _dwrun_esc(string scalar s)
{
    string scalar t
    t = subinstr(s, "{", char(1))
    t = subinstr(t, "}", "{c )-}")
    return(subinstr(t, char(1), "{c -(}"))
}

string scalar _dwrun_icon(string scalar k)
{
    if (k == "start") return(uchar(128640))
    if (k == "run")   return(uchar(9654) + uchar(65039))
    if (k == "ok")    return(uchar(9989))
    if (k == "err")   return(uchar(10060))
    if (k == "warn")  return(uchar(9888) + uchar(65039))
    if (k == "clean") return(uchar(127919))
    if (k == "info")  return(uchar(8505) + uchar(65039))
    if (k == "log")   return(uchar(128196))
    return("")
}

// The indices where a column is true; none: a 0 x 1 vector.
real colvector _dwrun_si(real colvector mask)
{
    real colvector j
    if (rows(mask) == 0) return(J(0, 1, .))
    j = selectindex(mask)
    if (length(j) == 0) return(J(0, 1, .))
    return(j)
}

string scalar _dwrun_join(string colvector x, string scalar sep)
{
    real scalar i
    string scalar s
    s = ""
    for (i = 1; i <= rows(x); i++) s = s + (i > 1 ? sep : "") + x[i]
    return(s)
}

string colvector _dwrun_words(string scalar s)
{
    return(tokens(s)')
}

string colvector _dwrun_uniq(string colvector x)
{
    real scalar i
    string colvector out
    out = J(0, 1, "")
    for (i = 1; i <= rows(x); i++) if (!anyof(out, x[i])) out = out \ x[i]
    return(out)
}

string colvector _dwrun_nonempty(string colvector x)
{
    if (rows(x) == 0) return(x)
    return(select(x, x :!= ""))
}

// "a", "b"
string scalar _dwrun_q(string colvector x)
{
    if (rows(x) == 0) return("")
    return(_dwrun_join(char(34) :+ x :+ char(34), ", "))
}

real scalar _dwrun_isabs(string scalar p)
{
    return(ustrregexm(p, "^([A-Za-z]:|/|\\|~)") > 0)
}

// A path that goes up a folder (a .. segment): an output that does is
// written outside the working-data root, and its first folder names the
// records folder and the store's copy of the manifest (#581).
real scalar _dwrun_goes_up(string scalar p)
{
    return(ustrregexm(subinstr(p, char(92), "/"), "(^|/)[.][.](/|$)") > 0)
}

// One folder's name: not . or .., and without a slash or a backslash. A
// sector's name names its folder of records, and a label names a report
// file (#581).
real scalar _dwrun_one_name(string scalar x)
{
    if (x == "" | x == "." | x == "..") return(0)
    return(!strpos(x, "/") & !strpos(x, char(92)))
}

string scalar _dwrun_slash(string scalar p)
{
    string scalar s
    s = subinstr(p, char(92), "/")
    while (strlen(s) > 1 & substr(s, strlen(s), 1) == "/" & !ustrregexm(s, "^[A-Za-z]:/$")) s = substr(s, 1, strlen(s) - 1)
    return(s)
}

// A path without its . and .. parts, and without doubled slashes: a/b/../c
// is a/c. The path is not looked up, so a link is not followed.
string scalar _dwrun_dots(string scalar p)
{
    string scalar s, head, t
    string rowvector out
    real scalar i
    s = _dwrun_slash(p)
    head = ""
    if (ustrregexm(s, "^[A-Za-z]:/")) {
        head = substr(s, 1, 3)
        s = substr(s, 4, .)
    }
    else if (substr(s, 1, 2) == "//") {
        head = "//"
        s = substr(s, 3, .)
    }
    else if (substr(s, 1, 1) == "/") {
        head = "/"
        s = substr(s, 2, .)
    }
    out = J(1, 0, "")
    while (1) {
        i = strpos(s, "/")
        t = (i ? substr(s, 1, i - 1) : s)
        if (t == "..") {
            if (cols(out) > 0) {
                if (out[cols(out)] != "..") out = (cols(out) > 1 ? out[|1 \ cols(out) - 1|] : J(1, 0, ""))
                else out = out, t
            }
            else if (head == "") out = out, t
        }
        else if (t != "." & t != "") out = out, t
        if (!i) break
        s = substr(s, i + 1, .)
    }
    s = head
    for (i = 1; i <= cols(out); i++) s = s + (i > 1 ? "/" : "") + out[i]
    return(s == "" ? "." : s)
}

// A path for comparison: slashes, no . or .. parts, lower case on Windows.
string scalar _dwrun_norm(string scalar p)
{
    string scalar s
    s = _dwrun_dots(p)
    if (st_global("c(os)") == "Windows") s = strlower(s)
    return(s)
}

string scalar _dwrun_dirname(string scalar p)
{
    string scalar s
    real scalar i
    s = subinstr(p, char(92), "/")
    i = strrpos(s, "/")
    if (i == 0) return(".")
    if (i == 1) return("/")
    return(substr(s, 1, i - 1))
}

string scalar _dwrun_basename(string scalar p)
{
    string scalar s
    s = subinstr(p, char(92), "/")
    return(substr(s, strrpos(s, "/") + 1, .))
}

string scalar _dwrun_safe(string scalar s)
{
    string scalar t
    t = ustrregexra(s, "[^A-Za-z0-9._-]+", "-")
    t = ustrregexra(t, "^-+|-+$", "")
    return(t == "" ? "unknown" : t)
}

// A folder and every missing parent; 1 when it is there at the end.
real scalar _dwrun_mkdirs(string scalar path)
{
    string scalar p, parent
    p = _dwrun_slash(path)
    if (p == "" | direxists(p)) return(1)
    parent = _dwrun_dirname(p)
    if (parent != p & parent != "." & !direxists(parent)) (void) _dwrun_mkdirs(parent)
    (void) _mkdir(p, 1)
    return(direxists(p))
}

// An empty file at that path. Mode "w" opens only a file that is not there
// yet, so a log of an earlier run is removed first.
void _dwrun_truncate(string scalar file)
{
    real scalar fh
    if (fileexists(file)) (void) _unlink(file)
    fh = _fopen(file, "w")
    if (fh >= 0) fclose(fh)
}

string scalar _dwrun_g(string scalar name)
{
    return(strtrim(st_global(name)))
}

// A run line: its time, the console, the run log.
void _dwrun_say(string scalar msg, real scalar always, real scalar console)
{
    string scalar line, log
    real scalar fh
    line = "[" + strofreal(clock(st_global("c(current_date)") + " " + st_global("c(current_time)"), "DMYhms"), "%tcCCYY-NN-DD_HH:MM:SS") + "] " + msg
    log = st_global("DW_RUN_LOG")
    if (log != "") {
        fh = _fopen(log, "a")
        if (fh >= 0) {
            fput(fh, line)
            fclose(fh)
        }
    }
    if (console & (always | st_global("DW_RUN_QUIET") != "1")) {
        printf("{txt}%s\n", _dwrun_esc(line))
        displayflush()
    }
}

// A box of ! rows.
void _dwrun_alert(string scalar fn, string scalar title, string colvector lines)
{
    real scalar i
    string scalar bar
    bar = 74 * "!"
    _dwrun_say(bar, 0, 1)
    _dwrun_say("!!! [cso_toolkit." + fn + "] " + title, 0, 1)
    for (i = 1; i <= rows(lines); i++) _dwrun_say("!!!   " + lines[i], 0, 1)
    _dwrun_say(bar, 0, 1)
}

// Stop in the toolkit's envelope: what, the detail lines, Why, Fix.
void _dwrun_stop(string scalar what, string colvector lines, string scalar why, string scalar fix, real scalar rc)
{
    real scalar i
    printf("{err}{p 0 4 2}[cso_toolkit.dw_run] %s{p_end}\n", _dwrun_esc(what))
    for (i = 1; i <= rows(lines); i++) printf("{err}{p 4 8 2}%s{p_end}\n", _dwrun_esc(lines[i]))
    printf("{err}{p 2 6 2}Why: %s{p_end}\n", _dwrun_esc(why))
    printf("{err}{p 2 6 2}Fix: %s{p_end}\n", _dwrun_esc(fix))
    exit(rc)
}

// A local macro as a quoted argument, its text not expanded again.
string scalar _dwrun_mac(string scalar name)
{
    return(char(96) + char(34) + char(96) + "macval(" + name + ")" + char(39) + char(34) + char(39))
}

// A warning with a code. In macros, and macval(): a text can hold a quote.
void _dwrun_warn(string scalar code, string scalar what, string scalar why, string scalar fix)
{
    st_local("w_what", what)
    st_local("w_why", why)
    st_local("w_fix", fix)
    stata("_dw_warn " + code + ", fn(dw_run) message(" + _dwrun_mac("w_what") + ") why(" + _dwrun_mac("w_why") +
        ") fix(" + _dwrun_mac("w_fix") + ")")
}

// The call as text: dw_run, sector(a b) action(plan)
string scalar _dwrun_calltxt(string colvector sector, string colvector domain, string colvector indicator, string scalar action)
{
    string colvector a
    a = J(0, 1, "")
    if (rows(sector)) a = a \ ("sector(" + _dwrun_join(sector, " ") + ")")
    if (rows(domain)) a = a \ ("domain(" + _dwrun_join(domain, " ") + ")")
    if (rows(indicator)) a = a \ ("indicator(" + _dwrun_join(indicator, " ") + ")")
    if (action != "export") a = a \ ("action(" + action + ")")
    if (rows(a) == 0) return("dw_run")
    return("dw_run, " + _dwrun_join(a, " "))
}

// ---------------------------------------------------------------- YAML

// The plan's subset of YAML, as a flat table of nodes: block maps and
// lists, flow lists and maps, quoted and plain scalars, comments. Every
// scalar is kept as text (012 stays 012, yes stays yes); ~ and null are
// null. Not read, and said so: tabs in the indentation, block scalars
// (| and >), anchors, aliases and tags.
struct dwrun_y {
    string colvector type, val, key
    real colvector parent, line
    string scalar err
}

struct dwrun_p {
    real colvector ind, no
    string colvector txt
    real scalar pos, n
}

real scalar _dwrun_y_add(struct dwrun_y scalar y, string scalar type, string scalar val, string scalar key, real scalar parent, real scalar line)
{
    y.type = y.type \ type
    y.val = y.val \ val
    y.key = y.key \ key
    y.parent = y.parent \ parent
    y.line = y.line \ line
    return(rows(y.type))
}

real colvector _dwrun_kids(struct dwrun_y scalar y, real scalar i)
{
    if (rows(y.parent) == 0) return(J(0, 1, .))
    return(_dwrun_si(y.parent :== i))
}

real scalar _dwrun_get(struct dwrun_y scalar y, real scalar i, string scalar k)
{
    real colvector j
    if (rows(y.parent) == 0) return(0)
    j = _dwrun_si((y.parent :== i) :& (y.key :== k))
    if (rows(j) == 0) return(0)
    return(j[1])
}

// The key is there, with a value.
real scalar _dwrun_has(struct dwrun_y scalar y, real scalar i, string scalar k)
{
    real scalar j
    j = _dwrun_get(y, i, k)
    if (j == 0) return(0)
    return(y.type[j] != "null")
}

// Text without its blanks (spaces and tabs) at the right, or at both ends.
string scalar _dwrun_y_rtrim(string scalar s)
{
    real scalar n
    string scalar c
    n = strlen(s)
    while (n > 0) {
        c = substr(s, n, 1)
        if (c != " " & c != char(9)) break
        n--
    }
    return(substr(s, 1, n))
}

string scalar _dwrun_y_trim(string scalar s)
{
    string scalar t, c
    t = _dwrun_y_rtrim(s)
    while (t != "") {
        c = substr(t, 1, 1)
        if (c != " " & c != char(9)) break
        t = substr(t, 2, .)
    }
    return(t)
}

// A line without its comment. A quote opens only where a value can start:
// at the start of the line, after the dash of a list item, after "key: ",
// and inside a flow list or map after [ { , or a colon. Anywhere else a
// quote is a character of a plain value (rock 'n roll # a comment).
string scalar _dwrun_y_clean(string scalar s)
{
    real scalar i, n, depth, gap, lead, start
    string scalar c, q, prev, last
    q = ""
    prev = " "
    last = ""
    depth = 0
    gap = 1
    lead = 1
    n = strlen(s)
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (q == "") {
            if (c == "#" & (prev == " " | prev == char(9))) return(_dwrun_y_rtrim(substr(s, 1, i - 1)))
            if (c == " " | c == char(9)) gap = 1
            else {
                start = (last == "") | (gap & (last == ":" | (lead & last == "-"))) | (depth > 0 & (last == "[" | last == "{" | last == "," | last == ":"))
                if ((c == char(34) | c == "'") & start) q = c
                else if ((c == "[" | c == "{") & (start | depth > 0)) depth++
                else if ((c == "]" | c == "}") & depth > 0) depth--
                if (!(c == "-" & lead & (last == "" | gap))) lead = 0
                last = c
                gap = 0
            }
        }
        else if (q == char(34) & c == char(92)) {
            i++
            c = "x"
        }
        else if (c == q) {
            if (q == "'" & substr(s, i + 1, 1) == "'") i++
            else {
                q = ""
                last = c
                gap = 0
                lead = 0
            }
        }
        prev = c
    }
    return(_dwrun_y_rtrim(s))
}

// How many flow brackets are still open at the end of the text.
real scalar _dwrun_y_open(string scalar s)
{
    real scalar i, n, depth
    string scalar c, q, last
    q = ""
    last = ""
    depth = 0
    n = strlen(s)
    for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (q == "") {
            if (c == " " | c == char(9)) continue
            if ((c == char(34) | c == "'") & (last == "" | last == "[" | last == "{" | last == "," | last == ":")) q = c
            else if (c == "[" | c == "{") depth++
            else if (c == "]" | c == "}") depth--
            last = c
        }
        else if (q == char(34) & c == char(92)) i++
        else if (c == q) {
            if (q == "'" & substr(s, i + 1, 1) == "'") i++
            else {
                q = ""
                last = c
            }
        }
    }
    return(depth)
}

// A quoted scalar that starts at i; i is left after its closing quote.
// ok is 1 when it was read, 0 when the quote is not closed and -1 when
// double quotes hold an escape that is not read here.
string scalar _dwrun_y_quoted(string scalar t, real scalar i, real scalar ok)
{
    string scalar q, c, out, h
    real scalar n
    q = substr(t, i, 1)
    n = strlen(t)
    out = ""
    ok = 0
    i++
    while (i <= n) {
        c = substr(t, i, 1)
        if (q == "'") {
            if (c == "'") {
                if (substr(t, i + 1, 1) == "'") {
                    out = out + "'"
                    i = i + 2
                    continue
                }
                i++
                ok = 1
                return(out)
            }
        }
        else {
            if (c == char(92)) {
                c = substr(t, i + 1, 1)
                if (c == "n") out = out + char(10)
                else if (c == "t") out = out + char(9)
                else if (c == "r") out = out + char(13)
                else if (c == char(92) | c == char(34) | c == "/" | c == " ") out = out + c
                else if (c == "x" | c == "u") {
                    h = strlower(substr(t, i + 2, (c == "x" ? 2 : 4)))
                    if (!ustrregexm(h, (c == "x" ? "^[0-9a-f]{2}$" : "^[0-9a-f]{4}$"))) {
                        ok = -1
                        return(out)
                    }
                    out = out + uchar(frombase(16, h))
                    i = i + strlen(h)
                }
                else {
                    ok = -1
                    return(out)
                }
                i = i + 2
                continue
            }
            if (c == char(34)) {
                i++
                ok = 1
                return(out)
            }
        }
        out = out + c
        i++
    }
    return(out)
}

// What to say of a quoted value that was not read.
string scalar _dwrun_y_qerr(real scalar line, real scalar ok)
{
    if (ok == -1) return(sprintf("line %g: an escape in double quotes that the Stata dw_run does not read; write a path with backslashes in single quotes", line))
    return(sprintf("line %g: a quote is not closed", line))
}

real scalar _dwrun_y_isdash(string scalar t)
{
    return(t == "-" | substr(t, 1, 2) == "- ")
}

// "key: rest" split; 0 when the text is not a map entry.
real scalar _dwrun_y_key(string scalar t, string scalar k, string scalar rest)
{
    real scalar i, n, ok
    string scalar c
    c = substr(t, 1, 1)
    if (c == "[" | c == "{") return(0)
    n = strlen(t)
    if (c == char(34) | c == "'") {
        i = 1
        k = _dwrun_y_quoted(t, i, ok)
        if (ok != 1) return(0)
        while (substr(t, i, 1) == " ") i++
        if (substr(t, i, 1) != ":") return(0)
        if (i < n & substr(t, i + 1, 1) != " " & substr(t, i + 1, 1) != char(9)) return(0)
        rest = _dwrun_y_trim(substr(t, i + 1, .))
        return(1)
    }
    for (i = 1; i <= n; i++) {
        if (substr(t, i, 1) == ":") {
            if (i == n | substr(t, i + 1, 1) == " " | substr(t, i + 1, 1) == char(9)) {
                k = _dwrun_y_trim(substr(t, 1, i - 1))
                rest = _dwrun_y_trim(substr(t, i + 1, .))
                return(k != "")
            }
        }
    }
    return(0)
}

void _dwrun_y_plain(struct dwrun_y scalar y, string scalar text, real scalar parent, string scalar key, real scalar line)
{
    string scalar t
    t = _dwrun_y_trim(text)
    if (strpos(t, ": ") | strpos(t, ":" + char(9)) | (strlen(t) > 1 & substr(t, strlen(t), 1) == ":")) {
        y.err = sprintf("line %g: a colon ends a value, or is followed by a space inside it; put the value in quotes", line)
        return
    }
    if (t == "" | t == "~" | t == "null" | t == "Null" | t == "NULL") (void) _dwrun_y_add(y, "null", "", key, parent, line)
    else (void) _dwrun_y_add(y, "str", t, key, parent, line)
}

real scalar _dwrun_y_dup(struct dwrun_y scalar y, real scalar id, string scalar k)
{
    if (_dwrun_get(y, id, k) == 0) return(0)
    y.err = "DUP:" + k
    return(1)
}

// A flow value that starts at i: [a, b], {k: v}, a quoted or a plain scalar.
void _dwrun_y_flow(struct dwrun_y scalar y, string scalar t, real scalar i, real scalar parent, string scalar key, real scalar line)
{
    string scalar c, k, s
    real scalar id, n, ok, j
    n = strlen(t)
    while (substr(t, i, 1) == " ") i++
    c = substr(t, i, 1)
    if (c == "[") {
        id = _dwrun_y_add(y, "seq", "", key, parent, line)
        i++
        while (1) {
            while (substr(t, i, 1) == " ") i++
            if (i > n) {
                y.err = sprintf("line %g: a flow list is not closed", line)
                return
            }
            if (substr(t, i, 1) == "]") {
                i++
                return
            }
            // [a, , b]: an empty item, which R's reader refuses (#581).
            if (substr(t, i, 1) == ",") {
                y.err = sprintf("line %g: an empty item in a flow list", line)
                return
            }
            _dwrun_y_flow(y, t, i, id, "", line)
            if (y.err != "") return
            while (substr(t, i, 1) == " ") i++
            c = substr(t, i, 1)
            if (c == ",") i++
            else if (c != "]") {
                y.err = sprintf("line %g: a comma or ] is missing in a flow list", line)
                return
            }
        }
    }
    if (c == "{") {
        id = _dwrun_y_add(y, "map", "", key, parent, line)
        i++
        while (1) {
            while (substr(t, i, 1) == " ") i++
            if (i > n) {
                y.err = sprintf("line %g: a flow map is not closed", line)
                return
            }
            c = substr(t, i, 1)
            if (c == "}") {
                i++
                return
            }
            if (c == char(34) | c == "'") {
                k = _dwrun_y_quoted(t, i, ok)
                if (ok != 1) {
                    y.err = _dwrun_y_qerr(line, ok)
                    return
                }
            }
            else {
                j = i
                while (j <= n) {
                    c = substr(t, j, 1)
                    if (c == "," | c == "}") break
                    if (c == ":") {
                        c = substr(t, j + 1, 1)
                        if (c == " " | c == char(9) | c == "," | c == "}" | c == "") break
                    }
                    j++
                }
                k = _dwrun_y_trim(substr(t, i, j - i))
                i = j
            }
            if (k == "") {
                y.err = sprintf("line %g: a key is missing in a flow map", line)
                return
            }
            if (_dwrun_y_dup(y, id, k)) return
            while (substr(t, i, 1) == " ") i++
            if (substr(t, i, 1) == ":") {
                i++
                while (substr(t, i, 1) == " ") i++
                c = substr(t, i, 1)
                if (c == "," | c == "}" | c == "") (void) _dwrun_y_add(y, "null", "", k, id, line)
                else {
                    _dwrun_y_flow(y, t, i, id, k, line)
                    if (y.err != "") return
                }
            }
            else (void) _dwrun_y_add(y, "null", "", k, id, line)
            while (substr(t, i, 1) == " ") i++
            c = substr(t, i, 1)
            if (c == ",") i++
            else if (c != "}") {
                y.err = sprintf("line %g: a comma or } is missing in a flow map", line)
                return
            }
        }
    }
    if (c == char(34) | c == "'") {
        s = _dwrun_y_quoted(t, i, ok)
        if (ok != 1) {
            y.err = _dwrun_y_qerr(line, ok)
            return
        }
        (void) _dwrun_y_add(y, "str", s, key, parent, line)
        return
    }
    j = i
    while (j <= n) {
        c = substr(t, j, 1)
        if (c == "," | c == "]" | c == "}") break
        j++
    }
    s = substr(t, i, j - i)
    i = j
    c = substr(_dwrun_y_trim(s), 1, 1)
    if (c == "&" | c == "*" | c == "!") {
        y.err = sprintf("line %g: anchors, aliases and tags (&, *, !) are not read by the Stata dw_run", line)
        return
    }
    _dwrun_y_plain(y, s, parent, key, line)
}

// The value of a map entry or of a list item, written on its line.
void _dwrun_y_value(struct dwrun_y scalar y, struct dwrun_p scalar p, string scalar text0, real scalar parent, string scalar key, real scalar line)
{
    string scalar c, text, s
    real scalar i, ok
    text = text0
    c = substr(text, 1, 1)
    if (c == "[" | c == "{") {
        while (_dwrun_y_open(text) > 0) {
            if (p.pos > p.n) {
                y.err = sprintf("line %g: a flow list or map is not closed", line)
                return
            }
            text = text + " " + p.txt[p.pos]
            p.pos = p.pos + 1
        }
        i = 1
        _dwrun_y_flow(y, text, i, parent, key, line)
        if (y.err != "") return
        if (strtrim(substr(text, i, .)) != "") y.err = sprintf("line %g: text after the end of a flow list or map", line)
        return
    }
    if (c == "|" | c == ">") {
        y.err = sprintf("line %g: a block scalar (| or >) is not read by the Stata dw_run; write the value on one line", line)
        return
    }
    if (c == "&" | c == "*" | c == "!") {
        y.err = sprintf("line %g: anchors, aliases and tags (&, *, !) are not read by the Stata dw_run", line)
        return
    }
    if (c == char(34) | c == "'") {
        i = 1
        s = _dwrun_y_quoted(text, i, ok)
        if (ok != 1) {
            y.err = _dwrun_y_qerr(line, ok)
            return
        }
        if (_dwrun_y_trim(substr(text, i, .)) != "") {
            y.err = sprintf("line %g: text follows a quoted value", line)
            return
        }
        (void) _dwrun_y_add(y, "str", s, key, parent, line)
        return
    }
    _dwrun_y_plain(y, text, parent, key, line)
}

real scalar _dwrun_p_ind(struct dwrun_p scalar p)
{
    if (p.pos > p.n) return(-1)
    return(p.ind[p.pos])
}

// The block that starts at p.pos, whose lines are indented by `indent`.
void _dwrun_y_block(struct dwrun_y scalar y, struct dwrun_p scalar p, real scalar indent, real scalar parent, string scalar key)
{
    real scalar id, off, line
    string scalar t, rest, item, k, kk, rr
    t = p.txt[p.pos]
    line = p.no[p.pos]
    if (_dwrun_y_isdash(t)) {
        id = _dwrun_y_add(y, "seq", "", key, parent, line)
        while (_dwrun_p_ind(p) == indent) {
            t = p.txt[p.pos]
            line = p.no[p.pos]
            if (!_dwrun_y_isdash(t)) break
            rest = substr(t, 2, .)
            item = strltrim(rest)
            off = 1 + strlen(rest) - strlen(item)
            if (item == "") {
                p.pos = p.pos + 1
                if (_dwrun_p_ind(p) > indent) _dwrun_y_block(y, p, _dwrun_p_ind(p), id, "")
                else (void) _dwrun_y_add(y, "null", "", "", id, line)
            }
            else if (_dwrun_y_isdash(item) | _dwrun_y_key(item, kk, rr)) {
                p.ind[p.pos] = indent + off
                p.txt[p.pos] = item
                _dwrun_y_block(y, p, indent + off, id, "")
            }
            else {
                p.pos = p.pos + 1
                _dwrun_y_value(y, p, item, id, "", line)
            }
            if (y.err != "") return
        }
        if (_dwrun_p_ind(p) > indent) y.err = sprintf("line %g: the indentation does not match a list item or a key above it", p.no[p.pos])
        return
    }
    id = _dwrun_y_add(y, "map", "", key, parent, line)
    while (_dwrun_p_ind(p) == indent) {
        t = p.txt[p.pos]
        line = p.no[p.pos]
        if (_dwrun_y_isdash(t)) {
            y.err = sprintf("line %g: a list item where a key was expected", line)
            return
        }
        if (!_dwrun_y_key(t, k, rest)) {
            // The first line under a key, and not a key: the key's value,
            // written on the line below it (#581).
            if (key != "" & rows(_dwrun_kids(y, id)) == 0) y.err = sprintf("line %g: the value of %s is on the line below it; the Stata dw_run reads a value written on the line of its key, as %s: value", line, key, key)
            else y.err = sprintf("line %g: expected `key: value`", line)
            return
        }
        if (_dwrun_y_dup(y, id, k)) return
        p.pos = p.pos + 1
        if (rest == "") {
            if (_dwrun_p_ind(p) > indent) _dwrun_y_block(y, p, _dwrun_p_ind(p), id, k)
            else if (_dwrun_p_ind(p) == indent) {
                if (_dwrun_y_isdash(p.txt[p.pos])) _dwrun_y_block(y, p, indent, id, k)
                else (void) _dwrun_y_add(y, "null", "", k, id, line)
            }
            else (void) _dwrun_y_add(y, "null", "", k, id, line)
        }
        else _dwrun_y_value(y, p, rest, id, k, line)
        if (y.err != "") return
    }
    if (_dwrun_p_ind(p) > indent) y.err = sprintf("line %g: the indentation does not match a key above it", p.no[p.pos])
}

struct dwrun_y scalar _dwrun_y_read(string scalar file)
{
    struct dwrun_y scalar y
    struct dwrun_p scalar p
    string colvector L
    string scalar s, t, k, rest
    real scalar i, ind
    y.type = y.val = y.key = J(0, 1, "")
    y.parent = y.line = J(0, 1, .)
    y.err = ""
    p.ind = p.no = J(0, 1, .)
    p.txt = J(0, 1, "")
    p.pos = 1
    L = cat(file)
    for (i = 1; i <= rows(L); i++) {
        s = L[i]
        if (i == 1 & substr(s, 1, 3) == char(239) + char(187) + char(191)) s = substr(s, 4, .)
        s = subinstr(s, char(13), "")
        t = _dwrun_y_clean(s)
        if (strtrim(subinstr(t, char(9), " ")) == "") continue
        ind = strlen(t) - strlen(strltrim(t))
        t = strltrim(t)
        if (substr(t, 1, 1) == char(9)) {
            y.err = sprintf("line %g: a tab in the indentation (indent with spaces)", i)
            return(y)
        }
        if (ind == 0 & (t == "---" | t == "...")) continue
        p.ind = p.ind \ ind
        p.no = p.no \ i
        p.txt = p.txt \ t
    }
    p.n = rows(p.txt)
    if (p.n == 0) return(y)
    if (_dwrun_y_isdash(p.txt[1]) | _dwrun_y_key(p.txt[1], k, rest)) _dwrun_y_block(y, p, p.ind[1], 0, "")
    else {
        p.pos = 2
        _dwrun_y_value(y, p, p.txt[1], 0, "", p.no[1])
    }
    if (y.err == "" & p.pos <= p.n) y.err = sprintf("line %g: the indentation does not match the lines above it", p.no[p.pos])
    return(y)
}

// ---------------------------------------------------------------- the plan

struct dwrun_plan {
    string scalar file, root, code_root, code_dir
    string colvector errs, sectors
    string colvector id, sector, domain
    real colvector selects
    string colvector f_node, f_kind, f_path
    string colvector i_node, i_code, i_script, i_output, i_needs
    real colvector i_cmp
    string colvector c_node, c_output, c_ref, c_by, c_ncols, c_vcols, c_tol, c_label, c_icol
    string colvector c_unit, c_base, c_basepat, c_group, c_levels, c_maxlines, c_refresh
    real colvector c_report
}

// A comparison's settings, from an indicator entry or a compare entry.
struct dwrun_c {
    string scalar output, ref, by, ncols, vcols, tol, label, icol
    string scalar unit, base, basepat, group, levels, maxlines, refresh
    real scalar report
}

void _dwrun_err(struct dwrun_plan scalar p, string scalar where, string scalar msg)
{
    p.errs = p.errs \ (where != "" ? where + ": " + msg : msg)
}

// One value of text, or "" (and a problem, when it must be there).
string scalar _dwrun_str1(struct dwrun_plan scalar p, struct dwrun_y scalar y, real scalar e, string scalar k, string scalar where, real scalar required)
{
    real scalar c
    c = _dwrun_get(y, e, k)
    if (c > 0) {
        if (y.type[c] != "null") {
            if (y.type[c] != "str" | y.val[c] == "") {
                _dwrun_err(p, where, sprintf("`%s` must be one value", k))
                return("")
            }
            return(y.val[c])
        }
    }
    if (required) _dwrun_err(p, where, sprintf("has no `%s`", k))
    return("")
}

// A list of names (one name counts), or none.
string colvector _dwrun_strs(struct dwrun_plan scalar p, struct dwrun_y scalar y, real scalar e, string scalar k, string scalar where)
{
    real scalar c, i, ok
    real colvector kk
    string colvector v
    c = _dwrun_get(y, e, k)
    if (c == 0) return(J(0, 1, ""))
    if (y.type[c] == "null") return(J(0, 1, ""))
    v = J(0, 1, "")
    if (y.type[c] == "str") {
        if (y.val[c] != "") v = y.val[c]
    }
    else if (y.type[c] == "seq") {
        kk = _dwrun_kids(y, c)
        ok = rows(kk) > 0
        for (i = 1; i <= rows(kk); i++) {
            if (y.type[kk[i]] != "str") ok = 0
            else if (y.val[kk[i]] == "") ok = 0
        }
        if (ok) v = y.val[kk]
    }
    if (rows(v) == 0) {
        _dwrun_err(p, where, sprintf("`%s` must be a list of names", k))
        return(v)
    }
    // A Stata list is split on blanks, so a name with a blank would be
    // read as two names: refused, not misread.
    for (i = 1; i <= rows(v); i++) {
        if (strpos(v[i], " ") | strpos(v[i], char(9))) _dwrun_err(p, where, sprintf("`%s`: the name `%s` has a space, which the Stata dw_run does not read (a Stata list is split on spaces)", k, v[i]))
    }
    return(v)
}

// What is wrong with the settings of a report, as dw_compare would say it.
string scalar _dwrun_rep_problem(string colvector by, string scalar unit, string colvector base, string scalar basepat, string scalar group, string colvector levels, real scalar maxlines)
{
    real scalar hasbase, bad
    hasbase = rows(base) > 0
    if (basepat != "") {
        if (hasbase) return("`base_units` and `base_units_pattern` were both given.")
        if (ustrregexm("", basepat) < 0) return("`base_units_pattern` must be one regular expression.")
        if (unit == "") hasbase = 1
    }
    if (unit == "") {
        if (!hasbase & group == "") return("")
        return("`base_units` and `group_col` need `unit_col`.")
    }
    if (!anyof(by, unit)) return(sprintf("`unit_col` must be one of the `by` columns (%s).", _dwrun_join(by, ", ")))
    if (group != "") {
        if (!anyof(by, group)) return(sprintf("`group_col` must be one of the `by` columns (%s).", _dwrun_join(by, ", ")))
        if (group == unit) return("`group_col` is the same column as `unit_col`.")
    }
    bad = rows(levels) != 2
    if (!bad) bad = levels[1] == levels[2]
    if (bad) return("`level_names` must be two different names.")
    if (maxlines < 1) return("`max_lines` must be 1 or more.")
    return("")
}

struct dwrun_c scalar _dwrun_cmp_of(struct dwrun_plan scalar p, struct dwrun_y scalar y, real scalar e, string scalar where, real scalar need_output)
{
    struct dwrun_c scalar c
    string colvector by, given, base, levels, keys, rep
    real scalar t, i, ml, k
    string scalar txt, rp
    c.output = ""
    if (need_output) c.output = _dwrun_str1(p, y, e, "output", where, 1)
    c.ref = _dwrun_str1(p, y, e, "reference", where, need_output)
    by = _dwrun_strs(p, y, e, "by", where)
    if (c.ref != "" & rows(by) == 0 & !_dwrun_has(y, e, "by")) _dwrun_err(p, where, "has no `by`: the columns that identify a row in both files")
    c.tol = ""
    if (_dwrun_has(y, e, "tol")) {
        k = _dwrun_get(y, e, "tol")
        t = .
        if (y.type[k] == "str") t = strtoreal(y.val[k])
        if (t >= . | t < 0) _dwrun_err(p, where, "`tol` must be one number, 0 or more")
        else c.tol = y.val[k]
    }
    c.report = 0
    if (_dwrun_has(y, e, "report")) {
        k = _dwrun_get(y, e, "report")
        txt = ""
        if (y.type[k] == "str") txt = strlower(y.val[k])
        if (txt != "true" & txt != "false") _dwrun_err(p, where, "`report` must be true or false")
        c.report = (txt == "true")
    }
    rep = ("unit_col" \ "base_units" \ "base_units_pattern" \ "group_col" \ "level_names" \ "max_lines" \ "refresh")
    keys = y.key[_dwrun_kids(y, e)]
    given = J(0, 1, "")
    for (i = 1; i <= rows(keys); i++) if (anyof(rep, keys[i])) given = given \ keys[i]
    c.unit = _dwrun_str1(p, y, e, "unit_col", where, 0)
    base = _dwrun_strs(p, y, e, "base_units", where)
    c.basepat = _dwrun_str1(p, y, e, "base_units_pattern", where, 0)
    c.group = _dwrun_str1(p, y, e, "group_col", where, 0)
    levels = _dwrun_strs(p, y, e, "level_names", where)
    c.maxlines = ""
    ml = 1000
    if (_dwrun_has(y, e, "max_lines")) {
        k = _dwrun_get(y, e, "max_lines")
        ml = .
        if (y.type[k] == "str") ml = strtoreal(y.val[k])
        if (ml >= . | ml < 1 | ml != floor(ml)) {
            _dwrun_err(p, where, "`max_lines` must be one whole number, 1 or more")
            ml = 1000
        }
        else c.maxlines = strtrim(strofreal(ml, "%12.0f"))
    }
    c.refresh = ""
    if (_dwrun_has(y, e, "refresh")) {
        k = _dwrun_get(y, e, "refresh")
        if (y.type[k] == "str") c.refresh = strlower(y.val[k])
        if (c.refresh != "true" & c.refresh != "false") _dwrun_err(p, where, "`refresh` must be true or false")
    }
    if (!c.report & rows(given)) _dwrun_err(p, where, sprintf("has settings of the report (%s) but no `report: true`", _dwrun_join(given, ", ")))
    else if (c.report & c.ref != "") {
        rp = _dwrun_rep_problem(by, c.unit, base, c.basepat, c.group, (rows(levels) ? levels : ("units" \ "aggregates")), ml)
        if (rp != "") _dwrun_err(p, where, "the report: " + rp)
    }
    c.by = _dwrun_join(by, " ")
    c.ncols = _dwrun_join(_dwrun_strs(p, y, e, "numeric_value_cols", where), " ")
    c.vcols = _dwrun_join(_dwrun_strs(p, y, e, "value_cols", where), " ")
    c.label = ""
    if (need_output) c.label = _dwrun_str1(p, y, e, "label", where, 0)
    c.icol = _dwrun_str1(p, y, e, "indicator_col", where, 0)
    c.base = _dwrun_join(base, " ")
    c.levels = _dwrun_join(levels, " ")
    if (!c.report) c.unit = c.base = c.basepat = c.group = c.levels = c.maxlines = c.refresh = ""
    return(c)
}

real scalar _dwrun_c_add(struct dwrun_plan scalar p, struct dwrun_c scalar c, string scalar node)
{
    p.c_node = p.c_node \ node
    p.c_output = p.c_output \ c.output
    p.c_ref = p.c_ref \ c.ref
    p.c_by = p.c_by \ c.by
    p.c_ncols = p.c_ncols \ c.ncols
    p.c_vcols = p.c_vcols \ c.vcols
    p.c_tol = p.c_tol \ c.tol
    p.c_label = p.c_label \ c.label
    p.c_icol = p.c_icol \ c.icol
    p.c_unit = p.c_unit \ c.unit
    p.c_base = p.c_base \ c.base
    p.c_basepat = p.c_basepat \ c.basepat
    p.c_group = p.c_group \ c.group
    p.c_levels = p.c_levels \ c.levels
    p.c_maxlines = p.c_maxlines \ c.maxlines
    p.c_refresh = p.c_refresh \ c.refresh
    p.c_report = p.c_report \ c.report
    return(rows(p.c_node))
}

// A node's script paths under one key.
void _dwrun_files(struct dwrun_plan scalar p, struct dwrun_y scalar y, real scalar x, string scalar id, string scalar k)
{
    real scalar c, i, ok
    real colvector kk
    string colvector v
    c = _dwrun_get(y, x, k)
    if (c == 0) return
    if (y.type[c] == "null") return
    v = J(0, 1, "")
    ok = 0
    if (y.type[c] == "str") {
        ok = y.val[c] != ""
        v = y.val[c]
    }
    else if (y.type[c] == "seq") {
        kk = _dwrun_kids(y, c)
        // An empty list is refused, as in R (#581).
        ok = rows(kk) > 0
        for (i = 1; i <= rows(kk); i++) {
            if (y.type[kk[i]] != "str") ok = 0
            else if (y.val[kk[i]] == "") ok = 0
        }
        if (ok & rows(kk)) v = y.val[kk]
    }
    if (!ok) {
        _dwrun_err(p, id, sprintf("`%s` must be a list of script paths, relative to code_root", k))
        return
    }
    for (i = 1; i <= rows(v); i++) {
        p.f_node = p.f_node \ id
        p.f_kind = p.f_kind \ k
        p.f_path = p.f_path \ v[i]
    }
}

// One node of the plan: a sector, or a domain of one (domain "" for a sector).
void _dwrun_node(struct dwrun_plan scalar p, struct dwrun_y scalar y, real scalar x, string scalar sector, string scalar domain)
{
    struct dwrun_c scalar cm
    string scalar id, where, code, script, output, nd
    string colvector allowed, keys, extra, indkeys, cmpkeys, setkeys, set, codes, needs, seen
    real colvector kk
    real scalar i, j, e, k, first, ci
    id = (domain == "" ? sector : sector + "/" + domain)
    p.id = p.id \ id
    p.sector = p.sector \ sector
    p.domain = p.domain \ domain
    p.selects = p.selects \ 0
    if (x == 0) return
    if (y.type[x] == "null") return
    if (y.type[x] != "map") {
        _dwrun_err(p, id, "must be a map of its parts: setup, steps, indicators, finish, compare")
        return
    }
    allowed = ("setup" \ "steps" \ "indicators" \ "finish" \ "compare" \ "selects")
    if (domain == "") allowed = allowed \ "domains"
    keys = y.key[_dwrun_kids(y, x)]
    extra = J(0, 1, "")
    for (i = 1; i <= rows(keys); i++) if (!anyof(allowed, keys[i])) extra = extra \ keys[i]
    if (rows(extra)) _dwrun_err(p, id, sprintf("unknown key%s %s (a %s has %s)", (rows(extra) > 1 ? "s" : ""), _dwrun_q(extra), (domain == "" ? "sector" : "domain"), _dwrun_join(allowed, ", ")))
    _dwrun_files(p, y, x, id, "setup")
    _dwrun_files(p, y, x, id, "steps")
    _dwrun_files(p, y, x, id, "finish")
    if (_dwrun_has(y, x, "selects")) {
        k = _dwrun_get(y, x, "selects")
        if (y.type[k] == "str" & y.val[k] == "indicators") p.selects[rows(p.selects)] = 1
        else _dwrun_err(p, id, "`selects` can only be `indicators`: its steps read dw_run_indicators and make only the codes asked for")
    }
    rep = ("unit_col" \ "base_units" \ "base_units_pattern" \ "group_col" \ "level_names" \ "max_lines" \ "refresh")
    indkeys = ("code" \ "script" \ "output" \ "needs" \ "reference" \ "by" \ "numeric_value_cols" \ "value_cols" \ "tol" \ "indicator_col" \ "report") \ rep
    cmpkeys = ("output" \ "reference" \ "by" \ "numeric_value_cols" \ "value_cols" \ "tol" \ "label" \ "indicator_col" \ "report") \ rep
    setkeys = ("by" \ "numeric_value_cols" \ "value_cols" \ "tol" \ "indicator_col" \ "report") \ rep
    first = rows(p.i_code) + 1
    if (_dwrun_has(y, x, "indicators")) {
        k = _dwrun_get(y, x, "indicators")
        if (y.type[k] != "seq") _dwrun_err(p, id, "`indicators` must be a list of entries, each {code: , script: , output: }")
        else {
            kk = _dwrun_kids(y, k)
            for (i = 1; i <= rows(kk); i++) {
                e = kk[i]
                where = sprintf("%s: indicators[%g]", id, i)
                if (y.type[e] != "map") {
                    _dwrun_err(p, where, "must be an entry {code: , script: , output: }")
                    continue
                }
                code = _dwrun_str1(p, y, e, "code", where, 1)
                if (code != "") where = sprintf("%s: indicator %s", id, code)
                if (strpos(code, " ") | strpos(code, char(9))) _dwrun_err(p, where, "`code` has a space, which the Stata dw_run does not read (a Stata list is split on spaces)")
                keys = y.key[_dwrun_kids(y, e)]
                extra = J(0, 1, "")
                set = J(0, 1, "")
                for (j = 1; j <= rows(keys); j++) {
                    if (!anyof(indkeys, keys[j])) extra = extra \ keys[j]
                    if (anyof(setkeys, keys[j])) set = set \ keys[j]
                }
                if (rows(extra)) _dwrun_err(p, where, sprintf("unknown key%s %s", (rows(extra) > 1 ? "s" : ""), _dwrun_q(extra)))
                script = _dwrun_str1(p, y, e, "script", where, 1)
                output = _dwrun_str1(p, y, e, "output", where, 1)
                cm = _dwrun_cmp_of(p, y, e, where, 0)
                if (!_dwrun_has(y, e, "reference") & rows(set)) _dwrun_err(p, where, sprintf("has comparison settings (%s) but no `reference`", _dwrun_join(set, ", ")))
                if (code == "" | script == "" | output == "") continue
                needs = _dwrun_strs(p, y, e, "needs", where)
                ci = 0
                if (cm.ref != "") {
                    cm.output = output
                    ci = _dwrun_c_add(p, cm, "")
                }
                p.i_node = p.i_node \ id
                p.i_code = p.i_code \ code
                p.i_script = p.i_script \ script
                p.i_output = p.i_output \ output
                p.i_needs = p.i_needs \ _dwrun_join(needs, " ")
                p.i_cmp = p.i_cmp \ ci
            }
        }
    }
    codes = J(0, 1, "")
    if (rows(p.i_code) >= first) codes = p.i_code[first::rows(p.i_code)]
    seen = J(0, 1, "")
    for (i = 1; i <= rows(codes); i++) {
        if (sum(codes :== codes[i]) > 1 & !anyof(seen, codes[i])) {
            seen = seen \ codes[i]
            _dwrun_err(p, id, sprintf("the indicator %s is listed twice", codes[i]))
        }
    }
    for (i = 1; i <= rows(codes); i++) {
        needs = _dwrun_words(p.i_needs[first + i - 1])
        where = sprintf("%s: indicator %s", id, codes[i])
        for (j = 1; j <= rows(needs); j++) {
            nd = needs[j]
            if (nd == codes[i]) _dwrun_err(p, where, "needs itself")
            else if (!anyof(codes, nd)) _dwrun_err(p, where, sprintf("needs %s, which is not an indicator of %s (`needs` names codes of the same node)", nd, id))
            else if (min(_dwrun_si(codes :== nd)) > i) _dwrun_err(p, where, sprintf("needs %s, which comes later in the list: list it earlier (the list order is the run order)", nd))
        }
    }
    if (_dwrun_has(y, x, "compare")) {
        k = _dwrun_get(y, x, "compare")
        if (y.type[k] != "seq") _dwrun_err(p, id, "`compare` must be a list of entries, each {output: , reference: , by: }")
        else {
            kk = _dwrun_kids(y, k)
            for (i = 1; i <= rows(kk); i++) {
                e = kk[i]
                where = sprintf("%s: compare[%g]", id, i)
                if (y.type[e] != "map") {
                    _dwrun_err(p, where, "must be an entry {output: , reference: , by: }")
                    continue
                }
                keys = y.key[_dwrun_kids(y, e)]
                extra = J(0, 1, "")
                for (j = 1; j <= rows(keys); j++) if (!anyof(cmpkeys, keys[j])) extra = extra \ keys[j]
                if (rows(extra)) _dwrun_err(p, where, sprintf("unknown key%s %s", (rows(extra) > 1 ? "s" : ""), _dwrun_q(extra)))
                cm = _dwrun_cmp_of(p, y, e, where, 1)
                if (cm.output != "" & cm.ref != "" & cm.by != "") (void) _dwrun_c_add(p, cm, id)
            }
        }
    }
}

// What a node has: 1 when it has nothing to run.
real scalar _dwrun_node_empty(struct dwrun_plan scalar p, string scalar id)
{
    if (sum((p.f_node :== id) :& ((p.f_kind :== "steps") :| (p.f_kind :== "finish")))) return(0)
    if (sum(p.i_node :== id)) return(0)
    if (sum(p.c_node :== id)) return(0)
    if (sum((p.sector :== id) :& (p.domain :!= ""))) return(0)
    return(1)
}

// Read the plan; its problems are in p.errs.
struct dwrun_plan scalar _dwrun_read_plan(string scalar file, string scalar root)
{
    struct dwrun_plan scalar p
    struct dwrun_y scalar y
    real colvector top, secs, doms
    string colvector keys, extra, cds, owners
    real scalar i, j, k, s, x, dm, ismap
    string scalar name, did
    p.file = file
    p.root = root
    p.code_root = "."
    p.code_dir = root
    p.errs = p.sectors = p.id = p.sector = p.domain = J(0, 1, "")
    p.selects = J(0, 1, .)
    p.f_node = p.f_kind = p.f_path = J(0, 1, "")
    p.i_node = p.i_code = p.i_script = p.i_output = p.i_needs = J(0, 1, "")
    p.i_cmp = J(0, 1, .)
    p.c_node = p.c_output = p.c_ref = p.c_by = p.c_ncols = p.c_vcols = p.c_tol = p.c_label = p.c_icol = J(0, 1, "")
    p.c_unit = p.c_base = p.c_basepat = p.c_group = p.c_levels = p.c_maxlines = p.c_refresh = J(0, 1, "")
    p.c_report = J(0, 1, .)

    y = _dwrun_y_read(file)
    if (y.err != "") {
        if (substr(y.err, 1, 4) == "DUP:") _dwrun_err(p, "", sprintf("two siblings share the name %s: two sectors, or two domains of one sector, have one name (a sector and a domain of another sector may share one)", char(34) + substr(y.err, 5, .) + char(34)))
        else _dwrun_err(p, "", "the file is not valid YAML: " + y.err)
        return(p)
    }
    ismap = rows(y.type) > 0
    if (ismap) ismap = y.type[1] == "map"
    if (!ismap) {
        _dwrun_err(p, "", "the file must be a map with `sectors:` (and, optionally, `code_root:`)")
        return(p)
    }
    top = _dwrun_kids(y, 1)
    keys = y.key[top]
    extra = J(0, 1, "")
    for (i = 1; i <= rows(keys); i++) if (keys[i] != "code_root" & keys[i] != "sectors") extra = extra \ keys[i]
    if (rows(extra)) _dwrun_err(p, "", sprintf("unknown top-level key%s %s (a plan has code_root and sectors)", (rows(extra) > 1 ? "s" : ""), _dwrun_q(extra)))
    if (_dwrun_has(y, 1, "code_root")) {
        k = _dwrun_get(y, 1, "code_root")
        if (y.type[k] != "str" | y.val[k] == "") _dwrun_err(p, "code_root", "must be one folder, relative to the repository root")
        else {
            p.code_root = y.val[k]
            if (_dwrun_isabs(p.code_root)) _dwrun_err(p, "code_root", "must be relative to the repository root, so the plan can move: " + p.code_root)
        }
    }
    p.code_dir = (_dwrun_isabs(p.code_root) ? p.code_root : (p.code_root == "." ? root : root + "/" + p.code_root))
    if (!direxists(p.code_dir)) _dwrun_err(p, "code_root", "the folder does not exist: " + p.code_dir)
    s = _dwrun_get(y, 1, "sectors")
    ismap = s > 0
    if (ismap) ismap = y.type[s] == "map"
    if (ismap) ismap = rows(_dwrun_kids(y, s)) > 0
    if (!ismap) {
        _dwrun_err(p, "sectors", "must be a map of the plan's sectors, such as `gn:` and `cpd:`, each with its parts")
        return(p)
    }
    secs = _dwrun_kids(y, s)
    for (i = 1; i <= rows(secs); i++) {
        x = secs[i]
        name = y.key[x]
        if (!_dwrun_one_name(name)) _dwrun_err(p, name, "a sector's name must be a folder name, not . or .., and without a slash or a backslash: it names the sector's folder of records")
        p.sectors = p.sectors \ name
        _dwrun_node(p, y, x, name, "")
        ismap = (y.type[x] == "map")
        if (ismap) {
            if (_dwrun_has(y, x, "domains")) {
                dm = _dwrun_get(y, x, "domains")
                if (y.type[dm] != "map") _dwrun_err(p, name, "`domains` must be a map of the domains of the sector, such as `cm:`, each with its parts")
                else {
                    doms = _dwrun_kids(y, dm)
                    for (j = 1; j <= rows(doms); j++) {
                        _dwrun_node(p, y, doms[j], name, y.key[doms[j]])
                        did = name + "/" + y.key[doms[j]]
                        if (y.type[doms[j]] == "map" | y.type[doms[j]] == "null") {
                            if (_dwrun_node_empty(p, did)) _dwrun_err(p, did, "has nothing to run: give it steps, indicators, a finish or a compare block")
                        }
                    }
                }
            }
        }
        if (y.type[x] == "map" | y.type[x] == "null") {
            if (_dwrun_node_empty(p, name)) _dwrun_err(p, name, "has nothing to run: give it steps, indicators, a finish, a compare block or domains")
        }
    }
    // A code is made by one script in the whole plan.
    cds = J(0, 1, "")
    for (i = 1; i <= rows(p.i_code); i++) {
        if (sum(p.i_code :== p.i_code[i]) > 1 & !anyof(cds, p.i_code[i])) {
            cds = cds \ p.i_code[i]
            owners = _dwrun_uniq(select(p.i_node, p.i_code :== p.i_code[i]))
            _dwrun_err(p, "", sprintf("the indicator %s is listed in more than one node (%s): a code is made by one per-indicator script", p.i_code[i], _dwrun_join(owners, ", ")))
        }
    }
    return(p)
}

// The rules about files: every step is relative to code_root and exists;
// every output is relative to the working-data root.
void _dwrun_check_files(struct dwrun_plan scalar p)
{
    real scalar i
    string scalar where, f, path
    for (i = 1; i <= rows(p.id); i++) {
        // in the plan's order: a node's setup, steps and finish, then its indicators
        _dwrun_check_node_files(p, p.id[i])
    }
}

void _dwrun_check_one(struct dwrun_plan scalar p, string scalar where, string scalar f)
{
    string scalar path
    if (_dwrun_isabs(f)) {
        _dwrun_err(p, "", sprintf("%s: %s: must be relative to code_root (%s)", where, f, p.code_root))
        return
    }
    path = p.code_dir + "/" + f
    if (!fileexists(path) | direxists(path)) _dwrun_err(p, "", sprintf("%s: %s: the file does not exist (%s)", where, f, path))
}

void _dwrun_check_node_files(struct dwrun_plan scalar p, string scalar id)
{
    real scalar i, k
    string rowvector kinds
    kinds = ("setup", "steps", "finish")
    for (k = 1; k <= 3; k++) {
        for (i = 1; i <= rows(p.f_node); i++) {
            if (p.f_node[i] == id & p.f_kind[i] == kinds[k]) _dwrun_check_one(p, id + ": " + kinds[k], p.f_path[i])
        }
    }
    for (i = 1; i <= rows(p.i_node); i++) {
        if (p.i_node[i] != id) continue
        _dwrun_check_one(p, id + ": indicator " + p.i_code[i], p.i_script[i])
        if (_dwrun_isabs(p.i_output[i])) _dwrun_err(p, "", sprintf("%s: indicator %s: output %s: must be relative to the working-data root, dw_root wrk", id, p.i_code[i], p.i_output[i]))
        else if (_dwrun_goes_up(p.i_output[i])) _dwrun_err(p, "", sprintf("%s: indicator %s: output %s: must stay inside the working-data root: no `..`", id, p.i_code[i], p.i_output[i]))
    }
    for (i = 1; i <= rows(p.c_node); i++) {
        if (p.c_node[i] != id) continue
        if (_dwrun_isabs(p.c_output[i])) _dwrun_err(p, "", sprintf("%s: compare: output %s: must be relative to the working-data root, dw_root wrk", id, p.c_output[i]))
        else if (_dwrun_goes_up(p.c_output[i])) _dwrun_err(p, "", sprintf("%s: compare: output %s: must stay inside the working-data root: no `..`", id, p.c_output[i]))
        if (p.c_label[i] != "" & !_dwrun_one_name(p.c_label[i])) _dwrun_err(p, "", sprintf("%s: compare: label %s: must be a name, not a path: it names the report file", id, p.c_label[i]))
    }
}

// ---------------------------------------------------------------- the selection

real scalar _dwrun_idx(struct dwrun_plan scalar p, string scalar id)
{
    real colvector j
    j = _dwrun_si(p.id :== id)
    if (rows(j) == 0) return(0)
    return(j[1])
}

string colvector _dwrun_domains_of(struct dwrun_plan scalar p, string scalar s)
{
    return(select(p.id, (p.sector :== s) :& (p.domain :!= "")))
}

// The call that names a node: sector(a) domain(b)
string scalar _dwrun_node_call(string scalar id)
{
    real scalar i
    i = strpos(id, "/")
    if (i == 0) return("sector(" + id + ")")
    return("sector(" + substr(id, 1, i - 1) + ") domain(" + substr(id, i + 1, .) + ")")
}

string scalar _dwrun_where_d(struct dwrun_plan scalar p, string scalar d)
{
    string colvector hit
    hit = select(p.sector, p.domain :== d)
    if (rows(hit)) return(sprintf("%s is a domain of %s", d, _dwrun_join(hit, ", ")))
    return(sprintf("no sector of the plan has a domain %s", d))
}

// A code and the codes it needs, in `need`, each once, the needed first.
void _dwrun_grab(struct dwrun_plan scalar p, string scalar node, string scalar cd, string colvector need)
{
    real colvector j
    string colvector nds
    real scalar i
    if (anyof(need, cd)) return
    j = _dwrun_si((p.i_node :== node) :& (p.i_code :== cd))
    if (rows(j)) {
        nds = _dwrun_words(p.i_needs[j[1]])
        for (i = 1; i <= rows(nds); i++) _dwrun_grab(p, node, nds[i], need)
    }
    need = need \ cd
}

// Which nodes a call runs, and how: whole, setup (a sector, for a domain of
// it) or codes (with the per-indicator scripts to run, the codes its shared
// steps are asked for, and the codes asked for). One entry per node of the
// plan; "" for a node that is not selected.
void _dwrun_select(struct dwrun_plan scalar p, string colvector sector, string colvector domain, string colvector indicator, string scalar action, string colvector smode, string colvector sscripts, string colvector sshared, string colvector schosen, string scalar type)
{
    real scalar has_s, has_d, has_i, i, j, n, si, k
    string colvector bad, pool, ids, dom_ids, missing, none, scope, lines, pk_scripts, pk_shared, sel_nodes, cand, named, need, own, withcmp
    real colvector picked, jj
    string scalar code, at, sel_txt, call_sel, load_txt, s
    n = rows(p.id)
    smode = sscripts = sshared = schosen = J(n, 1, "")
    has_s = rows(sector) > 0
    has_d = rows(domain) > 0
    has_i = rows(indicator) > 0
    if (has_s) {
        bad = J(0, 1, "")
        for (i = 1; i <= rows(sector); i++) if (!anyof(p.sectors, sector[i])) bad = bad \ sector[i]
        if (rows(bad)) _dwrun_stop(sprintf("%s %s not a sector of the run plan, so nothing was run.", _dwrun_q(bad), (rows(bad) > 1 ? "are" : "is")), sprintf("the plan's sectors: %s", _dwrun_join(p.sectors, ", ")), "dw_run runs only what the plan lists.", sprintf("pass a sector the plan lists, or add the sector to %s.", p.file), 198)
        pool = J(0, 1, "")
        for (i = 1; i <= rows(p.sectors); i++) if (anyof(sector, p.sectors[i])) pool = pool \ p.sectors[i]
        sector = pool
    }
    dom_ids = J(0, 1, "")
    if (has_d) {
        if (!has_s & !has_i) {
            lines = J(0, 1, "")
            for (i = 1; i <= rows(domain); i++) lines = lines \ _dwrun_where_d(p, domain[i])
            _dwrun_stop("domain() needs sector(), so nothing was run.", lines, "a domain name, such as wt, can belong to more than one sector.", sprintf("name the sector too, for example dw_run, sector(<sector>) domain(%s).", _dwrun_join(domain, " ")), 198)
        }
        pool = (has_s ? sector : p.sectors)
        for (i = 1; i <= n; i++) {
            if (p.domain[i] != "" & anyof(pool, p.sector[i]) & anyof(domain, p.domain[i])) dom_ids = dom_ids \ p.id[i]
        }
        missing = J(0, 1, "")
        for (i = 1; i <= rows(domain); i++) {
            k = 0
            for (j = 1; j <= n; j++) if (p.domain[j] == domain[i] & anyof(pool, p.sector[j])) k = 1
            if (!k) missing = missing \ domain[i]
        }
        if (rows(missing)) {
            lines = J(0, 1, "")
            for (i = 1; i <= rows(pool); i++) {
                ids = select(p.domain, (p.sector :== pool[i]) :& (p.domain :!= ""))
                lines = lines \ sprintf("%s's domains: %s", pool[i], (rows(ids) ? _dwrun_join(ids, ", ") : "none"))
            }
            for (i = 1; i <= rows(missing); i++) lines = lines \ _dwrun_where_d(p, missing[i])
            _dwrun_stop(sprintf("%s %s not a domain of %s in the run plan, so nothing was run.", _dwrun_q(missing), (rows(missing) > 1 ? "are" : "is"), _dwrun_join(pool, ", ")), lines, "dw_run runs a domain only when the plan lists it under `domains:` in its sector.", "pass a domain the plan lists, or add it under `domains:` of the sector in the plan.", 198)
        }
        if (has_s) {
            none = J(0, 1, "")
            for (i = 1; i <= rows(sector); i++) {
                k = 0
                for (j = 1; j <= n; j++) if (p.sector[j] == sector[i] & p.domain[j] != "" & anyof(domain, p.domain[j])) k = 1
                if (!k) none = none \ sector[i]
            }
            if (rows(none)) _dwrun_stop(sprintf("%s %s none of the domains asked for (%s), so nothing was run.", _dwrun_q(none), (rows(none) > 1 ? "have" : "has"), _dwrun_join(domain, ", ")), J(0, 1, ""), "with domain(), each sector named runs only those of its domains.", "run that sector in a call of its own, without domain().", 198)
        }
    }
    if (has_d) scope = dom_ids
    else if (has_s) {
        scope = J(0, 1, "")
        for (i = 1; i <= n; i++) if (anyof(sector, p.sector[i])) scope = scope \ p.id[i]
    }
    else scope = p.id

    if (!has_i) {
        if (has_d) {
            for (i = 1; i <= rows(dom_ids); i++) {
                j = _dwrun_idx(p, dom_ids[i])
                si = _dwrun_idx(p, p.sector[j])
                if (smode[si] == "") smode[si] = "setup"
                smode[j] = "whole"
            }
            type = "domain"
        }
        else {
            for (i = 1; i <= n; i++) if (anyof(scope, p.id[i])) smode[i] = "whole"
            type = (has_s ? "sector" : "whole")
        }
        return
    }

    type = "indicator"
    sel_txt = _dwrun_join(_dwrun_nonempty((has_s ? "sector(" + _dwrun_join(sector, " ") + ")" : "") \ (has_d ? "domain(" + _dwrun_join(domain, " ") + ")" : "")), " ")
    pk_scripts = pk_shared = J(n, 1, "")
    picked = J(n, 1, 0)
    sel_nodes = select(p.id, p.selects :== 1)
    withcmp = _dwrun_uniq(select(p.c_node, p.c_node :!= ""))
    for (i = 1; i <= rows(indicator); i++) {
        code = indicator[i]
        at = ""
        jj = _dwrun_si(p.i_code :== code)
        if (rows(jj)) at = p.i_node[jj[1]]
        if (at != "") {
            if (anyof(scope, at)) {
                j = _dwrun_idx(p, at)
                picked[j] = 1
                pk_scripts[j] = pk_scripts[j] + " " + code
                continue
            }
            _dwrun_stop(sprintf("%s is a per-indicator script of %s, which is not in the selection (%s), so nothing was run.", code, at, sel_txt), J(0, 1, ""), "dw_run runs a code only within the sectors and domains asked for.", sprintf("drop sector() and domain() (dw_run, indicator(%s) finds its node), or name %s.", code, at), 198)
        }
        if (!has_s & !has_d) {
            _dwrun_stop(sprintf("%s is not a per-indicator script in the run plan, so dw_run cannot tell which node makes it; nothing was run.", code), sprintf("nodes whose steps read dw_run_indicators (selects: indicators): %s", (rows(sel_nodes) ? _dwrun_join(sel_nodes, ", ") : "none")), "a code that a node's shared steps make is found by naming its node: the Stata dw_run does not read the indicator register, which is how R's dw_run() finds such a code.", sprintf("name its node: dw_run, sector(<sector>) indicator(%s), with domain(<domain>) for a domain; or add it to the plan as a per-indicator script.", code), 198)
        }
        pool = scope
        named = (has_d ? dom_ids : sector)
        cand = J(0, 1, "")
        for (j = 1; j <= rows(pool); j++) {
            k = _dwrun_idx(p, pool[j])
            if (action == "load") {
                if (anyof(withcmp, pool[j])) cand = cand \ pool[j]
            }
            else if (p.selects[k] == 1) cand = cand \ pool[j]
        }
        if (rows(cand) == 0 & action == "load") {
            _dwrun_stop(sprintf("%s is not a per-indicator script, and the plan lists no output for %s, so there is nothing to read it from.", code, _dwrun_join(named, ", ")), J(0, 1, ""), "action(load) reads the outputs the plan lists: per-indicator outputs and the outputs of `compare:` blocks.", "add a `compare:` block with the output of the node to the plan, or read the file with dw_use.", 198)
        }
        if (rows(cand) == 0) {
            call_sel = _dwrun_node_call(named[1])
            k = 0
            for (j = 1; j <= rows(pool); j++) if (anyof(withcmp, pool[j])) k = 1
            if (k) load_txt = sprintf("read the code from the deposit, dw_run, %s indicator(%s) action(load)", call_sel, code)
            else load_txt = "add the output of the node to a `compare:` block, so action(load) can read the code from the deposit"
            _dwrun_stop(sprintf("%s is not a per-indicator script, and %s %s not say `selects: indicators`, so its steps would make every code; nothing was run.", code, _dwrun_join(named, ", "), (rows(named) > 1 ? "do" : "does")), J(0, 1, ""), "a run of one indicator through steps that ignore the selection would make every indicator of the node.", sprintf("run the whole node, dw_run, %s; or %s; or have the steps of the node read dw_run_indicators and add `selects: indicators` to the node in the plan.", call_sel, load_txt), 198)
        }
        if (rows(cand) > 1 & action != "load") {
            s = cand[1]
            if (strpos(s, "/")) s = substr(s, 1, strpos(s, "/") - 1)
            _dwrun_stop(sprintf("%s could be made by more than one node that says `selects: indicators` (%s); nothing was run.", code, _dwrun_join(cand, ", ")), J(0, 1, ""), "dw_run gives a code to the steps of one node, and the Stata dw_run does not read the indicator register, so it cannot tell which.", sprintf("name the domain of the node: dw_run, sector(%s) domain(<domain>) indicator(%s).", s, code), 198)
        }
        for (j = 1; j <= rows(cand); j++) {
            k = _dwrun_idx(p, cand[j])
            picked[k] = 1
            pk_shared[k] = pk_shared[k] + " " + code
        }
    }
    for (i = 1; i <= n; i++) {
        if (!picked[i]) continue
        need = J(0, 1, "")
        own = _dwrun_words(pk_scripts[i])
        for (j = 1; j <= rows(own); j++) _dwrun_grab(p, p.id[i], own[j], need)
        if (p.domain[i] != "") {
            si = _dwrun_idx(p, p.sector[i])
            if (!picked[si] & smode[si] == "") smode[si] = "setup"
        }
        smode[i] = "codes"
        ids = select(p.i_code, p.i_node :== p.id[i])
        own = J(0, 1, "")
        for (j = 1; j <= rows(ids); j++) if (anyof(need, ids[j])) own = own \ ids[j]
        sscripts[i] = _dwrun_join(own, " ")
        sshared[i] = _dwrun_join(_dwrun_uniq(_dwrun_words(pk_shared[i])), " ")
        schosen[i] = _dwrun_join(_dwrun_uniq(_dwrun_words(pk_scripts[i]) \ _dwrun_words(pk_shared[i])), " ")
    }
}

// ---------------------------------------------------------------- the steps

struct dwrun_b {
    string colvector node, sector, parent, kind, step, file, code, output, inds, sd, notes
    real colvector cmp, af
}

void _dwrun_add(struct dwrun_b scalar b, struct dwrun_plan scalar p, real scalar n, string scalar kind, string scalar step, string scalar code, string scalar output, string scalar inds, string scalar sd, real scalar cmp, real scalar af)
{
    b.node = b.node \ p.id[n]
    b.sector = b.sector \ p.sector[n]
    b.parent = b.parent \ (p.domain[n] == "" ? "" : p.sector[n])
    b.kind = b.kind \ kind
    b.step = b.step \ step
    b.file = b.file \ (kind == "compare" ? "" : p.code_dir + "/" + step)
    b.code = b.code \ code
    b.output = b.output \ output
    b.inds = b.inds \ inds
    b.sd = b.sd \ sd
    b.cmp = b.cmp \ cmp
    b.af = b.af \ af
}

// A node's own part: its steps and indicators, in its mode.
void _dwrun_own(struct dwrun_b scalar b, struct dwrun_plan scalar p, real scalar n, string scalar mode, string scalar scripts, string scalar shared, string scalar sd)
{
    real scalar i
    string colvector sc
    string scalar id
    id = p.id[n]
    sc = _dwrun_words(scripts)
    if (mode == "whole" | (mode == "codes" & shared != "")) {
        for (i = 1; i <= rows(p.f_node); i++) {
            if (p.f_node[i] == id & p.f_kind[i] == "steps") _dwrun_add(b, p, n, "steps", p.f_path[i], "", "", (mode == "whole" ? "" : shared), sd, 0, 0)
        }
    }
    if (mode == "whole" | mode == "codes") {
        for (i = 1; i <= rows(p.i_node); i++) {
            if (p.i_node[i] != id) continue
            if (mode == "codes" & !anyof(sc, p.i_code[i])) continue
            _dwrun_add(b, p, n, "indicator", p.i_script[i], p.i_code[i], p.i_output[i], p.i_code[i], sd, p.i_cmp[i], 0)
        }
    }
}

// A node's end: finish and compare, in its mode.
void _dwrun_end(struct dwrun_b scalar b, struct dwrun_plan scalar p, real scalar n, string scalar mode, string scalar scripts, string scalar shared, string scalar chosen, string scalar sd)
{
    real scalar i, nfin, ncmp
    string colvector sc, ran, skipped, msg, both, ch
    string scalar id
    id = p.id[n]
    nfin = sum((p.f_node :== id) :& (p.f_kind :== "finish"))
    ncmp = sum(p.c_node :== id)
    if (mode == "whole") {
        for (i = 1; i <= rows(p.f_node); i++) {
            if (p.f_node[i] == id & p.f_kind[i] == "finish") _dwrun_add(b, p, n, "finish", p.f_path[i], "", "", "", sd, 0, 0)
        }
        for (i = 1; i <= rows(p.c_node); i++) {
            if (p.c_node[i] == id) _dwrun_add(b, p, n, "compare", p.c_output[i], "", p.c_output[i], "", sd, i, nfin > 0)
        }
        return
    }
    if (mode != "codes") return
    sc = _dwrun_words(scripts)
    ch = _dwrun_words(chosen)
    ran = J(0, 1, "")
    for (i = 1; i <= rows(p.i_node); i++) if (p.i_node[i] == id & anyof(sc, p.i_code[i])) ran = ran \ p.i_output[i]
    both = _dwrun_words(shared)
    for (i = 1; i <= rows(ch); i++) if (anyof(sc, ch[i])) both = both \ ch[i]
    both = _dwrun_uniq(both)
    skipped = J(0, 1, "")
    for (i = 1; i <= rows(p.c_node); i++) {
        if (p.c_node[i] != id) continue
        if (anyof(ran, p.c_output[i])) _dwrun_add(b, p, n, "compare", p.c_output[i], "", p.c_output[i], "", sd, i, 0)
        else if (shared != "") _dwrun_add(b, p, n, "compare", p.c_output[i], "", p.c_output[i], _dwrun_join(both, " "), sd, i, 0)
        else skipped = skipped \ p.c_output[i]
    }
    msg = J(0, 1, "")
    if (nfin) msg = sprintf("its finish was not run (a run of some indicators), so its assembled output%s %s not remade; dw_run, %s remakes %s.", (ncmp > 1 ? "s" : ""), (ncmp > 1 ? "were" : "was"), _dwrun_node_call(id), (ncmp > 1 ? "them" : "it"))
    if (rows(skipped)) msg = msg \ sprintf("not compared on this run: %s.", _dwrun_join(skipped, ", "))
    if (rows(msg)) b.notes = b.notes \ (id + ": " + _dwrun_join(msg, " "))
}

struct dwrun_b scalar _dwrun_build(struct dwrun_plan scalar p, string colvector smode, string colvector sscripts, string colvector sshared, string colvector schosen)
{
    struct dwrun_b scalar b
    real scalar s, si, i, j, sub_whole
    real colvector doms
    string colvector under, dn
    string scalar sd, dcodes
    b.node = b.sector = b.parent = b.kind = b.step = b.file = b.code = b.output = b.inds = b.sd = b.notes = J(0, 1, "")
    b.cmp = b.af = J(0, 1, .)
    for (s = 1; s <= rows(p.sectors); s++) {
        si = _dwrun_idx(p, p.sectors[s])
        if (smode[si] == "") continue
        doms = J(0, 1, .)
        for (i = 1; i <= rows(p.id); i++) if (p.sector[i] == p.sectors[s] & p.domain[i] != "" & smode[i] != "") doms = doms \ i
        dn = J(0, 1, "")
        if (smode[si] != "whole" & rows(doms)) dn = p.domain[doms]
        sd = _dwrun_join(dn, " ")
        under = J(0, 1, "")
        sub_whole = 1
        doms = si \ doms
        for (j = 1; j <= rows(doms); j++) {
            i = doms[j]
            if (smode[i] == "codes") {
                sub_whole = 0
                under = under \ _dwrun_words(sscripts[i]) \ _dwrun_words(sshared[i])
            }
        }
        under = _dwrun_uniq(under)
        for (i = 1; i <= rows(p.f_node); i++) {
            if (p.f_node[i] == p.id[si] & p.f_kind[i] == "setup") _dwrun_add(b, p, si, "setup", p.f_path[i], "", "", (sub_whole ? "" : _dwrun_join(under, " ")), sd, 0, 0)
        }
        _dwrun_own(b, p, si, smode[si], sscripts[si], sshared[si], sd)
        for (j = 2; j <= rows(doms); j++) {
            i = doms[j]
            dcodes = ""
            if (smode[i] == "codes") dcodes = _dwrun_join(_dwrun_uniq(_dwrun_words(sscripts[i]) \ _dwrun_words(sshared[i])), " ")
            for (s2 = 1; s2 <= rows(p.f_node); s2++) {
                if (p.f_node[s2] == p.id[i] & p.f_kind[s2] == "setup") _dwrun_add(b, p, i, "setup", p.f_path[s2], "", "", dcodes, p.domain[i], 0, 0)
            }
            _dwrun_own(b, p, i, smode[i], sscripts[i], sshared[i], p.domain[i])
            _dwrun_end(b, p, i, smode[i], sscripts[i], sshared[i], schosen[i], p.domain[i])
        }
        _dwrun_end(b, p, si, smode[si], sscripts[si], sshared[si], schosen[si], sd)
    }
    return(b)
}

// One step as text, for the plan and the log.
string scalar _dwrun_row_txt(struct dwrun_b scalar b, struct dwrun_plan scalar p, real scalar i)
{
    string scalar s, lst
    real scalar c
    c = b.cmp[i]
    lst = _dwrun_join(_dwrun_words(b.inds[i]), ", ")
    if (b.kind[i] == "indicator") {
        s = b.step[i] + " -> " + b.output[i]
        if (c > 0) s = s + sprintf(" (compared with %s%s)", p.c_ref[c], (p.c_report[c] ? ", with a report" : ""))
        return(s)
    }
    if (b.kind[i] == "compare") {
        s = b.output[i] + " against " + p.c_ref[c]
        if (lst != "") s = s + sprintf(" (only %s)", lst)
        if (p.c_report[c]) s = s + ", with a report"
        return(s)
    }
    s = b.step[i]
    if ((b.kind[i] == "setup" | b.kind[i] == "steps") & lst != "") s = s + sprintf("  [dw_run_indicators: %s]", lst)
    return(s)
}

// ---------------------------------------------------------------- before a run

// Has the checkout moved since the project profile was run? A note when the
// check could not be made; a stop when it moved.
string scalar _dwrun_checkout()
{
    string scalar pb, pc, nb, nc, a, c
    string colvector moved
    real scalar same
    pb = _dwrun_g("repoBranch")
    pc = _dwrun_g("repoCommit")
    if (pb == "" & pc == "") return("the project profile sets neither repoBranch nor repoCommit, so the check that the checkout has not moved was skipped.")
    nb = st_local("gitbranch")
    nc = st_local("gitcommit")
    if (nb == "" & nc == "") return("git did not answer in the repository root, so the check that the checkout has not moved was skipped.")
    moved = J(0, 1, "")
    if (pb != "" & nb != "") {
        if (nb == "HEAD") same = (pb == "HEAD" | substr(pb, 1, 8) == "detached")
        else same = (pb == nb)
        if (!same) moved = "branch"
    }
    if (pc != "" & nc != "" & strlen(pc) >= 4 & pc != "unknown") {
        a = strlower(pc)
        c = strlower(nc)
        if (!(substr(c, 1, strlen(a)) == a | substr(a, 1, strlen(c)) == c)) moved = moved \ "commit"
    }
    if (rows(moved)) _dwrun_stop(sprintf("The checkout moved since the project profile was run (its %s), so nothing was run.", _dwrun_join(moved, " and ")), (sprintf("profile run on:    %s @ %s", (pb == "" ? "?" : pb), (pc == "" ? "?" : pc)) \ sprintf("repository now on: %s @ %s", nb, substr(nc, 1, 7))), "the project profile records the branch and the commit in the run log and in every sidecar, so a run now would label its outputs with the wrong commit.", "run the project profile again (do profile_<repo>.do), then call dw_run again.", 459)
    return("")
}

// The arguments, the repository root, the plan file, the records folder.
void _dwrun_prep1()
{
    string scalar action, on_error, root, plan, from, path, rec
    action = st_local("action")
    on_error = st_local("on_error")
    if (action != "export" & action != "load" & action != "plan") _dwrun_stop("action() must be export, load or plan.", J(0, 1, ""), "export runs the selection, load reads what was deposited, plan lists what would run.", "pass one of the three, or leave action() out to run (export).", 198)
    if (on_error != "stop" & on_error != "continue") _dwrun_stop("on_error() must be stop or continue.", J(0, 1, ""), "a failed step either stops the run, which ends with the step's return code, or ends its node and the run goes on.", "pass on_error(stop) (the default in an interactive session) or on_error(continue) (the default in batch mode).", 198)
    if (st_local("nolog") == "1" & st_local("log_file") != "") _dwrun_stop("log_file() and nolog were both given.", J(0, 1, ""), "log_file() names the run log, nolog writes none.", "pass one of the two, or neither (the log is then named after the branch and the user).", 198)
    root = _dwrun_g("projectFolder")
    if (root == "") _dwrun_stop("The project profile is not loaded: the global projectFolder is not set, so nothing was run.", J(0, 1, ""), "dw_run finds the plan, the steps and the run log from the repository root that the project profile sets.", "run the project profile (do profile_<repo>.do) from the repository root, then call dw_run again.", 459)
    if (!direxists(root)) _dwrun_stop(sprintf("projectFolder is not a folder: %s", root), J(0, 1, ""), "dw_run finds the plan, the steps and the run log from the repository root that the project profile sets.", "run the project profile again from the repository root, or set the global projectFolder to the repository's folder.", 601)
    if (!_dwrun_isabs(root)) root = st_global("c(pwd)") + "/" + root
    root = _dwrun_slash(root)
    plan = strtrim(st_local("plan"))
    from = "the plan() option"
    if (plan == "") {
        plan = _dwrun_g("dw_run_plan")
        from = "the project profile's dw_run_plan"
    }
    if (plan == "") {
        plan = "run_plan.yml"
        from = "the default, run_plan.yml in the repository root"
    }
    path = (_dwrun_isabs(plan) ? _dwrun_slash(plan) : root + "/" + _dwrun_slash(plan))
    if (!fileexists(path)) _dwrun_stop(sprintf("The run plan is not there: %s", path), "from " + from, "dw_run runs what the plan lists, and nothing without one.", "pass plan(), set the global dw_run_plan in the project profile, or start one from the toolkit's templates/metadata/run_plan.yml.", 601)
    rec = _dwrun_g("dw_records_dir")
    if (rec != "") rec = _dwrun_dots(_dwrun_isabs(rec) ? _dwrun_slash(rec) : root + "/" + _dwrun_slash(rec))
    st_local("root", root)
    st_local("planfile", path)
    st_local("recdir", rec)
}

void _dwrun_put(real scalar i, string scalar k, string scalar v)
{
    st_local("R" + strofreal(i) + "_" + k, v)
}

// The plan, the selection, the steps: stops on anything wrong before a step
// runs; prints action(plan); leaves the steps in the caller's locals.
void _dwrun_prep2()
{
    struct dwrun_plan scalar p
    struct dwrun_b scalar b
    string colvector sector, domain, indicator, smode, sscripts, sshared, schosen, bad, lines, shared, at, folders, outs, r_out, r_codes, r_col, empty, loads, calls, sel
    real colvector r_whole
    string scalar action, root, type, note, calltxt, wrk, ext, s, col
    string colvector dtxt
    real scalar i, j, n, w, c, k, v, many, dbg
    action = st_local("action")
    root = st_local("root")
    v = strtoreal(st_local("v"))
    dbg = strtoreal(st_local("d"))
    sector = _dwrun_uniq(_dwrun_words(st_local("sector")))
    domain = _dwrun_uniq(_dwrun_words(st_local("domain")))
    indicator = _dwrun_uniq(_dwrun_words(st_local("indicator")))
    note = ""
    if (action != "load") note = _dwrun_checkout()
    if (dbg) printf("{txt}%s\n", _dwrun_esc("[cso_toolkit.dw_run:debug] checkout: " + ((action == "load" | note != "") ? "skipped" : "same")))
    p = _dwrun_read_plan(st_local("planfile"), root)
    if (rows(p.id)) _dwrun_check_files(p)
    if (rows(p.errs)) _dwrun_stop(sprintf("The run plan has %g problem%s, so nothing was run: %s", rows(p.errs), (rows(p.errs) > 1 ? "s" : ""), p.file), "- " :+ p.errs, "a plan error found halfway would stop the run after some steps had written their outputs.", "correct the plan, then call dw_run again; dw_run, action(plan) checks it and runs nothing.", 198)
    calltxt = _dwrun_calltxt(sector, domain, indicator, action)
    _dwrun_select(p, sector, domain, indicator, action, smode, sscripts, sshared, schosen, type)
    if (dbg) {
        dtxt = J(0, 1, "")
        for (i = 1; i <= rows(p.id); i++) {
            if (smode[i] != "") dtxt = dtxt \ (p.id[i] + " (" + smode[i] + ")")
        }
        printf("{txt}%s\n", _dwrun_esc("[cso_toolkit.dw_run:debug] selection: " + type + " | nodes: " + _dwrun_join(dtxt, ", ")))
    }
    st_local("calltxt", calltxt)
    st_local("seltype", type)
    st_local("checknote", note)
    sel = select(p.id, smode :!= "")
    st_local("SELN", strofreal(rows(sel)))
    for (i = 1; i <= rows(sel); i++) st_local("SEL" + strofreal(i), sel[i])
    wrk = _dwrun_g("teamsWrkData")
    if (action != "plan" & wrk == "") _dwrun_stop("teamsWrkData is not set, so nothing was run.", J(0, 1, ""), "the outputs in the plan are relative to the working-data root, dw_root wrk, which the project profile sets.", "run the project profile, which sets the global teamsWrkData for this session's mode, then call dw_run again.", 459)
    wrk = _dwrun_slash(wrk)
    st_local("wrk", wrk)

    if (action == "load") {
        r_out = r_codes = r_col = empty = J(0, 1, "")
        r_whole = J(0, 1, .)
        for (i = 1; i <= rows(p.id); i++) {
            if (smode[i] == "whole") {
                outs = select(p.c_output, p.c_node :== p.id[i])
                if (rows(outs) == 0) outs = select(p.i_output, p.i_node :== p.id[i])
                if (rows(outs) == 0 & sum((p.f_node :== p.id[i]) :& ((p.f_kind :== "steps") :| (p.f_kind :== "finish")))) empty = empty \ p.id[i]
                for (j = 1; j <= rows(outs); j++) _dwrun_want(r_out, r_codes, r_col, r_whole, outs[j], "", "INDICATOR")
            }
            else if (smode[i] == "codes") {
                for (j = 1; j <= rows(p.i_node); j++) {
                    if (p.i_node[j] == p.id[i] & anyof(_dwrun_words(schosen[i]), p.i_code[j])) _dwrun_want(r_out, r_codes, r_col, r_whole, p.i_output[j], "", "INDICATOR")
                }
                if (sshared[i] != "") {
                    for (j = 1; j <= rows(p.c_node); j++) {
                        if (p.c_node[j] != p.id[i]) continue
                        col = (p.c_icol[j] == "" ? "INDICATOR" : p.c_icol[j])
                        _dwrun_want(r_out, r_codes, r_col, r_whole, p.c_output[j], sshared[i], col)
                    }
                }
            }
        }
        if (rows(empty)) _dwrun_warn("RUN_OUTPUT_EMPTY", sprintf("The plan lists no output for %s, so nothing of %s was read.", _dwrun_join(empty, ", "), (rows(empty) > 1 ? "them" : "it")), "action(load) reads the outputs the plan lists: per-indicator outputs and the outputs of compare blocks.", "add a compare block with the outputs of the node to the plan.")
        if (rows(r_out) == 0) _dwrun_stop("The selection has no output in the plan to read.", J(0, 1, ""), "action(load) reads the outputs the plan lists: per-indicator outputs and the outputs of `compare:` blocks.", "add the outputs to the plan, or read the files with dw_use.", 198)
        st_local("LN", strofreal(rows(r_out)))
        for (i = 1; i <= rows(r_out); i++) {
            s = "L" + strofreal(i) + "_"
            st_local(s + "out", r_out[i])
            st_local(s + "codes", r_codes[i])
            st_local(s + "col", r_col[i])
            st_local(s + "whole", strofreal(r_whole[i]))
        }
        return
    }

    b = _dwrun_build(p, smode, sscripts, sshared, schosen)
    n = rows(b.node)

    // The steps the selection runs are Stata do-files.
    bad = J(0, 1, "")
    for (i = 1; i <= n; i++) {
        if (b.kind[i] == "compare") continue
        ext = strlower(pathsuffix(b.step[i]))
        if (ext == ".do") continue
        s = b.node[i] + ": " + (b.kind[i] == "indicator" ? "indicator " + b.code[i] : b.kind[i]) + ": " + b.step[i] + ": "
        if (ext == ".r") bad = bad \ (s + "an R script; R's dw_run() runs it, from the same plan")
        else bad = bad \ (s + "not a Stata do-file (.do)")
    }
    if (rows(bad)) _dwrun_stop(sprintf("%g step%s of the selection %s not %s, so nothing was run.", rows(bad), (rows(bad) > 1 ? "s" : ""), (rows(bad) > 1 ? "are" : "is"), (rows(bad) > 1 ? "Stata do-files" : "a Stata do-file")), "- " :+ bad, "the Stata dw_run runs .do steps only; a node whose steps are R scripts is run from R, by dw_run() with the same plan.", "run that node from R, or select only nodes whose steps are .do files.", 198)

    if (action == "plan") {
        if (v) {
            printf("{txt}%s\n", _dwrun_esc(sprintf("[cso_toolkit.dw_run] %s would run %g step(s), from %s; nothing was run:", calltxt, n, p.file)))
            w = 4
            for (i = 1; i <= n; i++) w = max((w, strlen(b.node[i])))
            k = 0
            for (i = 1; i <= n; i++) {
                printf("{txt}%s\n", _dwrun_esc(sprintf("  %3.0f  %s %s %s", i, b.node[i] + (w - strlen(b.node[i])) * " ", b.kind[i] + max((0, 9 - strlen(b.kind[i]))) * " ", _dwrun_row_txt(b, p, i))))
                if (b.kind[i] == "indicator" | b.kind[i] == "compare") k = 1
            }
            if (k) printf("{txt}  Every per-indicator output, and every output of a compare block, is logged and compared as the plan says.\n")
            for (i = 1; i <= rows(b.notes); i++) printf("{txt}%s\n", _dwrun_esc("  Note: " + b.notes[i]))
            if (note != "") printf("{txt}%s\n", _dwrun_esc("  Note: " + note))
        }
    }
    else if (_dwrun_g("dw_mode") == "producer") {
        // Producer mode: a code made by shared steps would leave a partial
        // file in the deposit.
        shared = at = loads = calls = J(0, 1, "")
        for (i = 1; i <= rows(p.id); i++) {
            if (sshared[i] == "") continue
            shared = shared \ _dwrun_words(sshared[i])
            at = at \ p.id[i]
            loads = loads \ sprintf("dw_run, %s indicator(%s) action(load)", _dwrun_node_call(p.id[i]), sshared[i])
            calls = calls \ ("dw_run, " + _dwrun_node_call(p.id[i]))
        }
        shared = _dwrun_uniq(shared)
        many = rows(shared) > 1
        if (rows(shared)) _dwrun_stop(sprintf("In producer mode, %s cannot be made on %s own: %s made by a node's shared steps; nothing was run.", _dwrun_join(shared, ", "), (many ? "their" : "its"), (many ? "they are" : "it is")), sprintf("made by the shared steps of %s", _dwrun_join(at, ", ")), "the filtered steps would write a file with only these codes over the full one in the canonical deposit.", sprintf("rerun %s in reviewer mode, which writes to the sandbox; read %s from the deposit, %s; or run the whole node, %s.", (many ? "them" : "it"), (many ? "them" : "it"), _dwrun_join(loads, " and "), _dwrun_join(calls, " and ")), 459)
    }

    st_local("N", strofreal(n))
    for (i = 1; i <= n; i++) {
        c = b.cmp[i]
        _dwrun_put(i, "node", b.node[i])
        _dwrun_put(i, "sector", b.sector[i])
        _dwrun_put(i, "parent", b.parent[i])
        _dwrun_put(i, "kind", b.kind[i])
        _dwrun_put(i, "step", b.step[i])
        _dwrun_put(i, "file", b.file[i])
        _dwrun_put(i, "code", b.code[i])
        _dwrun_put(i, "output", b.output[i])
        _dwrun_put(i, "inds", b.inds[i])
        _dwrun_put(i, "sd", b.sd[i])
        _dwrun_put(i, "af", strofreal(b.af[i]))
        _dwrun_put(i, "txt", _dwrun_row_txt(b, p, i))
        _dwrun_put(i, "hascmp", strofreal(c > 0))
        _dwrun_put(i, "report", "0")
        if (c > 0) {
            _dwrun_put(i, "ref", p.c_ref[c])
            _dwrun_put(i, "by", p.c_by[c])
            _dwrun_put(i, "vcols", p.c_vcols[c])
            _dwrun_put(i, "ncols", p.c_ncols[c])
            _dwrun_put(i, "tol", p.c_tol[c])
            _dwrun_put(i, "label", p.c_label[c])
            _dwrun_put(i, "icol", p.c_icol[c])
            _dwrun_put(i, "report", strofreal(p.c_report[c]))
            _dwrun_put(i, "unit", p.c_unit[c])
            _dwrun_put(i, "base", p.c_base[c])
            _dwrun_put(i, "basepat", p.c_basepat[c])
            _dwrun_put(i, "group", p.c_group[c])
            _dwrun_put(i, "levels", p.c_levels[c])
            _dwrun_put(i, "maxlines", p.c_maxlines[c])
            _dwrun_put(i, "refresh", p.c_refresh[c])
        }
    }
    st_local("NN", strofreal(rows(b.notes)))
    for (i = 1; i <= rows(b.notes); i++) st_local("note" + strofreal(i), b.notes[i])

    // The folders of the working data the run's nodes write to: each node's
    // sector, and the first folder of every output the plan lists for them.
    folders = J(0, 1, "")
    for (i = 1; i <= rows(p.id); i++) {
        if (smode[i] == "") continue
        folders = folders \ p.sector[i]
        outs = select(p.i_output, p.i_node :== p.id[i]) \ select(p.c_output, p.c_node :== p.id[i])
        for (j = 1; j <= rows(outs); j++) {
            s = subinstr(outs[j], char(92), "/")
            if (substr(s, 1, 2) == "./") s = substr(s, 3, .)
            folders = folders \ (strpos(s, "/") ? substr(s, 1, strpos(s, "/") - 1) : "_root")
        }
    }
    folders = sort(_dwrun_uniq(folders), 1)
    st_local("FN", strofreal(rows(folders)))
    for (i = 1; i <= rows(folders); i++) st_local("F" + strofreal(i), folders[i])
}

// action(load): one more output to read, whole or for some codes.
void _dwrun_want(string colvector r_out, string colvector r_codes, string colvector r_col, real colvector r_whole, string scalar output, string scalar codes, string scalar col)
{
    real colvector j
    j = _dwrun_si(r_out :== output)
    if (rows(j) == 0) {
        r_out = r_out \ output
        r_codes = r_codes \ codes
        r_col = r_col \ col
        r_whole = r_whole \ (codes == "")
        return
    }
    r_codes[j[1]] = _dwrun_join(_dwrun_uniq(_dwrun_words(r_codes[j[1]]) \ _dwrun_words(codes)), " ")
    if (codes == "") r_whole[j[1]] = 1
}

// ---------------------------------------------------------------- during a run

// Compound double quotes around a path, for a Stata command line.
string scalar _dwrun_cq(string scalar s)
{
    return(char(96) + char(34) + s + char(34) + char(39))
}

// The folder of this run under the records folder:
// <records>/<sector>/runs/<run>, or <records>/_all/runs/<run> for a run of
// more than one sector. <run> is the time the run began (UTC), the mode and
// the user; a name that exists gets _2, _3, ...
void _dwrun_folder()
{
    string scalar rec, mode, user, started, folder, stem, f
    string colvector secs
    real scalar i, k, n
    rec = st_local("recdir")
    mode = st_local("mode")
    if (mode == "") mode = "local"
    user = st_local("user")
    if (user == "") user = "unknown"
    started = st_local("started")
    if (started == "") {
        // No UTC clock: the local time, without a Z, so run.json does not
        // say it is UTC (#581). The folder's name keeps its form.
        started = strofreal(clock(st_global("c(current_date)") + " " + st_global("c(current_time)"), "DMYhms"), "%tcCCYY-NN-DD!THH:MM:SS")
        st_local("started", started)
    }
    secs = J(0, 1, "")
    n = strtoreal(st_local("SELN"))
    for (i = 1; i <= n; i++) {
        f = st_local("SEL" + strofreal(i))
        if (strpos(f, "/")) f = substr(f, 1, strpos(f, "/") - 1)
        secs = secs \ f
    }
    secs = _dwrun_uniq(secs)
    folder = (rows(secs) == 1 ? _dwrun_safe(secs[1]) : "_all")
    stem = subinstr(subinstr(substr(started, 1, 19), "-", ""), ":", "") + "Z_" + _dwrun_safe(mode) + "_" + _dwrun_safe(user)
    f = rec + "/" + folder + "/runs/" + stem
    k = 1
    while (direxists(f) | fileexists(f)) {
        k++
        f = rec + "/" + folder + "/runs/" + stem + "_" + strofreal(k)
    }
    st_local("run_dir", f)
}

// The log's file without a records folder: log_file(), or
// logs/dw_run_<branch>_<user>.txt in the root.
void _dwrun_logname()
{
    string scalar lf, root, br
    root = st_local("root")
    lf = st_local("log_file")
    if (lf != "") {
        st_local("logfile", (_dwrun_isabs(lf) ? _dwrun_slash(lf) : root + "/" + _dwrun_slash(lf)))
        return
    }
    br = st_local("br")
    st_local("logfile", root + "/logs/dw_run_" + _dwrun_safe(br == "" ? "nobranch" : br) + "_" + _dwrun_safe(st_local("user")) + ".txt")
}

// The lines a command printed before it stopped with r(rc), from a text log.
string colvector _dwrun_tail(string scalar log, real scalar rc)
{
    string colvector L, out
    real scalar i, j, first
    out = J(0, 1, "")
    if (!fileexists(log)) return(out)
    L = cat(log)
    j = 0
    first = 1
    for (i = 1; i <= rows(L); i++) {
        if (strtrim(L[i]) == sprintf("r(%g);", rc)) j = i
        if (i <= 8 & strpos(L[i], "opened on:")) first = i + 1
    }
    if (j == 0) j = rows(L) + 1
    for (i = max((first, j - 40)); i < j; i++) {
        if (strtrim(L[i]) != "") out = out \ L[i]
    }
    if (rows(out) > 20) out = out[(rows(out) - 19)::rows(out)]
    return(out)
}

// The message of a command that stopped: the toolkit's own line when it
// printed one, else the last line before the return code.
string scalar _dwrun_tail_msg(string scalar log, real scalar rc)
{
    string colvector t
    string scalar msg
    real scalar i
    t = _dwrun_tail(log, rc)
    msg = ""
    for (i = 1; i <= rows(t); i++) if (strpos(t[i], "[cso_toolkit.") & msg == "") msg = strtrim(t[i])
    if (msg == "" & rows(t)) msg = strtrim(t[rows(t)])
    if (msg == "") return(sprintf("return code %g", rc))
    return(msg + sprintf(" [r(%g)]", rc))
}

// A step failed: its message, on the console and in the log.
void _dwrun_step_failed()
{
    string colvector t
    string scalar msg, step
    real scalar rc, caught, i
    rc = strtoreal(st_local("rc"))
    caught = strtoreal(st_local("caught"))
    step = st_local("step")
    t = J(0, 1, "")
    if (caught) t = _dwrun_tail(st_local("steplog"), rc)
    msg = (caught ? _dwrun_tail_msg(st_local("steplog"), rc) : sprintf("return code %g", rc))
    st_local("stepmsg", msg)
    _dwrun_say(_dwrun_icon("err") + " Error in " + step + " | Message: " + msg, 1, 1)
    if (rows(t)) {
        _dwrun_say("   last lines of the step (most recent last):", 0, 0)
        for (i = 1; i <= rows(t); i++) _dwrun_say("     " + t[i], 0, 0)
        if (st_global("DW_RUN_LOG") != "" & st_local("on_error") == "continue") _dwrun_say("   the last lines of the step are in the run log", 0, 1)
    }
    else if (!caught) _dwrun_say("   the step closed the logs, so its last lines were not kept for the run log", 0, 1)
}

// An output the plan lists, logged: its path, its size and, for a .dta
// file, its observations and variables.
void _dwrun_say_output(string scalar path)
{
    real scalar fh, bytes
    string scalar dims
    bytes = .
    fh = _fopen(path, "r")
    if (fh >= 0) {
        fseek(fh, 0, 1)
        bytes = ftell(fh)
        fclose(fh)
    }
    dims = ""
    if (strlower(pathsuffix(path)) == ".dta") {
        if (_stata("quietly describe using " + _dwrun_cq(path), 1) == 0) dims = sprintf(" [%g x %g]", st_numscalar("r(N)"), st_numscalar("r(k)"))
    }
    _dwrun_say(sprintf("[cso_toolkit.dw_run] Output created: %s (%s bytes)%s", path, strtrim(strofreal(bytes, "%18.0fc")), dims), 0, 1)
}

// ---------------------------------------------------------------- the verdict

string colvector _dwrun_locals(string scalar pre, real scalar n, string scalar suf)
{
    string colvector x
    real scalar i
    x = J(n, 1, "")
    for (i = 1; i <= n; i++) x[i] = st_local(pre + strofreal(i) + suf)
    return(x)
}

// The verdict of each node and of the run: errors (a step failed), differs
// (a comparison found a difference), unverified (a comparison could not be
// made, an output was not compared, or nothing was logged or compared),
// clean. Printed, written to the log, and left in the caller's locals.
void _dwrun_verdict()
{
    real scalar N, NO, NC, NP, i, j, k, n_out, n_cmp, n_prob, n_diff, errors, producing, n_left, unverified, nv, any_as, nd, n_quiet, n_part, tot_left
    string colvector node, kind, output, status, o_node, o_path, c_node, c_path, c_label, p_node, p_path, ids, tried, per_ind, assembled, left, reason, mine, quiet, part, v_node, v_verdict, v_reason, difflab
    real colvector c_diff, st, v_out, v_cmp, v_left, v_diff, v_prob, v_err, v_unv
    string scalar wrk, id, verdict, left_txt, bar, s, w
    N = strtoreal(st_local("N"))
    NO = strtoreal(st_local("NO"))
    NC = strtoreal(st_local("NC"))
    NP = strtoreal(st_local("NP"))
    wrk = st_local("wrk")
    node = _dwrun_locals("R", N, "_node")
    kind = _dwrun_locals("R", N, "_kind")
    output = _dwrun_locals("R", N, "_output")
    status = _dwrun_locals("S", N, "_status")
    o_node = _dwrun_locals("O", NO, "_node")
    o_path = _dwrun_locals("O", NO, "_path")
    c_node = _dwrun_locals("C", NC, "_node")
    c_path = _dwrun_locals("C", NC, "_path")
    c_label = _dwrun_locals("C", NC, "_label")
    c_diff = strtoreal(_dwrun_locals("C", NC, "_diff"))
    p_node = _dwrun_locals("P", NP, "_node")
    p_path = _dwrun_locals("P", NP, "_path")
    ids = _dwrun_uniq(node \ o_node \ c_node \ p_node)
    v_node = v_verdict = v_reason = J(0, 1, "")
    v_out = v_cmp = v_left = v_diff = v_prob = v_err = v_unv = J(0, 1, .)
    for (i = 1; i <= rows(ids); i++) {
        id = ids[i]
        n_out = sum(o_node :== id)
        n_cmp = sum(c_node :== id)
        n_prob = sum(p_node :== id)
        n_diff = (NC ? sum((c_node :== id) :& (c_diff :== 1)) : 0)
        errors = 0
        producing = 0
        per_ind = assembled = J(0, 1, "")
        for (j = 1; j <= N; j++) {
            if (node[j] != id) continue
            if (status[j] == "error") errors = 1
            if (kind[j] != "setup" & status[j] != "skipped") producing = 1
            if (kind[j] == "indicator") per_ind = per_ind \ _dwrun_norm(wrk + "/" + output[j])
            if (kind[j] == "compare") assembled = assembled \ _dwrun_norm(wrk + "/" + output[j])
        }
        if (!producing & !errors & !(n_out + n_cmp + n_prob)) continue
        // Every output the node logged, and whether it was compared.
        tried = J(0, 1, "")
        for (j = 1; j <= NC; j++) if (c_node[j] == id) tried = tried \ _dwrun_norm(c_path[j])
        for (j = 1; j <= NP; j++) if (p_node[j] == id & p_path[j] != "") tried = tried \ _dwrun_norm(p_path[j])
        any_as = 0
        for (j = 1; j <= rows(assembled); j++) if (anyof(tried, assembled[j])) any_as = 1
        left = J(0, 1, "")
        for (j = 1; j <= NO; j++) {
            if (o_node[j] != id) continue
            s = _dwrun_norm(o_path[j])
            if (anyof(tried, s)) continue
            if (any_as & anyof(per_ind, s)) continue
            if (!anyof(left, o_path[j])) left = left \ o_path[j]
        }
        n_left = rows(left)
        left_txt = ""
        for (j = 1; j <= min((n_left, 3)); j++) left_txt = left_txt + (j > 1 ? ", " : "") + _dwrun_basename(left[j])
        if (n_left > 3) left_txt = left_txt + sprintf(" and %g more", n_left - 3)
        reason = J(0, 1, "")
        if (errors) reason = reason \ "a step failed"
        if (n_diff) reason = reason \ sprintf("%g comparison%s differ%s", n_diff, (n_diff > 1 ? "s" : ""), (n_diff > 1 ? "" : "s"))
        if (n_prob) reason = reason \ sprintf("%g could not be checked", n_prob)
        if (!n_out) reason = reason \ "logged no output"
        else if (!n_cmp) reason = reason \ "compared nothing"
        else if (n_left) reason = reason \ sprintf("%g output%s not compared: %s", n_left, (n_left > 1 ? "s" : ""), left_txt)
        unverified = (n_prob > 0 | n_out == 0 | n_cmp == 0 | n_left > 0)
        verdict = (errors ? "errors" : (n_diff ? "differs" : (unverified ? "unverified" : "clean")))
        v_node = v_node \ id
        v_verdict = v_verdict \ verdict
        v_reason = v_reason \ _dwrun_join(reason, "; ")
        v_out = v_out \ n_out
        v_cmp = v_cmp \ n_cmp
        v_left = v_left \ n_left
        v_diff = v_diff \ n_diff
        v_prob = v_prob \ n_prob
        v_err = v_err \ errors
        v_unv = v_unv \ unverified
    }
    nv = rows(v_node)
    errors = anyof(status, "error")
    if (errors) verdict = "errors"
    else if (nv ? sum(v_diff) > 0 : 0) verdict = "differs"
    else if (nv == 0) verdict = "unverified"
    else if (sum(v_unv) > 0) verdict = "unverified"
    else verdict = "clean"
    st_local("verdict", verdict)
    st_local("NV", strofreal(nv))
    for (i = 1; i <= nv; i++) {
        w = "V" + strofreal(i) + "_"
        st_local(w + "node", v_node[i])
        st_local(w + "verdict", v_verdict[i])
        st_local(w + "outputs", strofreal(v_out[i]))
        st_local(w + "comparisons", strofreal(v_cmp[i]))
        st_local(w + "uncompared", strofreal(v_left[i]))
        st_local(w + "differing", strofreal(v_diff[i]))
        st_local(w + "problems", strofreal(v_prob[i]))
        st_local(w + "errors", strofreal(v_err[i]))
        st_local(w + "unverified", strofreal(v_unv[i]))
        st_local(w + "reason", v_reason[i])
    }

    // The lines.
    nd = (NC ? sum(c_diff :== 1) : 0)
    st_local("n_differing", strofreal(nd))
    quiet = part = J(0, 1, "")
    tot_left = 0
    for (i = 1; i <= nv; i++) {
        if (v_verdict[i] == "unverified" & v_prob[i] == 0 & (v_out[i] == 0 | v_cmp[i] == 0)) quiet = quiet \ v_node[i]
        if (v_out[i] > 0 & v_cmp[i] > 0 & v_left[i] > 0) {
            part = part \ v_node[i]
            tot_left = tot_left + v_left[i]
        }
    }
    n_quiet = rows(quiet)
    n_part = rows(part)
    s = sprintf("Run summary: %g output(s) created, %g comparison(s) logged, %g DIFFERING from canonical; UNVERIFIED: %g comparison(s) failed or missing, %g output(s) not compared", NO, NC, nd, NP, tot_left)
    if (n_quiet) s = s + sprintf(", %g node(s) with no output or no comparison", n_quiet)
    else if (nv == 0) s = s + ", nothing was logged"
    _dwrun_say(s, 1, 1)
    if (strtrim(st_local("w_codes")) != "") _dwrun_say("Warnings with a code: " + _dwrun_tally(st_local("w_codes")), 1, 1)
    if (strtrim(st_local("n_codes")) != "") _dwrun_say("Notes with a code: " + _dwrun_tally(st_local("n_codes")), 1, 1)
    for (i = 1; i <= nv; i++) _dwrun_say(sprintf("   %s: %s (%g output(s), %g comparison(s)%s)", v_node[i], v_verdict[i], v_out[i], v_cmp[i], (v_reason[i] != "" ? "; " + v_reason[i] : "")), 1, 1)
    k = strtoreal(st_local("NN"))
    for (i = 1; i <= k; i++) _dwrun_say(_dwrun_icon("info") + " " + st_local("note" + strofreal(i)), 1, 1)
    if (verdict == "clean") {
        _dwrun_say(_dwrun_icon("clean") + " dw_run completed -- all outputs reproduce the canonical reference.", 1, 1)
        return
    }
    bar = 74 * "!"
    w = _dwrun_icon("warn")
    _dwrun_say(bar, 1, 1)
    if (errors) _dwrun_say(_dwrun_icon("err") + " dw_run completed WITH ERRORS -- see the messages above.", 1, 1)
    if (nd > 0) {
        _dwrun_say(sprintf("%s  %g output(s) DIFFER from the canonical reference -- reproducibility SIGNAL (not a crash).", w, nd), 1, 1)
        difflab = select(c_label, c_diff :== 1)
        _dwrun_say("   differing: " + _dwrun_join(difflab, ", "), 1, 1)
    }
    if (NP) _dwrun_say(sprintf("%s  %g output(s)/comparison(s) could NOT be evaluated (missing output / skipped or failed comparison) -- reproducibility UNVERIFIED.", w, NP), 1, 1)
    if (n_quiet) _dwrun_say(sprintf("%s  %g node(s) logged no output or compared nothing (%s) -- reproducibility UNVERIFIED.", w, n_quiet, _dwrun_join(quiet, ", ")), 1, 1)
    if (n_part) _dwrun_say(sprintf("%s  %g output(s) were logged but not compared (%s) -- reproducibility UNVERIFIED.", w, tot_left, _dwrun_join(part, ", ")), 1, 1)
    if (nv == 0) _dwrun_say(sprintf("%s  nothing was logged -- reproducibility UNVERIFIED.", w), 1, 1)
    _dwrun_say(sprintf("%s  See the flagged messages above and escalate to the sector lead.", w), 1, 1)
    _dwrun_say(bar, 1, 1)
}

// "FETCH_NEW FETCH_NEW FETCH_NO_RECORD" -> "FETCH_NEW 2, FETCH_NO_RECORD 1"
string scalar _dwrun_tally(string scalar codes)
{
    string colvector c, u
    real scalar i
    c = tokens(codes)'
    u = uniqrows(c)
    for (i = 1; i <= rows(u); i++) u[i] = u[i] + " " + strofreal(sum(c :== u[i]))
    return(_dwrun_join(u, ", "))
}

// ---------------------------------------------------------------- the record of a run

// Every file under a folder, relative, '/'-separated (dot files too).
string colvector _dwrun_walk(string scalar root, string scalar rel)
{
    string colvector out, f, d
    string scalar here
    real scalar i
    here = (rel == "" ? root : root + "/" + rel)
    out = J(0, 1, "")
    f = dir(here, "files", "*", 0)
    for (i = 1; i <= rows(f); i++) out = out \ (rel == "" ? f[i] : rel + "/" + f[i])
    d = dir(here, "dirs", "*", 0)
    for (i = 1; i <= rows(d); i++) {
        if (d[i] == "." | d[i] == "..") continue
        out = out \ _dwrun_walk(root, (rel == "" ? d[i] : rel + "/" + d[i]))
    }
    return(out)
}

real scalar _dwrun_copy(string scalar from, string scalar to)
{
    return(_stata("copy " + _dwrun_cq(from) + " " + _dwrun_cq(to) + ", replace", 1) == 0)
}

void _dwrun_rmtree(string scalar d)
{
    string colvector f
    real scalar i
    if (!direxists(d)) return
    f = dir(d, "files", "*", 0)
    for (i = 1; i <= rows(f); i++) (void) _unlink(d + "/" + f[i])
    f = dir(d, "dirs", "*", 0)
    for (i = 1; i <= rows(f); i++) if (f[i] != "." & f[i] != "..") _dwrun_rmtree(d + "/" + f[i])
    (void) _rmdir(d)
}

// Give a folder its final name: the operating system's own rename, then
// Java's (Stata 17 and later) where the shell is not allowed.
real scalar _dwrun_rename(string scalar from, string scalar to)
{
    string scalar cmd
    // A folder of that name is there (another run copied it meanwhile): the
    // shell's move would put this one inside it. Nothing is moved.
    if (direxists(to) | fileexists(to)) return(0)
    if (st_global("c(os)") == "Windows") cmd = "move " + char(34) + subinstr(from, "/", char(92)) + char(34) + " " + char(34) + subinstr(to, "/", char(92)) + char(34)
    else cmd = "mv " + char(34) + from + char(34) + " " + char(34) + to + char(34)
    (void) _stata("quietly _dw_shell, cmd(" + cmd + ")", 1)
    if (direxists(to) & !direxists(from)) return(1)
    if (st_numscalar("c(stata_version)") >= 17) {
        st_local("__dwrun_from", from)
        st_local("__dwrun_to", to)
        (void) _stata("java: new java.io.File(com.stata.sfi.Macro.getLocal(" + char(34) + "__dwrun_from" + char(34) + ")).renameTo(new java.io.File(com.stata.sfi.Macro.getLocal(" + char(34) + "__dwrun_to" + char(34) + ")));", 1)
    }
    return(direxists(to) & !direxists(from))
}

string scalar _dwrun_js(string scalar s)
{
    string scalar t
    t = subinstr(s, char(92), char(92) + char(92))
    t = subinstr(t, char(34), char(92) + char(34))
    t = subinstr(t, char(10), char(92) + "n")
    t = subinstr(t, char(13), char(92) + "r")
    t = subinstr(t, char(9), char(92) + "t")
    return(char(34) + t + char(34))
}

string scalar _dwrun_jnull(string scalar s)
{
    return(s == "" ? "null" : _dwrun_js(s))
}

// A JSON list of text, one element a line, as jsonlite writes a list.
string colvector _dwrun_jlist(string scalar key, string colvector x, real scalar last)
{
    string colvector out
    real scalar i
    if (rows(x) == 0) return("  " + _dwrun_js(key) + ": []" + (last ? "" : ","))
    out = "  " + _dwrun_js(key) + ": ["
    for (i = 1; i <= rows(x); i++) out = out \ ("    " + _dwrun_js(x[i]) + (i < rows(x) ? "," : ""))
    return(out \ ("  ]" + (last ? "" : ",")))
}

real scalar _dwrun_true(string scalar s)
{
    return(anyof(("1", "true", "yes", "on", "t"), strlower(strtrim(s))))
}

real scalar _dwrun_false(string scalar s)
{
    return(anyof(("0", "false", "no", "off", "f"), strlower(strtrim(s))))
}

// Close a run's folder: the current records of each folder of the working
// data (manifest.yml, review.yml, produced.yml, the reports), run.json, and the copies in the shared
// stores. finished 0: the run stopped at a step (verdict STOPPED).
void _dwrun_records(real scalar finished)
{
    string scalar dir, rec, from, fin, s, w, sha, mode, user
    string colvector folders, L, files, nodes, obj
    real scalar i, j, k, n, fh, v, NV, N
    string rowvector two
    dir = st_local("run_dir")
    rec = st_local("recdir")
    v = strtoreal(st_local("v"))
    n = strtoreal(st_local("FN"))
    folders = _dwrun_locals("F", n, "")
    two = ("manifest.yml", "review.yml", "reads.yml", "produced.yml", "report_producer.md", "report_reviewer.md")
    for (i = 1; i <= rows(folders); i++) {
        for (j = 1; j <= cols(two); j++) {
            from = rec + "/" + folders[i] + "/" + two[j]
            if (!fileexists(from)) continue
            (void) _dwrun_mkdirs(dir + "/records/" + folders[i])
            (void) _dwrun_copy(from, dir + "/records/" + folders[i] + "/" + two[j])
        }
    }
    fin = ""
    if (_stata("quietly _dw_utc", 1) == 0) fin = st_global("r(now)")
    if (fin == "") fin = strofreal(clock(st_global("c(current_date)") + " " + st_global("c(current_time)"), "DMYhms"), "%tcCCYY-NN-DD!THH:MM:SS")
    mode = st_local("mode")
    if (mode == "") mode = "local"
    user = st_local("user")
    (void) _stata("quietly dw_toolkit_version", 1)
    s = st_global("r(version)")
    nodes = _dwrun_locals("SEL", strtoreal(st_local("SELN")), "")
    L = "{"
    L = L \ ("  " + _dwrun_js("format") + ": " + _dwrun_js("dw_run.record/1") + ",")
    L = L \ ("  " + _dwrun_js("run") + ": " + _dwrun_js(_dwrun_basename(dir)) + ",")
    L = L \ ("  " + _dwrun_js("started") + ": " + _dwrun_js(_dwrun_iso(st_local("started"))) + ",")
    L = L \ ("  " + _dwrun_js("finished") + ": " + _dwrun_js(_dwrun_iso(fin)) + ",")
    L = L \ ("  " + _dwrun_js("call") + ": " + _dwrun_js(st_local("calltxt")) + ",")
    L = L \ _dwrun_jlist("nodes", nodes, 0)
    L = L \ _dwrun_jlist("folders", folders, 0)
    L = L \ ("  " + _dwrun_js("mode") + ": " + _dwrun_js(mode) + ",")
    L = L \ ("  " + _dwrun_js("user") + ": " + _dwrun_js(user) + ",")
    L = L \ ("  " + _dwrun_js("branch") + ": " + _dwrun_jnull(st_local("br")) + ",")
    L = L \ ("  " + _dwrun_js("commit") + ": " + _dwrun_jnull(st_local("cm")) + ",")
    L = L \ ("  " + _dwrun_js("toolkit") + ": " + _dwrun_js(s) + ",")
    L = L \ ("  " + _dwrun_js("verdict") + ": " + _dwrun_js(finished ? st_local("verdict") : "STOPPED") + ",")
    NV = (finished ? strtoreal(st_local("NV")) : 0)
    if (NV == 0) L = L \ ("  " + _dwrun_js("node_verdicts") + ": [],")
    else {
        L = L \ ("  " + _dwrun_js("node_verdicts") + ": [")
        for (i = 1; i <= NV; i++) {
            w = "V" + strofreal(i) + "_"
            obj = "    {"
            obj = obj \ ("      " + _dwrun_js("node") + ": " + _dwrun_js(st_local(w + "node")) + ",")
            obj = obj \ ("      " + _dwrun_js("verdict") + ": " + _dwrun_js(st_local(w + "verdict")) + ",")
            obj = obj \ ("      " + _dwrun_js("outputs") + ": " + st_local(w + "outputs") + ",")
            obj = obj \ ("      " + _dwrun_js("comparisons") + ": " + st_local(w + "comparisons") + ",")
            obj = obj \ ("      " + _dwrun_js("uncompared") + ": " + st_local(w + "uncompared") + ",")
            obj = obj \ ("      " + _dwrun_js("exempt") + ": 0,")
            obj = obj \ ("      " + _dwrun_js("differing") + ": " + st_local(w + "differing") + ",")
            obj = obj \ ("      " + _dwrun_js("problems") + ": " + st_local(w + "problems") + ",")
            obj = obj \ ("      " + _dwrun_js("errors") + ": " + (st_local(w + "errors") == "1" ? "true" : "false") + ",")
            obj = obj \ ("      " + _dwrun_js("unverified") + ": " + (st_local(w + "unverified") == "1" ? "true" : "false") + ",")
            obj = obj \ ("      " + _dwrun_js("reason") + ": " + _dwrun_js(st_local(w + "reason")))
            obj = obj \ ("    }" + (i < NV ? "," : ""))
            L = L \ obj
        }
        L = L \ "  ],"
    }
    N = (finished ? strtoreal(st_local("N")) : 0)
    if (N == 0) L = L \ ("  " + _dwrun_js("steps") + ": [],")
    else {
        L = L \ ("  " + _dwrun_js("steps") + ": [")
        for (i = 1; i <= N; i++) {
            w = strofreal(i)
            s = st_local("S" + w + "_dur")
            if (s == "" | st_local("S" + w + "_status") == "skipped") s = "null"
            else {
                s = strtrim(strofreal(strtoreal(s), "%12.1f"))
                if (substr(s, strlen(s) - 1, 2) == ".0") s = substr(s, 1, strlen(s) - 2)
            }
            obj = "    {"
            obj = obj \ ("      " + _dwrun_js("order") + ": " + w + ",")
            obj = obj \ ("      " + _dwrun_js("node") + ": " + _dwrun_js(st_local("R" + w + "_node")) + ",")
            obj = obj \ ("      " + _dwrun_js("kind") + ": " + _dwrun_js(st_local("R" + w + "_kind")) + ",")
            obj = obj \ ("      " + _dwrun_js("step") + ": " + _dwrun_js(st_local("R" + w + "_step")) + ",")
            obj = obj \ ("      " + _dwrun_js("status") + ": " + _dwrun_js(st_local("S" + w + "_status")) + ",")
            obj = obj \ ("      " + _dwrun_js("duration_s") + ": " + s)
            obj = obj \ ("    }" + (i < N ? "," : ""))
            L = L \ obj
        }
        L = L \ "  ],"
    }
    // The files the run read and fetched, a line of JSON each (_dw_run_list).
    for (k = 1; k <= 2; k++) {
        s = (k == 1 ? "inputs" : "fetches")
        obj = J(0, 1, "")
        if (fileexists(dir + "/" + s + ".jsonl")) obj = cat(dir + "/" + s + ".jsonl")
        if (rows(obj)) obj = select(obj, (substr(strtrim(obj), 1, 1) :== "{") :& (substr(strtrim(obj), -1, 1) :== "}"))
        if (length(obj) == 0) L = L \ ("  " + _dwrun_js(s) + ": [],")
        else {
            L = L \ ("  " + _dwrun_js(s) + ": [")
            for (i = 1; i <= rows(obj); i++) L = L \ ("    " + obj[i] + (i < rows(obj) ? "," : ""))
            L = L \ "  ],"
        }
    }
    files = _dwrun_walk(dir, "")
    if (rows(files)) files = sort(select(files, files :!= "run.json"), 1)
    if (rows(files) == 0) L = L \ ("  " + _dwrun_js("files") + ": []")
    else {
        L = L \ ("  " + _dwrun_js("files") + ": [")
        for (i = 1; i <= rows(files); i++) {
            sha = ""
            if (_stata("quietly _dw_sha256 using " + _dwrun_cq(dir + "/" + files[i]), 1) == 0) sha = strlower(st_global("r(sha256)"))
            obj = "    {"
            obj = obj \ ("      " + _dwrun_js("file") + ": " + _dwrun_js(files[i]) + ",")
            obj = obj \ ("      " + _dwrun_js("sha256") + ": " + _dwrun_jnull(sha))
            obj = obj \ ("    }" + (i < rows(files) ? "," : ""))
            L = L \ obj
        }
        L = L \ "  ]"
    }
    L = L \ "}"
    fh = fopen(dir + "/run.json", "w")
    for (i = 1; i <= rows(L); i++) fwrite(fh, L[i] + char(10))
    fclose(fh)
    if (v) printf("{txt}%s\n", _dwrun_esc("[cso_toolkit.dw_run] Run record: " + dir))
    _dwrun_mirror(rec, dir, st_local("mode") == "producer", folders, v)
}

// A time for run.json: UTC (from _dw_utc) ends in Z; the
// local time of the fallback has no zone, as ISO 8601 writes a local time
// (#581).
string scalar _dwrun_iso(string scalar t)
{
    return(substr(t, 1, 19) + (substr(t, 20, 1) == "Z" ? "Z" : ""))
}

// A finished run: its run.json parses, with the time it finished. One cut
// short by a crash does not, so that run is not copied to the stores,
// where it would stay for good (#581).
real scalar _dwrun_done(string scalar f)
{
    if (!fileexists(f)) return(0)
    if (_stata("quietly _dw_json using " + _dwrun_cq(f) + ", keys(finished)", 1)) return(0)
    return(st_numscalar("r(ok)") == 1 & st_global("r(t1)") == "string" & st_global("r(v1)") != "")
}

// Put a file in place of another in one step: the operating system's
// move, then Java's (Stata 17 and later) where the shell is not allowed,
// so a reader never finds the file half written (#581). 1 when it moved.
real scalar _dwrun_replace(string scalar from, string scalar to)
{
    string scalar cmd, q
    if (st_global("DW_TEST_NOREPLACE") != "") return(0)
    q = char(34)
    if (st_global("c(os)") == "Windows") cmd = "move /Y " + q + subinstr(from, "/", char(92)) + q + " " + q + subinstr(to, "/", char(92)) + q
    else cmd = "mv -f " + q + from + q + " " + q + to + q
    (void) _stata("quietly _dw_shell, cmd(" + cmd + ")", 1)
    if (!fileexists(from)) return(fileexists(to))
    if (st_numscalar("c(stata_version)") >= 17) {
        st_local("__dwrun_from", from)
        st_local("__dwrun_to", to)
        (void) _stata("java: java.nio.file.Files.move(java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal(" + q + "__dwrun_from" + q + ")), java.nio.file.Paths.get(com.stata.sfi.Macro.getLocal(" + q + "__dwrun_to" + q + ")), java.nio.file.StandardCopyOption.REPLACE_EXISTING);", 1)
    }
    return(!fileexists(from) & fileexists(to))
}

// Copy the folders of finished runs to the shared stores. Add-only: a
// run's folder is copied to a store that does not have it, and never into
// one that does. Every finished producer run of the same sector that a
// store lacks is copied, so a store that could not be reached is brought up
// to date by the next run that reaches it. The run also copies the
// manifest.yml of each folder of the working data it writes to, in place of
// the store's copy: under another name first, then moved, so the store
// never holds half a manifest. A reviewer's run copies nothing: dw_save writes nothing to
// the stores in reviewer mode (decided in the review of #575). A copy that
// fails is said and stops nothing.
void _dwrun_mirror(string scalar rec, string scalar rdir, real scalar producer, string colvector folders, real scalar v)
{
    string scalar root, rn, dn, rel, sector, local_runs, dest, tmp, errmsg, from, to
    string colvector names, roots, done, have, runs, files
    real scalar m, i, j, n
    if (_dwrun_false(st_global("dw_records_mirror"))) return
    if (!producer) return
    root = st_local("root")
    rn = _dwrun_norm(root)
    dn = _dwrun_norm(rec)
    if (substr(dn, 1, strlen(rn) + 1) != rn + "/") return
    rel = substr(_dwrun_dots(rec), strlen(_dwrun_dots(root)) + 2, .)
    names = roots = J(0, 1, "")
    if (_dwrun_g("teamsFolderCanonical") != "") {
        names = names \ "teams"
        roots = roots \ _dwrun_slash(_dwrun_g("teamsFolderCanonical"))
    }
    if (_dwrun_true(st_global("dw_z_available")) & _dwrun_g("dwZDrive") != "") {
        names = names \ "z"
        roots = roots \ _dwrun_slash(_dwrun_g("dwZDrive"))
    }
    sector = _dwrun_basename(_dwrun_dirname(_dwrun_dirname(rdir)))
    local_runs = rec + "/" + sector + "/runs"
    runs = dir(local_runs, "dirs", "*", 0)
    done = J(0, 1, "")
    for (i = 1; i <= rows(runs); i++) {
        // a producer's runs only: never a reviewer's run made on this machine
        if (regexm(runs[i], "^[0-9]+T[0-9]+Z_producer_")) {
            if (_dwrun_done(local_runs + "/" + runs[i] + "/run.json")) done = done \ runs[i]
        }
    }
    done = sort(done, 1)
    for (m = 1; m <= rows(roots); m++) {
        if (_dwrun_norm(roots[m]) == rn) continue
        dest = roots[m] + "/" + rel + "/" + sector + "/runs"
        errmsg = ""
        n = 0
        if (!_dwrun_mkdirs(dest)) errmsg = "the folder could not be made"
        else {
            have = dir(dest, "dirs", "*", 0) \ dir(dest, "files", "*", 0)
            for (i = 1; i <= rows(done); i++) {
                if (anyof(have, done[i])) continue
                // Under another name first, so a copy that stops half way
                // is not taken for a run's folder.
                tmp = dest + "/." + done[i] + ".copying"
                _dwrun_rmtree(tmp)
                (void) _mkdir(tmp, 1)
                files = _dwrun_walk(local_runs + "/" + done[i], "")
                for (j = 1; j <= rows(files); j++) {
                    (void) _dwrun_mkdirs(_dwrun_dirname(tmp + "/" + files[j]))
                    if (!_dwrun_copy(local_runs + "/" + done[i] + "/" + files[j], tmp + "/" + files[j])) {
                        errmsg = "could not copy " + files[j]
                        break
                    }
                }
                if (errmsg == "") {
                    // $DW_TEST_RACE (tests only): another run copies this
                    // run's folder between the listing and the rename.
                    if (st_global("DW_TEST_RACE") != "") (void) _dwrun_mkdirs(dest + "/" + done[i])
                    if (!_dwrun_rename(tmp, dest + "/" + done[i])) {
                        _dwrun_rmtree(tmp)
                        // Another run copied it meanwhile: the store has it.
                        if (direxists(dest + "/" + done[i])) continue
                        errmsg = "could not name the copy of " + done[i]
                    }
                }
                else _dwrun_rmtree(tmp)
                if (errmsg != "") break
                n++
            }
            if (errmsg == "" & producer) {
                for (i = 1; i <= rows(folders); i++) {
                    from = rec + "/" + folders[i] + "/manifest.yml"
                    if (!fileexists(from)) continue
                    (void) _dwrun_mkdirs(roots[m] + "/" + rel + "/" + folders[i])
                    to = roots[m] + "/" + rel + "/" + folders[i] + "/manifest.yml"
                    tmp = roots[m] + "/" + rel + "/" + folders[i] + "/." + _dwrun_basename(rdir) + ".manifest.copying"
                    if (!_dwrun_copy(from, tmp)) errmsg = "could not copy the manifest of " + folders[i]
                    else if (!_dwrun_replace(tmp, to)) errmsg = "could not copy the manifest of " + folders[i]
                    if (errmsg != "") {
                        if (fileexists(tmp)) (void) _unlink(tmp)
                        break
                    }
                }
            }
        }
        if (errmsg != "") printf("{txt}%s\n", _dwrun_esc("[cso_toolkit.dw_run] Run record NOT copied to " + names[m] + " (" + dest + "): " + errmsg + ". The next run that reaches it copies it."))
        else if (n > 0 & v) printf("{txt}%s\n", _dwrun_esc("[cso_toolkit.dw_run] Run record copied to " + names[m] + ": " + dest + (n > 1 ? sprintf(" (%g runs)", n) : "")))
    }
}

end
