*! version 1.1 29DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo

* dw_generate_markdown_report -- a descriptive-statistics Markdown report of one CSV.
*
* Stata sibling of R/Python dw_generate_markdown_report(). Reads the CSV
* and writes <name>.md: a general preamble (file name, date and time,
* user, observations, unique countries, years and indicators, variables),
* a variable table (type, unique cases, mean, SD, min and max of each
* numeric column) and, for each of the country, year and indicator columns
* the file holds, the value column summarised by its groups (N, mean, SD,
* min, max).
*
*   dw_generate_markdown_report "<file.csv>", country() year() indicator()
*       value() [outputpath() norefresh]
*
* Below the title, a header says who produced the CSV, from the record
* beside it, and in a reviewer's session who reviewed it (#615). With
* norefresh a report that is there is kept.
*
* The statistics print as in R and Python: two decimals with a thousands
* separator, three significant digits below 1, blank for a missing value
* and for the SD of one value; noise below 1e-9 of the largest absolute
* value prints as 0. A missing value is not a unique case; a summary's N
* counts the non-missing values, and text in the value column ("<5") is
* missing there. Absent group columns are skipped; an absent value column
* skips the summaries with a warning. The data in memory are kept.
*
* Returns r(file) (the report written or kept), r(N) and r(k)
* (observations and variables of the CSV; not with a kept report).

cap program drop dw_generate_markdown_report
program define   dw_generate_markdown_report, rclass
    version 16
    local n_before = 0$DW_WARN_N
    syntax anything(name=csv id="CSV file") , COUNTRY(string) YEAR(string) ///
        INDICATOR(string) VALUE(string) [OUTputpath(string) noREFResh]
    local verbose = ("$dw_verbose" != "0" | "$dw_debug" == "1")
    local debug = ("$dw_debug" == "1")
    local csv `csv'
    local csv = subinstr(`"`csv'"', "\", "/", .)
    mata: st_local("isfile", strofreal(fileexists(st_local("csv")) & !direxists(st_local("csv"))))
    if !`isfile' {
        noi di as error `"{phang}[cso_toolkit.dw_generate_markdown_report] Input CSV not found: `csv'{p_end}"'
        noi di as error `"{phang}  Fix: confirm the path; relative paths are resolved against the current working directory (`c(pwd)').{p_end}"'
        error 601
    }
    local name = substr(`"`csv'"', strrpos(`"`csv'"', "/") + 1, .)
    local stem = cond(strrpos(`"`name'"', ".") > 1, substr(`"`name'"', 1, strrpos(`"`name'"', ".") - 1), `"`name'"')
    local out = cond(`"`outputpath'"' == "", `"`stem'.md"', ///
        subinstr(`"`outputpath'"', "\", "/", .) + "/" + `"`stem'.md"')
    if "`refresh'" != "" {
        mata: st_local("there", strofreal(fileexists(st_local("out"))))
        if `there' {
            if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_generate_markdown_report] norefresh: kept the report that was there: `out'{p_end}"'
            return local file `"`out'"'
            exit
        }
    }
    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_generate_markdown_report] reading `name'{p_end}"'
    if `debug' noi di as txt `"{pstd}dw_generate_markdown_report: csv=`csv' outputpath=`=cond(`"`outputpath'"' == "", "<cwd>", `"`outputpath'"')'{p_end}"'

    * The user, in the order the toolkit records it.
    _dw_current_user user
    _dw_report_header `"`csv'"'
    local hdr1 `"`r(produced)'"'
    local hdr2 `"`r(reviewed)'"'
    local hdr3 `"`r(mode)'"'
    local stamp = string(date(c(current_date), "DMY"), "%tdCCYY-NN-DD") + " " + c(current_time)

    preserve
    local opts varnames(1) case(preserve) asdouble encoding(utf-8) bindquotes(strict)
    capture noisily quietly import delimited using `"`csv'"', clear `opts'   // cso-allow: io-import-delimited
    if _rc {
        local rc = _rc
        noi di as error `"{phang}[cso_toolkit.dw_generate_markdown_report] Could not read `csv' as CSV.{p_end}"'
        noi di as error `"{phang}  Fix: open the file and check for stray quotes or inconsistent delimiters; save it as UTF-8.{p_end}"'
        error `rc'
    }
    local N = _N
    local k = c(k)
    if `debug' noi di as txt `"{pstd}dw_generate_markdown_report: rows=`N' cols=`k'{p_end}"'

    * The CSV's column names: import delimited keeps an invalid one as the label.
    local names ""
    local vars ""
    foreach v of varlist _all {
        local lab : variable label `v'
        local nm = cond(`"`lab'"' != "", `"`lab'"', "`v'")
        local vars "`vars' `v'"
        local names `"`names' `"`nm'"'"'
    }
    local gvars ""
    foreach g in country year indicator {
        local gv ""
        local i 0
        foreach nm of local names {
            local ++i
            if `"`nm'"' == `"``g''"' local gv : word `i' of `vars'
        }
        local `g'_v "`gv'"
    }
    local vv ""
    local i 0
    foreach nm of local names {
        local ++i
        if `"`nm'"' == `"`value'"' local vv : word `i' of `vars'
    }
    if "`vv'" == "" {
        foreach g in Country Year Indicator {
            local gl = lower("`g'")
            if "``gl'_v'" == "" continue
            local cols ""
            foreach nm of local names {
                local cols = cond(`"`cols'"' == "", `"`nm'"', `"`cols', `nm'"')
            }
            _dw_warn REPORT_COLUMN_NOT_FOUND, fn(dw_generate_markdown_report) ///
                message(`"Column '`value'' not found in data. Skipping summary statistics for '``gl'''."') ///
                why(`"the data have these columns: `cols'."') ///
                fix("pass value() as one of the data columns; the preamble and the variable table are still written.")
        }
    }

    mata: _dwmr_report(st_local("name"), st_local("stamp"), st_local("user"), ///
        st_local("country_v"), st_local("year_v"), st_local("indicator_v"), st_local("vv"), ///
        (st_local("hdr1") \ st_local("hdr2") \ st_local("hdr3")))
    restore

    if `"`outputpath'"' != "" {
        mata: st_local("hasdir", strofreal(direxists(st_local("outputpath"))))
        if !`hasdir' mata: _dwmr_mkdirs(subinstr(st_local("outputpath"), char(92), "/"))
    }
    mata: _dwmr_write(st_local("out"))
    if `verbose' noi di as txt `"{phang}[cso_toolkit.dw_generate_markdown_report] report saved to `out'{p_end}"'
    quietly dw_warnings, from(`n_before')
    return add
    return local file `"`out'"'
    return scalar N = `N'
    return scalar k = `k'
end

capture mata: mata drop _dwmr_fmt()
capture mata: mata drop _dwmr_g3()
capture mata: mata drop _dwmr_stats()
capture mata: mata drop _dwmr_row()
capture mata: mata drop _dwmr_key()
capture mata: mata drop _dwmr_nuniq()
capture mata: mata drop _dwmr_report()
capture mata: mata drop _dwmr_write()
capture mata: mata drop _dwmr_mkdirs()

mata:

// Three significant digits, as C's %.3g (Python, R's sprintf).
string scalar _dwmr_g3(real scalar x)
{
    real scalar e, r, d
    string scalar s, m
    e = floor(log10(abs(x)))
    r = round(x, 10^(e - 2))
    if (r != 0) e = floor(log10(abs(r)))
    if (e < -4 | e >= 3) {
        m = strtrim(sprintf("%12.2f", r / 10^e))
        if (strpos(m, ".")) {
            while (substr(m, -1, 1) == "0") m = substr(m, 1, strlen(m) - 1)
            if (substr(m, -1, 1) == ".") m = substr(m, 1, strlen(m) - 1)
        }
        return(m + "e" + (e < 0 ? "-" : "+") + (abs(e) < 10 ? "0" : "") + strofreal(abs(e)))
    }
    d = max((2 - e, 0))
    s = strtrim(sprintf("%32." + strofreal(d) + "f", r))
    if (strpos(s, ".")) {
        while (substr(s, -1, 1) == "0") s = substr(s, 1, strlen(s) - 1)
        if (substr(s, -1, 1) == ".") s = substr(s, 1, strlen(s) - 1)
    }
    return(s)
}

// Two decimals with a thousands separator; three significant digits below
// 1; blank for a missing value.
string scalar _dwmr_fmt(real scalar x)
{
    if (x >= .) return("")
    if (abs(x) >= 1 | x == 0) return(strtrim(sprintf("%40.2fc", x)))
    return(_dwmr_g3(x))
}

// (mean, sd, min, max) of the non-missing values, noise printed as 0: a
// mean or SD below 1e-9 of the largest absolute value.
real rowvector _dwmr_stats(real colvector x)
{
    real colvector y
    real scalar n, m, s, lo, hi, sc
    y = select(x, x :< .)
    n = rows(y)
    if (!n) return((., ., ., .))
    m = mean(y)
    s = (n > 1 ? sqrt(sum((y :- m):^2) / (n - 1)) : .)
    lo = min(y)
    hi = max(y)
    sc = max((abs(lo), abs(hi)))
    if (abs(m) < 1e-9 * sc) m = 0
    if (s < . & abs(s) < 1e-9 * sc) s = 0
    return((m, s, lo, hi))
}

string scalar _dwmr_row(string rowvector v)
{
    real scalar i
    string scalar s
    s = "| " + v[1]
    for (i = 2; i <= cols(v); i++) s = s + " | " + v[i]
    return(s + " |")
}

// A group key as text: a whole number without decimals.
string scalar _dwmr_key(real scalar x)
{
    if (x >= .) return("")
    if (x == floor(x) & abs(x) < 1e15) return(strofreal(x, "%20.0f"))
    return(strofreal(x, "%20.15g"))
}

// The number of distinct non-missing values of a variable.
real scalar _dwmr_nuniq(string scalar v)
{
    real colvector x
    string colvector s
    if (st_isstrvar(v)) {
        s = st_sdata(., v)
        s = select(s, s :!= "")
        return(rows(s) ? rows(uniqrows(s)) : 0)
    }
    x = st_data(., v)
    x = select(x, x :< .)
    return(rows(x) ? rows(uniqrows(x)) : 0)
}

void _dwmr_report(string scalar name, string scalar stamp, string scalar user,
    string scalar cv, string scalar yv, string scalar iv, string scalar vv, string colvector hdr)
{
    string colvector L, sk, keys
    string rowvector gv, gl, names, r
    real colvector val, nk, sel, xs
    real rowvector st
    real scalar i, j, k, n, isstr, nmiss
    string scalar v, lab, nm
    pointer(string colvector) scalar pL

    k = st_nvar()
    names = J(1, k, "")
    for (j = 1; j <= k; j++) {
        lab = st_varlabel(j)
        names[j] = (lab != "" ? lab : st_varname(j))
    }
    L = ("# Descriptive Statistics Report" \ "") \ select(hdr, hdr :!= "") \ ("" \ "## General Preamble" \ "")
    L = L \ ("- **Filename**: " + name) \ ("- **Date and Time**: " + stamp) \ ("- **User**: " + user)
    L = L \ ("- **Number of Observations**: " + strofreal(st_nobs()))
    L = L \ ("- **Number of Unique Country Names**: " + (cv != "" ? strofreal(_dwmr_nuniq(cv)) : "N/A"))
    L = L \ ("- **Number of Unique Years**: " + (yv != "" ? strofreal(_dwmr_nuniq(yv)) : "N/A"))
    L = L \ ("- **Number of Unique Indicators**: " + (iv != "" ? strofreal(_dwmr_nuniq(iv)) : "N/A"))
    L = L \ ("- **Number of Variables in the Database**: " + strofreal(k))
    L = L \ "" \ "## Variable Details Preamble" \ ""
    L = L \ _dwmr_row(("Variable Name", "Type", "Unique Cases", "Mean", "SD", "Min", "Max"))
    L = L \ "|---|---|---|---|---|---|---|"
    for (j = 1; j <= k; j++) {
        v = st_varname(j)
        if (st_isstrvar(j)) {
            r = (names[j], "String", strofreal(_dwmr_nuniq(v)), "", "", "", "")
        }
        else {
            st = _dwmr_stats(st_data(., j))
            r = (names[j], "Numeric", strofreal(_dwmr_nuniq(v)),
                 _dwmr_fmt(st[1]), _dwmr_fmt(st[2]), _dwmr_fmt(st[3]), _dwmr_fmt(st[4]))
        }
        L = L \ _dwmr_row(r)
    }
    L = L \ ""

    if (vv != "") {
        // Text in the value column is missing, as pd.to_numeric(errors = "coerce").
        if (st_isstrvar(vv)) val = strtoreal(strtrim(st_sdata(., vv)))
        else val = st_data(., vv)
        gv = (cv, yv, iv)
        gl = ("Country", "Year", "Indicator")
        for (i = 1; i <= 3; i++) {
            if (gv[i] == "") continue
            nm = names[st_varindex(gv[i])]
            L = L \ ("## Summary by " + gl[i]) \ ""
            L = L \ _dwmr_row((nm, "N", "Mean", "SD", "Min", "Max"))
            L = L \ "|---|---|---|---|---|---|"
            isstr = st_isstrvar(gv[i])
            if (isstr) {
                sk = st_sdata(., gv[i])
                keys = uniqrows(select(sk, sk :!= ""))
                nmiss = sum(sk :== "")
                for (n = 1; n <= rows(keys) + (nmiss > 0); n++) {
                    sel = (n <= rows(keys) ? sk :== keys[n] : sk :== "")
                    xs = select(val, sel)
                    st = _dwmr_stats(xs)
                    L = L \ _dwmr_row(((n <= rows(keys) ? keys[n] : ""), strofreal(sum(xs :< .)),
                        _dwmr_fmt(st[1]), _dwmr_fmt(st[2]), _dwmr_fmt(st[3]), _dwmr_fmt(st[4])))
                }
            }
            else {
                nk = st_data(., gv[i])
                xs = uniqrows(select(nk, nk :< .))
                nmiss = sum(nk :>= .)
                for (n = 1; n <= rows(xs) + (nmiss > 0); n++) {
                    sel = (n <= rows(xs) ? nk :== xs[n] : nk :>= .)
                    st = _dwmr_stats(select(val, sel))
                    L = L \ _dwmr_row(((n <= rows(xs) ? _dwmr_key(xs[n]) : ""),
                        strofreal(sum(select(val, sel) :< .)),
                        _dwmr_fmt(st[1]), _dwmr_fmt(st[2]), _dwmr_fmt(st[3]), _dwmr_fmt(st[4])))
                }
            }
            L = L \ ""
        }
    }
    pL = findexternal("_dwmr_lines")
    if (pL == NULL) pL = crexternal("_dwmr_lines")
    *pL = L
}

// Create a folder and its missing parents, as dir.create(recursive = TRUE).
void _dwmr_mkdirs(string scalar d)
{
    string rowvector parts
    string scalar acc
    real scalar i, start
    parts = tokens(d, "/")
    parts = select(parts, parts :!= "/")
    acc = (substr(d, 1, 2) == "//" ? "//" : (substr(d, 1, 1) == "/" ? "/" : ""))
    start = 1
    if (acc == "//" & cols(parts) >= 2) {
        acc = "//" + parts[1] + "/" + parts[2]
        start = 3
    }
    for (i = start; i <= cols(parts); i++) {
        acc = (acc == "" | acc == "/" ? acc : acc + "/") + parts[i]
        if (strpos(parts[i], ":") & i == 1) continue
        if (!direxists(acc)) (void) _mkdir(acc)
    }
}

// Write the report built by _dwmr_report(), lines joined by LF.
void _dwmr_write(string scalar f)
{
    real scalar fh, i
    string colvector L
    pointer(string colvector) scalar pL
    pL = findexternal("_dwmr_lines")
    L = *pL
    if (fileexists(f)) unlink(f)
    fh = fopen(f, "w")
    for (i = 1; i <= rows(L); i++) fwrite(fh, L[i] + (i < rows(L) ? char(10) : ""))
    fclose(fh)
    rmexternal("_dwmr_lines")
}

end
