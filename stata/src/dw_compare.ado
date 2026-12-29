*! version 1.10 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! v1.10: the report has a header below its title: who produced the
*!       reference, from the record beside it (or beside refsource()), and
*!       in a reviewer's session who reviewed it. norefresh keeps a report
*!       that is there (#615).
*! v1.9: report() writes the detailed report R's and Python's
*!       dw_compare(report = TRUE) write, byte for byte: the counts, the
*!       columns that differ, the changes of each numeric column by size
*!       and, with unitvar(), every unit that differs, by level
*!       (baseunits(), levelnames()) and by groupvar(). The file no longer
*!       holds the two paths or the profile of -diagnose-, which is still
*!       printed and returned.
*! v1.8: a missing reference file is a first deposit, compared with a
*!       warning as R and Python compare it (it stopped with 601). A
*!       reference that exists but cannot be read (a folder, a zero-byte or
*!       damaged .dta) stops with the envelope; so does a current file that
*!       cannot be read. Strings are trimmed of every Unicode space, the
*!       set R and Python trim (#320).
*! v1.7: the keys are checked with dw_isid, as R and Python check them:
*!       one observation with a missing key is accepted on either side
*!       (Stata's -isid- refused it), two with the same missing key are
*!       duplicates (#512). The messages and return codes are unchanged.
*! v1.6: -diagnose- profiles where the mismatch comes from, as R's
*!       dw_compare(diagnose = TRUE) and dw_profile_diff() do: the columns
*!       that differ, the drift of numericvars() (absolute and relative
*!       quantiles), and the key values most common among the changed,
*!       added and removed rows (#111). Returned as r(diag_*).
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

    local n_before = 0$DW_WARN_N
    syntax , CURrent(string) REFerence(string) IDvars(string) ///
        [ VALuevars(string) TOL(real 1e-5) REPort(string) LABel(string) ///
          DIAGnose NUMericvars(string) TOP(integer 5) ///
          UNITvar(string) BASEunits(string) GROUPvar(string) ///
          LEVELnames(string) MAXLines(integer 1000) noREFResh REFSource(string) ]
    if `top' < 1 {
        noi di as error "{phang}[cso_toolkit.dw_compare] top() must be 1 or more; it was `top'.{p_end}"
        noi di as error "{phang}  Fix: pass top(5), the default, or another positive number.{p_end}"
        error 198
    }

    * The settings of the report, as R and Python check them.
    if "`report'" == "" & `"`unitvar'`baseunits'`groupvar'"' != "" {
        noi di as error "{phang}[cso_toolkit.dw_compare] unitvar(), baseunits() and groupvar() describe the report, and report() was not given.{p_end}"
        noi di as error "{phang}  Why: without the report they would be ignored without a message.{p_end}"
        noi di as error "{phang}  Fix: add report(), or leave them out.{p_end}"
        error 198
    }
    if `"`report'"' == "" & `"`refresh'`refsource'"' != "" {
        noi di as error "{phang}[cso_toolkit.dw_compare] norefresh and refsource() are about the report, and report() was not given.{p_end}"
        noi di as error "{phang}  Why: without the report they would be ignored without a message.{p_end}"
        noi di as error "{phang}  Fix: add report(), or leave them out.{p_end}"
        error 198
    }
    if "`unitvar'" == "" & `"`baseunits'`groupvar'"' != "" {
        noi di as error "{phang}[cso_toolkit.dw_compare] baseunits() and groupvar() need unitvar().{p_end}"
        noi di as error "{phang}  Why: they split and break down the units, and no variable names the unit.{p_end}"
        noi di as error "{phang}  Fix: name the variable in unitvar(), as unitvar(REF_AREA).{p_end}"
        error 198
    }
    if "`groupvar'" != "" & "`groupvar'" == "`unitvar'" {
        noi di as error "{phang}[cso_toolkit.dw_compare] groupvar() is the same variable as unitvar().{p_end}"
        noi di as error "{phang}  Why: the breakdown would repeat the unit.{p_end}"
        noi di as error "{phang}  Fix: pass another id variable in groupvar(), or leave it out.{p_end}"
        error 198
    }
    if `"`report'"' != "" {
        mata: st_local("report_dir_ok", strofreal(_dwcmp_dir_ok(st_local("report"))))
        if !`report_dir_ok' {
            noi di as error `"{phang}[cso_toolkit.dw_compare] The folder of report() does not exist: `report'{p_end}"'
            noi di as error "{phang}  Why: the report is written at the end, after the two files are read and compared.{p_end}"
            noi di as error "{phang}  Fix: create the folder first (dw_mkdir), or give another path in report().{p_end}"
            error 601
        }
    }
    if `"`levelnames'"' == "" local levelnames "units aggregates"
    local nlev : word count `levelnames'
    local lev1 : word 1 of `levelnames'
    local lev2 : word 2 of `levelnames'
    if `nlev' != 2 | `"`lev1'"' == `"`lev2'"' {
        noi di as error "{phang}[cso_toolkit.dw_compare] levelnames() must be two different names.{p_end}"
        noi di as error "{phang}  Why: the first names the units in baseunits() (or every unit, without it), the second the others.{p_end}"
        noi di as error "{phang}  Fix: pass, for example, levelnames(countries aggregates).{p_end}"
        error 198
    }
    if `maxlines' < 1 {
        noi di as error "{phang}[cso_toolkit.dw_compare] maxlines() must be 1 or more; it was `maxlines'.{p_end}"
        noi di as error "{phang}  Why: it is the number of lines a table of the report shows.{p_end}"
        noi di as error "{phang}  Fix: pass maxlines(1000), the default, or another positive number.{p_end}"
        error 198
    }

    *----------------------------------------------------------
    * 1. Validate inputs
    *----------------------------------------------------------
    * A missing reference file is a first deposit (#320): it is compared as
    * an empty reference, with a warning, as R and Python compare it. A
    * folder in its place is not missing: it cannot be read, so it stops.
    local ref_missing 0
    foreach side in current reference {
        local given ``side''
        local f "`given'"
        if substr("`f'", -4, .) != ".dta" local f "`f'.dta"
        cap confirm file "`f'"
        if _rc {
            mata: st_local("isdir", strofreal(direxists(st_local("given")) | direxists(st_local("f"))))
            if "`side'" == "reference" & !`isdir' {
                local ref_missing 1
            }
            else if `isdir' {
                noi di as error "{phang}[cso_toolkit.dw_compare] `side'() is a folder, not a file, so it cannot be read: `given'{p_end}"
                if "`side'" == "reference" noi di as error "{phang}  Only a missing reference is a first deposit.{p_end}"
                noi di as error "{phang}  Fix: point `side'() at the .dta file.{p_end}"
                error 603
            }
            else {
                _dw_warn FILE_NOT_FOUND, fn(dw_compare) rc(601) path(`"`f'"') ///
                    message("File not found (`side'): `f'") ///
                    fix("check the path; a name without .dta gets it added.")
            }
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

    * The columns of each side, read without loading the data. A file that
    * is there but does not read as a Stata dataset (zero bytes, damaged)
    * stops: a reference like that is not a first deposit (#320).
    foreach side in current reference {
        if "`side'" == "reference" & `ref_missing' continue
        capture quietly describe using "``side'_path'", varlist
        if _rc {
            local saved_rc = _rc
            noi di as error "{phang}[cso_toolkit.dw_compare] `side'() exists but cannot be read as a Stata dataset (error `saved_rc'): ``side'_path'{p_end}"
            if "`side'" == "reference" noi di as error "{phang}  Only a missing reference is a first deposit.{p_end}"
            noi di as error "{phang}  Fix: repair or replace the file, or point `side'() at the right one.{p_end}"
            error `saved_rc'
        }
        if "`side'" == "current" local cur_vars `r(varlist)'
        else local ref_vars `r(varlist)'
    }
    * A missing reference takes the current file's columns, with no rows.
    if `ref_missing' local ref_vars `cur_vars'
    local col_only_ref : list ref_vars - cur_vars
    local col_only_cur : list cur_vars - ref_vars

    *----------------------------------------------------------
    * 2. Load reference, rename value-columns with _ref suffix
    *----------------------------------------------------------
    preserve

    if `ref_missing' {
        quietly use "`current_path'", clear
        quietly drop if 1
    }
    else quietly use "`reference_path'", clear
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
    * The unit and the breakdown of the report are id variables.
    foreach o in unitvar groupvar {
        if "``o''" == "" continue
        local isin : list `o' in idvars
        if !`isin' {
            noi di as error "{phang}[cso_toolkit.dw_compare] `o'() must be one of the idvars() (`idvars'); it was ``o''.{p_end}"
            noi di as error "{phang}  Why: a row is counted under the unit its key names; a variable that is not in the key can differ between the two sides.{p_end}"
            noi di as error "{phang}  Fix: pass one id variable in `o'(), by its full name.{p_end}"
            restore
            error 198
        }
    }
    * dw_isid's rule, as R and Python's dw_compare: one missing key is
    * accepted, two with the same missing key are duplicates (#512). Under
    * -capture- its own message stays silent; this one names the side.
    local was_off "$DW_WARN_OFF"
    global DW_WARN_OFF 1
    capture dw_isid `idvars', where(reference)
    local saved_rc = _rc
    global DW_WARN_OFF "`was_off'"
    if `saved_rc' {
        restore
        _dw_warn KEYS_NOT_UNIQUE, fn(dw_compare) rc(`saved_rc') ///
            message("idvars [`idvars'] do not uniquely identify reference.") ///
            fix("add the variables that make a row unique to idvars(), or remove the duplicate rows.")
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
    local was_off "$DW_WARN_OFF"
    global DW_WARN_OFF 1
    capture dw_isid `idvars', where(current)
    local saved_rc = _rc
    global DW_WARN_OFF "`was_off'"
    if `saved_rc' {
        restore
        _dw_warn KEYS_NOT_UNIQUE, fn(dw_compare) rc(`saved_rc') ///
            message("idvars [`idvars'] do not uniquely identify current.") ///
            fix("add the variables that make a row unique to idvars(), or remove the duplicate rows.")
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
    local cdvars ""
    local j 0
    foreach v of local valuevars {
        local ++j
        local n_diff = 0
        capture confirm numeric variable `v'
        if !_rc {
            * Numeric: tolerance-aware compare
            quietly gen byte `cell_diff' = _merge == 3 & ///
                ( (missing(`v') != missing(`v'_ref)) ///
                  | (!missing(`v') & !missing(`v'_ref) & abs(`v' - `v'_ref) > `tol') )
        }
        else {
            * String: trimmed of every Unicode space (the class dw_use
            * reads as blank, and R and Python trim, #320), and the
            * missing-equivalents "", "NA", "N/A", "NULL" and "." read as
            * one value, as in R and Python.
            local ws "[\x{0009}-\x{000D}\x{0020}\x{0085}\x{00A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}]"
            quietly gen `norm_cur' = ustrregexra(`v', "^`ws'+|`ws'+$", "")
            quietly gen `norm_ref' = ustrregexra(`v'_ref, "^`ws'+|`ws'+$", "")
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
        if "`diagnose'" != "" | "`report'" != "" {
            * -diagnose- and report() keep each column's flag for the
            * profile and the report below.
            tempvar cd`j'
            rename `cell_diff' `cd`j''
            local cdvars `cdvars' `cd`j''
        }
        else drop `cell_diff'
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

    *----------------------------------------------------------
    * 4b. -diagnose-: profile the mismatch (R's dw_profile_diff)
    *----------------------------------------------------------
    if "`diagnose'" != "" {
        tempname mag
        local nid : word count `idvars'
        mata: _dwcmp_profile("`valuevars'", "`cdvars'", "`numericvars'", ///
            "`idvars'", "`row_changed'", `top', "`mag'")
    }

    * An empty side makes added / removed a mass delta (all added or all
    * removed): say so, as R and Python warn (step 4, decision 6,
    * docs/qa-audit-2026-12-05/decisions.md). A missing reference file is
    * one too (#320); a missing current file stops (601).
    if `n_ref' == 0 {
        local nofile
        if `ref_missing' local nofile " (no file: `reference_path')"
        _dw_warn COMPARE_REFERENCE_EMPTY, fn(dw_compare) ///
            message(`"reference is empty`nofile': every current row reports as added."') ///
            why("it is treated as a first deposit: there is nothing to compare with.") ///
            fix("nothing, for a first deposit. Otherwise check that reference() holds the deposited data.")
    }
    if `n_cur' == 0 {
        _dw_warn COMPARE_CURRENT_EMPTY, fn(dw_compare) ///
            message("current is empty: every reference row reports as removed.") ///
            why("there are no new rows to compare, most often because an earlier step produced none.") ///
            fix("check the step that writes current().")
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
    if "`diagnose'" != "" {
        if `diag_nlines' > 0 noi di as txt "  profile:"
        forvalues k = 1/`diag_nlines' {
            noi di as txt `"    `diag_line`k''"'
        }
    }
    noi di as txt "{hline 60}"

    *----------------------------------------------------------
    * 6. Optional Markdown report (the detailed report)
    *----------------------------------------------------------
    * With norefresh a report that exists is kept, and the profile beside
    * it, which belongs to the same comparison (#615).
    local keep 0
    if "`refresh'" != "" mata: st_local("keep", strofreal(fileexists(st_local("report"))))
    if `keep' noi di as txt `"  norefresh: kept the report that was there -> `report'"'
    if `"`report'"' != "" & !`keep' {
        * Who produced the reference and who reviewed it, below the title.
        if `"`refsource'"' == "" local refsource `"`reference_path'"'
        _dw_report_header `"`refsource'"'
        local hdr1 `"`r(produced)'"'
        local hdr2 `"`r(reviewed)'"'
        local hdr3 `"`r(mode)'"'
        * The same file as R's and Python's dw_compare(report = TRUE).
        mata: _dwcmp_report(st_local("report"), st_local("label"), "`idvars'", ///
            "`valuevars'", "`cdvars'", `tol', "`row_changed'", "`unitvar'", ///
            st_local("baseunits"), "`groupvar'", st_local("levelnames"), `maxlines', ///
            (st_local("hdr1") \ st_local("hdr2") \ st_local("hdr3")))
        noi di as txt "  report written -> `report'"
        if "`diagnose'" != "" {
            * The profile goes beside the report, as R and Python write
            * <label>_profile.txt beside theirs.
            local profile_path = ustrregexrf(`"`report'"', "\.[A-Za-z0-9]+$", "") + "_profile.txt"
            tempname ph
            file open `ph' using `"`profile_path'"', write text replace
            forvalues k = 1/`diag_nlines' {
                file write `ph' `"`diag_line`k''"' _n
            }
            file close `ph'
            noi di as txt "  profile written -> `profile_path'"
        }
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
    if "`diagnose'" != "" {
        return local diag_columns `"`diag_columns'"'
        return local diag_columns_n "`diag_columns_n'"
        if `diag_nmag' > 0 return matrix diag_magnitude = `mag'
        return local diag_keys "`idvars'"
        forvalues i = 1/`nid' {
            foreach s in changed changed_n changed_pct added added_n removed removed_n {
                return local diag_`s'_`i' `"`diag_`s'_`i''"'
            }
        }
        forvalues k = 1/`diag_nlines' {
            return local diag_line`k' `"`diag_line`k''"'
        }
        return scalar diag_nlines = `diag_nlines'
    }

    restore
    quietly dw_warnings, from(`n_before')
    return add
end

capture mata: mata drop _dwcmp_profile()
capture mata: mata drop _dwcmp_q7()
capture mata: mata drop _dwcmp_top()
capture mata: mata drop _dwcmp_str()
capture mata: mata drop _dwcmp_g3()
capture mata: mata drop _dwcmp_list()

mata:

/* Quantiles 0.5, 0.9, 0.99, 1 of the non-missing x, by linear interpolation
   (R's type 7, numpy's default). */
real rowvector _dwcmp_q7(real colvector x)
{
    real colvector y
    real rowvector p, out
    real scalar k, h, lo, n
    y = select(x, x :< .)
    n = rows(y)
    if (n == 0) return(J(1, 4, .))
    y = sort(y, 1)
    p = (0.5, 0.9, 0.99, 1)
    out = J(1, 4, .)
    for (k = 1; k <= 4; k++) {
        h = (n - 1) * p[k] + 1
        lo = floor(h)
        out[k] = (lo >= n ? y[n] : y[lo] + (h - lo) * (y[lo + 1] - y[lo]))
    }
    return(out)
}

/* A variable's values among the selected rows, as text: numbers in up to 15
   significant digits ("2020", "2.5"), as R's as.character() gives them. */
string colvector _dwcmp_str(string scalar v, real colvector sel)
{
    real scalar ix
    real colvector x
    string colvector s
    if (sum(sel) == 0) return(J(0, 1, ""))
    ix = st_varindex(v)
    if (st_isstrvar(ix)) return(select(st_sdata(., ix), sel))
    x = select(st_data(., ix), sel)
    s = strtrim(strofreal(x, "%21.15g"))
    return(s)
}

/* The n most common values of s: (value, count), most first, ties in
   alphabetical order (as R's sorted table gives them). */
string matrix _dwcmp_top(string colvector s, real scalar n)
{
    string colvector u
    real colvector cnt, o
    real scalar i, k
    if (rows(s) == 0) return(J(0, 2, ""))
    s = sort(s, 1)
    u = J(0, 1, "")
    cnt = J(0, 1, .)
    for (i = 1; i <= rows(s); i++) {
        if (i == 1) k = 1
        else k = (s[i] != s[i - 1])
        if (k) {
            u = u \ s[i]
            cnt = cnt \ 1
        }
        else cnt[rows(cnt)] = cnt[rows(cnt)] + 1
    }
    o = order((-cnt, (1::rows(cnt))), (1, 2))
    if (rows(o) > n) o = o[1::n]
    return((u[o], strofreal(cnt[o])))
}

/* A list of values, one with a space in double quotes. */
string scalar _dwcmp_list(string colvector v)
{
    string scalar out
    real scalar i
    out = ""
    for (i = 1; i <= rows(v); i++) {
        out = out + (i > 1 ? " " : "") + (strpos(v[i], " ") ? char(34) + v[i] + char(34) : v[i])
    }
    return(out)
}

/* A number in 3 significant digits, as R's format(signif(x, 3)); n/a when
   missing. */
string scalar _dwcmp_g3(real scalar x)
{
    string scalar s
    if (x >= .) return("n/a")
    s = strtrim(strofreal(x, "%10.3g"))
    if (substr(s, 1, 1) == ".") s = "0" + s
    if (substr(s, 1, 2) == "-.") s = "-0" + substr(s, 2, .)
    return(s)
}

void _dwcmp_profile(string scalar valuevars, string scalar cdvars,
                    string scalar numvars, string scalar idvars,
                    string scalar rowchg, real scalar top, string scalar magname)
{
    string rowvector vv, cd, nv, ids, mcols
    string matrix t
    string colvector lines, vals
    real colvector cnt, o, sel, ch, mg, rv, cv, ad, rel
    real matrix M
    real rowvector qa, qr
    real scalar j, i, k, nch, jx
    string scalar s, side

    vv = tokens(valuevars)
    cd = tokens(cdvars)
    nv = tokens(numvars)
    ids = tokens(idvars)
    lines = J(0, 1, "")

    /* Which value columns differ, most first (ties in valuevars order). */
    cnt = J(cols(vv), 1, 0)
    for (j = 1; j <= cols(vv); j++) cnt[j] = sum(st_data(., cd[j]))
    o = order((-cnt, (1::cols(vv))), (1, 2))
    o = select(o, cnt[o] :> 0)
    st_local("diag_columns", rows(o) ? invtokens(vv[o']) : "")
    st_local("diag_columns_n", rows(o) ? invtokens(strofreal(cnt[o]')) : "")
    if (rows(o)) {
        s = ""
        for (i = 1; i <= rows(o); i++) s = s + (i > 1 ? " " : "") + vv[o[i]] + "(" + strofreal(cnt[o[i]]) + ")"
        lines = lines \ ("diff columns: " + s)
    }

    /* The drift of numericvars() that differ, in the order given. */
    M = J(0, 8, .)
    mcols = J(1, 0, "")
    for (k = 1; k <= cols(nv); k++) {
        jx = selectindex(vv :== nv[k])
        if (length(jx) == 0) continue
        j = jx[1]
        if (cnt[j] == 0) continue
        sel = st_data(., cd[j]) :== 1
        if (st_isstrvar(st_varindex(vv[j]))) {
            cv = strtoreal(select(st_sdata(., vv[j]), sel))
            rv = strtoreal(select(st_sdata(., vv[j] + "_ref"), sel))
        }
        else {
            cv = select(st_data(., vv[j]), sel)
            rv = select(st_data(., vv[j] + "_ref"), sel)
        }
        ad = abs(cv - rv)
        rel = J(rows(ad), 1, .)
        for (i = 1; i <= rows(ad); i++) if (rv[i] < . & abs(rv[i]) > 1e-9) rel[i] = ad[i] / abs(rv[i])
        qa = _dwcmp_q7(ad)
        qr = _dwcmp_q7(rel)
        M = M \ (qa, qr)
        mcols = mcols, vv[j]
        lines = lines \ (vv[j] + " |abs| q50/q90/q99/max: " +
            _dwcmp_g3(qa[1]) + " / " + _dwcmp_g3(qa[2]) + " / " + _dwcmp_g3(qa[3]) + " / " + _dwcmp_g3(qa[4]) +
            " | rel: " + _dwcmp_g3(qr[1]) + " / " + _dwcmp_g3(qr[2]) + " / " + _dwcmp_g3(qr[3]) + " / " + _dwcmp_g3(qr[4]))
    }
    st_local("diag_nmag", strofreal(rows(M)))
    if (rows(M)) {
        st_matrix(magname, M)
        st_matrixrowstripe(magname, (J(cols(mcols), 1, ""), mcols'))
        st_matrixcolstripe(magname, (J(8, 1, ""),
            ("abs_q50", "abs_q90", "abs_q99", "abs_max", "rel_q50", "rel_q90", "rel_q99", "rel_max")'))
    }

    /* The key values most common among the changed rows. */
    ch = st_data(., rowchg) :== 1
    nch = sum(ch)
    for (i = 1; i <= cols(ids); i++) {
        t = _dwcmp_top(_dwcmp_str(ids[i], ch), top)
        st_local("diag_changed_" + strofreal(i), _dwcmp_list(t[., 1]))
        st_local("diag_changed_n_" + strofreal(i), rows(t) ? invtokens(t[., 2]') : "")
        if (rows(t)) {
            vals = strtrim(strofreal(round(100 :* strtoreal(t[., 2]) :/ nch, 0.1), "%9.1f"))
            vals = subinstr(vals, ".0", "")
            st_local("diag_changed_pct_" + strofreal(i), invtokens(vals'))
            s = ""
            for (k = 1; k <= rows(t); k++) s = s + (k > 1 ? " " : "") + t[k, 1] + "(" + vals[k] + "%)"
            lines = lines \ ("changed by " + ids[i] + " (" +
                strofreal(rows(uniqrows(_dwcmp_str(ids[i], ch)))) + " distinct): " + s)
        }
        else st_local("diag_changed_pct_" + strofreal(i), "")
    }

    /* The same for the added (_merge 1) and removed (_merge 2) rows. */
    mg = st_data(., "_merge")
    for (k = 1; k <= 2; k++) {
        side = (k == 1 ? "added" : "removed")
        sel = mg :== k
        s = ""
        for (i = 1; i <= cols(ids); i++) {
            t = _dwcmp_top(_dwcmp_str(ids[i], sel), top)
            st_local("diag_" + side + "_" + strofreal(i), _dwcmp_list(t[., 1]))
            st_local("diag_" + side + "_n_" + strofreal(i), rows(t) ? invtokens(t[., 2]') : "")
            if (rows(t)) {
                s = s + (s != "" ? " | " : "") + ids[i] + ": "
                for (j = 1; j <= rows(t); j++) s = s + (j > 1 ? "," : "") + t[j, 1] + "(" + t[j, 2] + ")"
            }
        }
        if (s != "") lines = lines \ (side + " rows by key -- " + s)
    }

    st_local("diag_nlines", strofreal(rows(lines)))
    for (i = 1; i <= rows(lines); i++) st_local("diag_line" + strofreal(i), lines[i])
}

end

capture mata: mata drop _dwcmp_report()
capture mata: mata drop _dwcmp_dir_ok()
capture mata: mata drop _dwcmp_big()
capture mata: mata drop _dwcmp_pct()
capture mata: mata drop _dwcmp_med()
capture mata: mata drop _dwcmp_esc()
capture mata: mata drop _dwcmp_starts()
capture mata: mata drop _dwcmp_table()

mata:

/* Whether the folder of a file path exists (no folder: the current one). */
real scalar _dwcmp_dir_ok(string scalar path)
{
    string scalar d, f
    pathsplit(path, d, f)
    return(d == "" | direxists(d))
}

/* A count with a comma between the thousands, as R and Python write it. */
string scalar _dwcmp_big(real scalar x)
{
    string scalar s, out
    real scalar n
    s = strtrim(strofreal(floor(x + 0.5), "%21.0f"))
    out = ""
    while ((n = strlen(s)) > 3) {
        out = "," + substr(s, n - 2, 3) + out
        s = substr(s, 1, n - 3)
    }
    return(s + out)
}

/* A relative change as a percentage, rounded half up by hand so that the
   three languages print one text for a value that lies halfway. A change
   that was not measured reads "n/a" for a changed row and is left empty
   for an added or removed one. */
string scalar _dwcmp_pct(real scalar z, string scalar status)
{
    real scalar p
    if (z >= .) return(status == "changed" ? "n/a" : "")
    p = z * 100
    if (p < 0.005) return("<0.01%")
    if (p < 10) return(strtrim(strofreal(floor(p * 100 + 0.5) / 100, "%21.2f")) + "%")
    if (p < 100) return(strtrim(strofreal(floor(p * 10 + 0.5) / 10, "%21.1f")) + "%")
    return(_dwcmp_big(floor(p + 0.5)) + "%")
}

/* The middle value, or the mean of the two middle ones. */
real scalar _dwcmp_med(real colvector x)
{
    real colvector y
    real scalar n
    y = select(x, x :< .)
    n = rows(y)
    if (n == 0) return(.)
    y = sort(y, 1)
    return(mod(n, 2) ? y[(n + 1) / 2] : (y[n / 2] + y[n / 2 + 1]) / 2)
}

/* Text that cannot break a Markdown table. */
string scalar _dwcmp_esc(string scalar s)
{
    return(subinstr(ustrregexra(s, "[\r\n]+", " "), "|", "\|"))
}

/* The first row of each run of equal keys in a sorted column. */
real colvector _dwcmp_starts(string colvector key)
{
    real colvector brk
    real scalar n
    n = rows(key)
    if (n == 0) return(J(0, 1, .))
    brk = J(n, 1, 1)
    if (n > 1) brk[|2 \ n|] = key[|2 \ n|] :!= key[|1 \ n - 1|]
    return(selectindex(brk))
}

/* One table of the units that differ: K holds unit, status code and group,
   sorted; rel the measured change of each row. */
string colvector _dwcmp_table(string matrix K, real colvector rel, real scalar withgroup,
    string scalar unitname, string scalar groupname, real scalar maxlines)
{
    string colvector key, out
    real colvector st
    real scalar i, a, b, n, shown
    string scalar status
    string rowvector names

    names = ("changed", "added", "removed")
    if (rows(K) == 0) return(J(0, 1, ""))
    key = K[., 1] :+ char(1) :+ K[., 2] :+ (withgroup ? char(1) :+ K[., 3] : J(rows(K), 1, ""))
    st = _dwcmp_starts(key)
    n = rows(st)
    shown = min((n, maxlines))
    if (withgroup) {
        out = "| " + _dwcmp_esc(unitname) + " | Status | " + _dwcmp_esc(groupname) + " | Rows | Median change | Largest change |" \ "|---|---|---|---:|---:|---:|"
    }
    else {
        out = "| " + _dwcmp_esc(unitname) + " | Status | Rows | Median change | Largest change |" \ "|---|---|---:|---:|---:|"
    }
    out = out \ J(shown, 1, "")
    for (i = 1; i <= shown; i++) {
        a = st[i]
        b = (i < n ? st[i + 1] - 1 : rows(K))
        status = names[strtoreal(K[a, 2])]
        out[2 + i] = "| " + _dwcmp_esc(K[a, 1]) + " | " + status + " | " +
            (withgroup ? _dwcmp_esc(K[a, 3]) + " | " : "") + _dwcmp_big(b - a + 1) + " | " +
            _dwcmp_pct(_dwcmp_med(rel[|a \ b|]), status) + " | " +
            _dwcmp_pct(max(select(rel[|a \ b|], rel[|a \ b|] :< .)), status) + " |"
    }
    if (n > maxlines) out = out \ "" \ "The first " + _dwcmp_big(maxlines) + " of " + _dwcmp_big(n) + " lines."
    return(out)
}

/* The detailed report: the lines R's and Python's dw_compare(report = TRUE)
   write, byte for byte, from the merged data in memory, with the header hdr
   below the title. */
void _dwcmp_report(string scalar path, string scalar label, string scalar idvars,
    string scalar valuevars, string scalar cdvars, real scalar tol, string scalar rowchg,
    string scalar unitvar, string scalar baseunits, string scalar groupvar,
    string scalar levelnames, real scalar maxlines, string colvector hdr)
{
    string rowvector vv, cd, ids, lv, base, bandnames, countnames, numv
    string colvector L, unit, grp, allu, ulev, names, key, t, onlycur, onlyref, differs
    string matrix K, Kl
    string scalar toltxt, bq, measured, l, cap
    real colvector m, chg, f, rel, rv, cv, o, sel, c, st, code, relk, ix, nref, ncur, nchg, nadd, nrem, pick
    real rowvector cnt, keep
    real scalar n_ref, n_cur, n_chg, n_add, n_rem, i, j, k, a, b, fh, nu
    transmorphic A

    bq = char(96)
    vv = tokens(valuevars)
    cd = tokens(cdvars)
    ids = tokens(idvars)
    m = st_data(., "_merge")
    chg = st_data(., rowchg)
    n_add = sum(m :== 1)
    n_rem = sum(m :== 2)
    n_chg = sum(chg)
    n_ref = sum(m :>= 2)
    n_cur = sum(m :!= 2)

    cnt = J(1, cols(vv), 0)
    numv = J(1, 0, "")
    for (j = 1; j <= cols(vv); j++) {
        cnt[j] = sum(st_data(., cd[j]))
        if (st_isnumvar(vv[j])) numv = numv, vv[j]
    }

    toltxt = strtrim(strofreal(tol, "%21.12f"))
    while (substr(toltxt, strlen(toltxt), 1) == "0") toltxt = substr(toltxt, 1, strlen(toltxt) - 1)
    if (substr(toltxt, strlen(toltxt), 1) == ".") toltxt = substr(toltxt, 1, strlen(toltxt) - 1)

    L = "# Comparison report: " + _dwcmp_esc(label) \ "" \
        "- Key: " + invtokens((bq :+ ids :+ bq), ", ") \
        "- Columns compared: " + _dwcmp_big(cols(vv)) \
        "- Columns compared as numbers, with a tolerance of " + toltxt + ": " +
            (cols(numv) ? invtokens((bq :+ numv :+ bq), ", ") : "none")
    if (unitvar != "") {
        L = L \ "- Unit column: " + bq + _dwcmp_esc(unitvar) + bq
        if (groupvar != "") L = L \ "- Breakdown column: " + bq + _dwcmp_esc(groupvar) + bq
    }
    countnames = ("In the reference", "In the current data", "Same on both sides", "Changed",
        "Added (only in the current data)", "Removed (only in the reference)")
    c = (n_ref \ n_cur \ sum(m :== 3) - n_chg \ n_chg \ n_add \ n_rem)
    L = L \ "" \ "## Counts" \ "" \ "| Rows | Count |" \ "|---|---:|"
    for (i = 1; i <= 6; i++) L = L \ "| " + countnames[i] + " | " + _dwcmp_big(c[i]) + " |"
    L = L \ "" \ "## Columns that differ" \ ""
    keep = selectindex(cnt :> 0)
    if (cols(keep)) {
        names = vv[keep]'
        c = cnt[keep]'
        /* Most rows first; the same count, by name. */
        o = order((strofreal(1e15 :- c, "%020.0f"), names), (1, 2))
        L = L \ "| Column | Changed rows |" \ "|---|---:|"
        for (i = 1; i <= rows(o); i++) {
            L = L \ "| " + bq + _dwcmp_esc(names[o[i]]) + bq + " | " + _dwcmp_big(c[o[i]]) + " |"
        }
    }
    else L = L \ "No column differs."

    bandnames = ("Under 0.01%", "0.01% to 0.1%", "0.1% to 1%", "1% to 10%", "10% and over",
        "Not measured (the reference is 0 or not a number)")
    measured = ""
    rel = J(rows(m), 1, .)
    for (j = 1; j <= cols(vv); j++) {
        if (!st_isnumvar(vv[j])) continue
        f = st_data(., cd[j])
        rv = st_data(., vv[j] + "_ref")
        cv = st_data(., vv[j])
        /* Not measured where the reference is 0 or a value is missing. */
        relk = abs(cv - rv) :/ abs(rv)
        pick = selectindex(!(abs(rv) :> 1e-9) :| rv :>= . :| cv :>= . :| !f)
        if (rows(pick)) relk[pick] = J(rows(pick), 1, .)
        if (measured == "") {
            measured = vv[j]
            rel = relk
        }
        if (cnt[j] == 0) continue
        relk = select(relk, f)
        /* Each band holds its lower limit and not its upper one. */
        c = (sum(relk :< 1e-4) \ sum(relk :>= 1e-4 :& relk :< 1e-3) \
             sum(relk :>= 1e-3 :& relk :< 1e-2) \ sum(relk :>= 1e-2 :& relk :< 1e-1) \
             sum(relk :>= 1e-1 :& relk :< .) \ sum(relk :>= .))
        L = L \ "" \ "## Size of the changes in " + bq + _dwcmp_esc(vv[j]) + bq \ "" \
            "Relative to the reference value." \ "" \ "| Change | Rows |" \ "|---|---:|"
        for (i = 1; i <= 6; i++) L = L \ "| " + bandnames[i] + " | " + _dwcmp_big(c[i]) + " |"
    }

    if (unitvar != "") {
        unit = (st_isstrvar(unitvar) ? st_sdata(., unitvar) : strtrim(strofreal(st_data(., unitvar), "%21.0g")))
        if (groupvar == "") grp = J(rows(m), 1, "")
        else grp = (st_isstrvar(groupvar) ? st_sdata(., groupvar) : strtrim(strofreal(st_data(., groupvar), "%21.0g")))

        /* Every unit, with its rows on each side and by status. */
        o = order(unit, 1)
        key = unit[o]
        st = _dwcmp_starts(key)
        nu = rows(st)
        allu = key[st]
        nref = J(nu, 1, 0)
        ncur = J(nu, 1, 0)
        nchg = J(nu, 1, 0)
        nadd = J(nu, 1, 0)
        nrem = J(nu, 1, 0)
        for (i = 1; i <= nu; i++) {
            a = st[i]
            b = (i < nu ? st[i + 1] - 1 : rows(key))
            ix = o[|a \ b|]
            nref[i] = sum(m[ix] :>= 2)
            ncur[i] = sum(m[ix] :!= 2)
            nchg[i] = sum(chg[ix])
            nadd[i] = sum(m[ix] :== 1)
            nrem[i] = sum(m[ix] :== 2)
        }
        lv = tokens(levelnames)
        base = tokens(baseunits)
        ulev = J(nu, 1, lv[1])
        if (cols(base)) {
            A = asarray_create()
            for (i = 1; i <= cols(base); i++) asarray(A, base[i], 1)
            for (i = 1; i <= nu; i++) if (!asarray_contains(A, allu[i])) ulev[i] = lv[2]
        }
        else lv = lv[1]

        if (cols(lv) > 1) {
            L = L \ "" \ "## Levels" \ "" \
                "| Level | Units in the reference | Units in the current data | Same | Changed | Added | Removed |" \
                "|---|---:|---:|---:|---:|---:|---:|"
            for (k = 1; k <= cols(lv); k++) {
                ix = selectindex(ulev :== lv[k])
                if (rows(ix) == 0) {
                    L = L \ "| " + _dwcmp_esc(lv[k]) + " | 0 | 0 | 0 | 0 | 0 | 0 |"
                    continue
                }
                L = L \ "| " + _dwcmp_esc(lv[k]) + " | " + _dwcmp_big(sum(nref[ix] :> 0)) + " | " +
                    _dwcmp_big(sum(ncur[ix] :> 0)) + " | " +
                    _dwcmp_big(sum(nref[ix]) - sum(nrem[ix]) - sum(nchg[ix])) + " | " +
                    _dwcmp_big(sum(nchg[ix])) + " | " + _dwcmp_big(sum(nadd[ix])) + " | " +
                    _dwcmp_big(sum(nrem[ix])) + " |"
            }
        }

        /* The rows that differ: unit, status code (1 changed, 2 added,
           3 removed) and group, sorted. */
        code = J(rows(m), 1, 0)
        sel = selectindex(chg)
        if (rows(sel)) code[sel] = J(rows(sel), 1, 1)
        sel = selectindex(m :== 1)
        if (rows(sel)) code[sel] = J(rows(sel), 1, 2)
        sel = selectindex(m :== 2)
        if (rows(sel)) code[sel] = J(rows(sel), 1, 3)
        sel = selectindex(code :> 0)
        K = J(0, 3, "")
        relk = J(0, 1, .)
        if (rows(sel)) {
            K = (unit[sel], strofreal(code[sel]), grp[sel])
            relk = rel[sel]
            o = order(K, (1, 2, 3))
            K = K[o, .]
            relk = relk[o]
        }
        A = asarray_create()
        for (i = 1; i <= nu; i++) asarray(A, allu[i], ulev[i])

        for (k = 1; k <= cols(lv); k++) {
            l = lv[k]
            cap = ustrupper(usubstr(l, 1, 1)) + usubstr(l, 2, .)
            ix = selectindex(ulev :== l)
            L = L \ "" \ "## " + cap + " that differ" \ ""
            differs = J(0, 1, "")
            if (rows(ix)) differs = select(allu[ix], (nchg[ix] + nadd[ix] + nrem[ix]) :> 0)
            if (rows(differs) == 0) {
                L = L \ "No row of the " + _dwcmp_esc(l) + " differs (" + _dwcmp_big(rows(ix)) + " units)."
                continue
            }
            L = L \ "Units with a row that differs: " + _dwcmp_big(rows(differs)) + " of " + _dwcmp_big(rows(ix)) + "."
            onlycur = select(allu[ix], nref[ix] :== 0)
            onlyref = select(allu[ix], ncur[ix] :== 0)
            for (j = 1; j <= 2; j++) {
                t = (j == 1 ? onlycur : onlyref)
                if (rows(t) == 0) continue
                for (i = 1; i <= rows(t); i++) t[i] = _dwcmp_esc(t[i])
                L = L \ "" \ (j == 1 ? "Only in the current data (" : "Only in the reference (") +
                    _dwcmp_big(rows(t)) + "): " +
                    (rows(t) > 50 ? invtokens(t[|1 \ 50|]', ", ") + ", and " + _dwcmp_big(rows(t) - 50) + " more"
                                  : invtokens(t', ", ")) + "."
            }
            if (measured != "") {
                L = L \ "" \ "The changes are those of " + bq + _dwcmp_esc(measured) + bq + ", relative to the reference value."
            }
            pick = J(rows(K), 1, 0)
            for (i = 1; i <= rows(K); i++) pick[i] = (asarray(A, K[i, 1]) == l)
            Kl = select(K, pick)
            L = L \ "" \ _dwcmp_table(Kl, select(relk, pick), 0, unitvar, groupvar, maxlines)
            if (groupvar != "") {
                L = L \ "" \ "### " + cap + " that differ, by " + bq + _dwcmp_esc(groupvar) + bq \ "" \
                    _dwcmp_table(Kl, select(relk, pick), 1, unitvar, groupvar, maxlines)
            }
        }
    }

    /* The header, below the title. */
    L = L[|1 \ 2|] \ select(hdr, hdr :!= "") \ "" \ L[|3 \ rows(L)|]

    /* The same bytes on every system: UTF-8 and line feeds. */
    if (fileexists(path)) unlink(path)
    fh = fopen(path, "w")
    for (i = 1; i <= rows(L); i++) fwrite(fh, L[i] + char(10))
    fclose(fh)
}

end
