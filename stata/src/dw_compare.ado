*! version 1.5 06DEC2026 cso-toolkit cso-toolkit@unicef.org
*! v1.5: returns r(n_changed_rows), the common rows with at least one
*!       changed value, as R and Python count them; r(n_changed) stays the
*!       changed cells. Strings are compared as in R and Python: trimmed,
*!       with "", "NA", "N/A", "NULL" and "." read as one value.
*! v1.4: an empty side is compared with a warning, as in R and Python: an
*!       empty reference is a first deposit (every current row added), an
*!       empty current reports every reference row removed.
*! v1.3: compares the columns common to both files, as the help says (a
*!       column on one side only stopped with r(111)), returned as
*!       r(col_only_ref) / r(col_only_cur); report() writes the paths and
*!       idvars (they were blank); every refusal has the envelope, and an
*!       id variable missing on one side is named (it read "not unique").
*! v1.2: stops when current() and reference() are the same file (#111).
*! v1.1: `} else {` on one line stopped every call ("code follows on the
*!       same line as close brace"); found by the parity certificate (#190).
*! Author: João Pedro Azevedo (port); original by Kristoffer Bjärkefur

* dw_compare — Stata sibling of the R dw_compare() helper.
*
* Compare two Stata datasets on a declared id key, classify each value
* column as identical / numerically-equivalent (within `tol()`) /
* differs, and report:
*   - added rows (present in `current`, missing in `reference`)
*   - removed rows (present in `reference`, missing in `current`)
*   - changed rows (id present in both; at least one value differs), and
*     the changed cells across them
*
* Tolerates different row counts, no sorting required.
*
* Ported from the World Bank EduAnalyticsToolkit `edukit_comparefiles`
* / `comparefiles` family (Author: Kristoffer Bjärkefur). The
* upstream command is 562 lines and emits a rich Markdown report; this
* port keeps the core diff logic and adds an optional Markdown summary
* via `report()`. For the rich markdown report (per-row diff tables,
* wiggle room, varlist length controls), continue to use the upstream
* {bf:comparefiles} command directly — this helper is sized for the
* cso-toolkit IO contract, not for full editorial diffs.

cap program drop dw_compare
program define   dw_compare, rclass

    syntax , CURrent(string) REFerence(string) IDvars(string) ///
        [ VALuevars(string) TOL(real 1e-8) REPort(string) LABel(string) ]

    *----------------------------------------------------------
    * 1. Validate inputs
    *----------------------------------------------------------
    foreach side in current reference {
        local f ``side''
        if substr("`f'", -4, .) != ".dta" local f "`f'.dta"
        cap confirm file "`f'"
        if _rc {
            noi di as error "{phang}[cso_toolkit.dw_compare] File not found (`side'): `f'{p_end}"
            noi di as error "{phang}  Fix: check the path; a name without .dta gets it added.{p_end}"
            error 601
        }
        local `side'_path "`f'"
    }
    * One file on both sides can only report "no change" (#111). Stata reads
    * the paths as given (no reviewer remap), so a literal match is the case.
    local nc = lower(subinstr("`current_path'", "\", "/", .))
    local nr = lower(subinstr("`reference_path'", "\", "/", .))
    if "`nc'" == "`nr'" {
        noi di as error "{phang}[cso_toolkit.dw_compare] current() and reference() are the same file, so the comparison would report no change whatever the data: `current_path'.{p_end}"
        noi di as error "{phang}  Fix: point current() at the new output and reference() at the deposited one.{p_end}"
        error 198
    }
    if "`label'" == "" local label "dw_compare"

    * The columns of each side, read without loading the data.
    quietly describe using "`current_path'", varlist
    local cur_vars `r(varlist)'
    quietly describe using "`reference_path'", varlist
    local ref_vars `r(varlist)'
    local col_only_ref : list ref_vars - cur_vars
    local col_only_cur : list cur_vars - ref_vars

    *----------------------------------------------------------
    * 2. Load reference, rename value-columns with _ref suffix
    *----------------------------------------------------------
    preserve

    quietly use "`reference_path'", clear
    * Every id variable must be in both files (abbreviations are expanded
    * against the reference, as before).
    capture unab ids : `idvars'
    if _rc {
        local missing_ids "`idvars'"
        local side reference
        local cols "`ref_vars'"
    }
    else {
        local idvars `ids'
        local missing_ids : list idvars - cur_vars
        local side current
        local cols "`cur_vars'"
    }
    if "`missing_ids'" != "" {
        noi di as error "{phang}[cso_toolkit.dw_compare] idvars() [`missing_ids'] not found in `side'. Its columns: `cols'.{p_end}"
        noi di as error "{phang}  Fix: pass id variables that are in both files.{p_end}"
        restore
        error 198
    }
    capture isid `idvars'
    if _rc {
        local saved_rc = _rc
        noi di as error "{phang}[cso_toolkit.dw_compare] idvars [`idvars'] do not uniquely identify reference.{p_end}"
        noi di as error "{phang}  Fix: add the variables that make a row unique to idvars(), or remove the duplicate rows.{p_end}"
        restore
        error `saved_rc'
    }
    quietly count
    local n_ref = r(N)

    * If valuevars not specified, default to every column in both files
    * other than idvars; a column on one side only is listed, not compared.
    if "`valuevars'" == "" {
        local common : list ref_vars & cur_vars
        local valuevars : list common - idvars
    }
    else {
        capture unab vals : `valuevars'
        if _rc {
            local missing_vals "`valuevars'"
            local side reference
            local cols "`ref_vars'"
        }
        else {
            local valuevars `vals'
            local missing_vals : list valuevars - cur_vars
            local side current
            local cols "`cur_vars'"
        }
        if "`missing_vals'" != "" {
            noi di as error "{phang}[cso_toolkit.dw_compare] valuevars() [`missing_vals'] not found in `side'. Its columns: `cols'.{p_end}"
            noi di as error "{phang}  Fix: pass value columns that are in both files, or omit valuevars() to compare every column they share.{p_end}"
            restore
            error 198
        }
    }
    if "`valuevars'" == "" {
        noi di as error "{phang}[cso_toolkit.dw_compare] No value columns to compare: the files share only idvars [`idvars'].{p_end}"
        noi di as error "{phang}  Fix: check that both files hold the value columns, or pass them in valuevars().{p_end}"
        restore
        error 198
    }

    quietly keep `idvars' `valuevars'
    foreach v of varlist `valuevars' {
        quietly rename `v' `v'_ref
    }

    tempfile ref_tmp
    quietly save "`ref_tmp'"

    *----------------------------------------------------------
    * 3. Load current, merge against reference
    *----------------------------------------------------------
    quietly use "`current_path'", clear
    capture isid `idvars'
    if _rc {
        local saved_rc = _rc
        noi di as error "{phang}[cso_toolkit.dw_compare] idvars [`idvars'] do not uniquely identify current.{p_end}"
        noi di as error "{phang}  Fix: add the variables that make a row unique to idvars(), or remove the duplicate rows.{p_end}"
        restore
        error `saved_rc'
    }
    quietly count
    local n_cur = r(N)
    quietly keep `idvars' `valuevars'

    quietly merge 1:1 `idvars' using "`ref_tmp'"

    quietly count if _merge == 1
    local n_added = r(N)
    quietly count if _merge == 2
    local n_removed = r(N)
    quietly count if _merge == 3
    local n_common = r(N)

    *----------------------------------------------------------
    * 4. Per-column classification on _merge == 3
    * (computed once here; stashed in `_dwcmp_<v>' locals and reused
    * by the Markdown branch below so the comparison rules live in
    * exactly one place).
    *----------------------------------------------------------
    * A row counts as changed when any of its value columns differs, as R
    * and Python count it (step 4, decision 7,
    * docs/qa-audit-2026-12-05/decisions.md).
    local n_changed_total = 0
    local col_changed
    local col_identical
    tempvar row_changed cell_diff norm_cur norm_ref
    quietly gen byte `row_changed' = 0
    foreach v of local valuevars {
        local n_diff = 0
        capture confirm numeric variable `v'
        if !_rc {
            * Numeric: tolerance-aware compare
            quietly gen byte `cell_diff' = _merge == 3 & ///
                ( (missing(`v') != missing(`v'_ref)) ///
                  | (!missing(`v') & !missing(`v'_ref) & abs(`v' - `v'_ref) > `tol') )
        }
        else {
            * String: trimmed, and the missing-equivalents "", "NA", "N/A",
            * "NULL" and "." read as one value, as in R and Python.
            quietly gen `norm_cur' = ustrtrim(`v')
            quietly gen `norm_ref' = ustrtrim(`v'_ref)
            foreach z in norm_cur norm_ref {
                quietly replace ``z'' = "" if ``z'' == "NA" | ``z'' == "N/A" ///
                    | ``z'' == "NULL" | ``z'' == "."
            }
            quietly gen byte `cell_diff' = _merge == 3 & `norm_cur' != `norm_ref'
            drop `norm_cur' `norm_ref'
        }
        quietly count if `cell_diff'
        local n_diff = r(N)
        quietly replace `row_changed' = 1 if `cell_diff'
        drop `cell_diff'
        local _dwcmp_`v' = `n_diff'
        if `n_diff' > 0 {
            local col_changed `"`col_changed' `v'(`n_diff')"'
            local n_changed_total = `n_changed_total' + `n_diff'
        }
        else {
            local col_identical `"`col_identical' `v'"'
        }
    }
    quietly count if `row_changed'
    local n_changed_rows = r(N)

    * An empty side makes added / removed a mass delta (all added or all
    * removed): say so, as R and Python warn (step 4, decision 6,
    * docs/qa-audit-2026-12-05/decisions.md). A missing file stops (601).
    if `n_ref' == 0 {
        noi di as text "{phang}[cso_toolkit.dw_compare] Warning: reference is empty -- treating it as a first deposit: every current row reports as added.{p_end}"
        noi di as text "{phang}  Fix: expected on a first deposit; otherwise check that reference() holds the deposited data.{p_end}"
    }
    if `n_cur' == 0 {
        noi di as text "{phang}[cso_toolkit.dw_compare] Warning: current is empty -- every reference row reports as removed.{p_end}"
        noi di as text "{phang}  Fix: check that the step that writes current() produced data.{p_end}"
    }

    *----------------------------------------------------------
    * 5. Console summary
    *----------------------------------------------------------
    noi di ""
    noi di as txt "{hline 60}"
    noi di as txt "dw_compare [{result:`label'}]"
    noi di as txt "{hline 60}"
    noi di as txt "  reference : `reference_path' (`n_ref' rows)"
    noi di as txt "  current   : `current_path' (`n_cur' rows)"
    noi di as txt "  idvars    : `idvars'"
    noi di as txt "  tolerance : `tol' (numeric columns)"
    noi di ""
    noi di as txt "  added     (in current, not reference): {result:`n_added'}"
    noi di as txt "  removed   (in reference, not current): {result:`n_removed'}"
    noi di as txt "  common rows                          : {result:`n_common'}"
    noi di as txt "  changed rows (across common rows)    : {result:`n_changed_rows'}"
    noi di as txt "  changed cells (across common rows)   : {result:`n_changed_total'}"
    if `"`col_changed'"' != "" {
        noi di as txt "  columns differing (n_diff)           :`col_changed'"
    }
    if `"`col_identical'"' != "" {
        noi di as txt "  columns identical                    :`col_identical'"
    }
    if "`col_only_ref'" != "" {
        noi di as txt "  columns only in reference : `col_only_ref'"
    }
    if "`col_only_cur'" != "" {
        noi di as txt "  columns only in current   : `col_only_cur'"
    }
    noi di as txt "{hline 60}"

    *----------------------------------------------------------
    * 6. Optional Markdown report
    *----------------------------------------------------------
    if "`report'" != "" {
        tempname mh
        file open `mh' using "`report'", write text replace
        file write `mh' "# dw_compare report — `label'" _n _n
        * Paths and idvars in Markdown code spans (char 96 is the backtick).
        file write `mh' "- Reference: " _char(96) "`reference_path'" _char(96) _n
        file write `mh' "- Current  : " _char(96) "`current_path'" _char(96) _n
        file write `mh' "- ID vars  : " _char(96) "`idvars'" _char(96) _n
        file write `mh' "- Tolerance: `tol' (numeric)" _n _n
        file write `mh' "## Row counts" _n _n
        file write `mh' "| segment | rows |" _n
        file write `mh' "|---|---:|" _n
        file write `mh' "| reference | `n_ref' |" _n
        file write `mh' "| current   | `n_cur' |" _n
        file write `mh' "| added (in current only)   | `n_added' |" _n
        file write `mh' "| removed (in reference only) | `n_removed' |" _n
        file write `mh' "| common (id present in both) | `n_common' |" _n
        file write `mh' "| changed rows across common rows | `n_changed_rows' |" _n
        file write `mh' "| changed cells across common rows | `n_changed_total' |" _n _n
        file write `mh' "## Per-column status" _n _n
        file write `mh' "| column | n_diff |" _n
        file write `mh' "|---|---:|" _n
        foreach v of local valuevars {
            * Reuse the n_diff computed in step 4 — single source of truth
            * for the per-column comparison rule.
            file write `mh' "| `v' | `_dwcmp_`v'' |" _n
        }
        file close `mh'
        noi di as txt "  report written -> `report'"
    }

    *----------------------------------------------------------
    * 7. Returns
    *----------------------------------------------------------
    return scalar n_ref       = `n_ref'
    return scalar n_cur       = `n_cur'
    return scalar n_added     = `n_added'
    return scalar n_removed   = `n_removed'
    return scalar n_common    = `n_common'
    return scalar n_changed   = `n_changed_total'
    return scalar n_changed_rows = `n_changed_rows'
    return local  col_changed `"`col_changed'"'
    return local  col_identical `"`col_identical'"'
    return local  col_only_ref "`col_only_ref'"
    return local  col_only_cur "`col_only_cur'"

    restore
end
