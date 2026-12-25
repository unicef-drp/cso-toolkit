*! version 1.8 25DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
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

    syntax , CURrent(string) REFerence(string) IDvars(string) ///
        [ VALuevars(string) TOL(real 1e-8) REPort(string) LABel(string) ///
          DIAGnose NUMericvars(string) TOP(integer 5) ]
    if `top' < 1 {
        noi di as error "{phang}[cso_toolkit.dw_compare] top() must be 1 or more; it was `top'.{p_end}"
        noi di as error "{phang}  Fix: pass top(5), the default, or another positive number.{p_end}"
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
                noi di as error "{phang}[cso_toolkit.dw_compare] File not found (`side'): `f'{p_end}"
                noi di as error "{phang}  Fix: check the path; a name without .dta gets it added.{p_end}"
                error 601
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
    * dw_isid's rule, as R and Python's dw_compare: one missing key is
    * accepted, two with the same missing key are duplicates (#512). Under
    * -capture- its own message stays silent; this one names the side.
    capture dw_isid `idvars', where(reference)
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
    capture dw_isid `idvars', where(current)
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
        if "`diagnose'" != "" {
            * -diagnose- keeps each column's flag for the profile below.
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
        noi di as text "{phang}[cso_toolkit.dw_compare] Warning: reference is empty`nofile' -- treating it as a first deposit: every current row reports as added.{p_end}"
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
    if "`diagnose'" != "" {
        if `diag_nlines' > 0 noi di as txt "  profile:"
        forvalues k = 1/`diag_nlines' {
            noi di as txt `"    `diag_line`k''"'
        }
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
        if "`diagnose'" != "" {
            file write `mh' _n "## Profile" _n _n
            if `diag_nlines' == 0 file write `mh' "No difference." _n
            else {
                file write `mh' _char(96) _char(96) _char(96) _n
                forvalues k = 1/`diag_nlines' {
                    file write `mh' `"`diag_line`k''"' _n
                }
                file write `mh' _char(96) _char(96) _char(96) _n
            }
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
