*! version 1.0 26DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_run_indicators -- the indicator codes a run asks a step for (#462).
*
* The Stata sibling of R's dw_run_indicators(). For a step that dw_run
* runs: the codes it is asked to make, so that a step that supports it
* keeps only those rows. A node says in the plan that its steps do this
* (selects: indicators).
*
*   dw_run_indicators [, verbose debug]
*
*   r(indicators): the codes, separated by spaces; empty for every code
*   r(n):          how many (0 for every code)
*
* Inside a run: the codes selected for the node that is running (empty
* when the whole node runs); while a per-indicator script runs, that
* script's own code. Outside a run: empty, so a step run by hand makes
* everything, and never a partial file from a selection left behind.
*
* dw_run keeps the selection in the globals DW_RUN_ACTIVE, DW_RUN_NODE and
* DW_RUN_INDICATORS while a step runs, and drops them when it ends.

cap program drop dw_run_indicators
program define dw_run_indicators, rclass
    version 16
    syntax [, VERbose DEBUG]

    local d = ("$dw_debug" == "1") | ("`debug'" != "")
    if "$DW_RUN_ACTIVE" != "1" | `"$DW_RUN_NODE"' == "" {
        if `d' di as text "[cso_toolkit.dw_run_indicators:debug] not in a dw_run step: every code"
        return scalar n = 0
        return local indicators ""
        exit
    }
    local codes `"$DW_RUN_INDICATORS"'
    local codes : list retokenize codes
    if `d' di as text `"[cso_toolkit.dw_run_indicators:debug] node $DW_RUN_NODE: `=cond(`"`codes'"' == "", "every code", `"`codes'"')'"'
    return scalar n = `: word count `codes''
    return local indicators `"`codes'"'
end
