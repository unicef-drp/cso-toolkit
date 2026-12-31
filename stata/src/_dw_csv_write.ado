*! version 1.0 13DEC2026 cso-toolkit https://github.com/unicef-drp/cso-toolkit/issues
*! Author: João Pedro Azevedo
*! v1.0: dw_save's CSV, TSV and gzipped writer (v0.16.0)

* _dw_csv_write -- write the data in memory as CSV or TSV, LF line endings.
*
*   _dw_csv_write using "<file>" [, tab gzip]
*
* The bytes R's data.table::fwrite and Python's pandas write for dw_save()
* (step 4, save_line_endings): a header of the variable names; LF after
* every line, on every system (Stata's -export delimited- writes CR LF on
* Windows); a field quoted only when it holds the separator, a double quote,
* CR or LF, with its double quotes doubled; a missing value (numeric or
* string) as an empty field.
*
* Numbers: a whole number below 1e15 with no decimals; any other number
* with 15 significant digits (fwrite's), 7 for a float variable (all that a
* float holds), a leading 0 before the decimal point and an exponent without
* trailing zeros (1e-10). A date or time variable (a %t format) is written
* as its display text. Value labels are not written: the codes are.
*
* -gzip- compresses with Java's GZIPOutputStream (Stata 17 or later): the
* header records no time and no file name, so two saves of the same data
* are the same bytes, as in R and Python. Without Java the write stops.

cap program drop _dw_csv_write
program define   _dw_csv_write
    syntax using/ [, TAB GZip]
    local sep = cond("`tab'" != "", char(9), ",")
    local target `"`using'"'
    if "`gzip'" != "" {
        tempfile raw
        local target `"`raw'"'
    }
    mata: _dw_csv_write_m(st_local("target"), st_local("sep"))
    if "`gzip'" != "" {
        local gzok ""
        local src `"`raw'"'
        local dst `"`using'"'
        if c(stata_version) >= 17 {
            * One line and no braces: Stata 16 has no -java:- and must still
            * be able to read this file. The paths go through sfi.
            capture java: java.io.FileInputStream _dwgi = new java.io.FileInputStream(com.stata.sfi.Macro.getLocal("src")); java.util.zip.GZIPOutputStream _dwgo = new java.util.zip.GZIPOutputStream(new java.io.FileOutputStream(com.stata.sfi.Macro.getLocal("dst"))); byte[] _dwgb = new byte[1048576]; int _dwgn; while ((_dwgn = _dwgi.read(_dwgb)) > 0) _dwgo.write(_dwgb, 0, _dwgn); _dwgi.close(); _dwgo.close(); com.stata.sfi.Macro.setLocal("gzok", "1");
            local jrc = _rc
            capture java: _dwgi.close();
            capture java: _dwgo.close();
        }
        if "`gzok'" != "1" {
            capture erase `"`using'"'
            noi di as error `"{phang}[cso_toolkit.dw_save] Could not write the gzipped file `using'.{p_end}"'
            noi di as error "{phang}  Why: Stata compresses with Java (Stata 17 or later), and Java did not run or could not write the file.{p_end}"
            noi di as error "{phang}  Fix: save as .csv or .dta, or run this save in Stata 17 or later with Java available.{p_end}"
            error 693
        }
    }
end

mata:
string colvector _dw_csv_quote(string colvector s, string scalar sep)
{
    real colvector q
    string colvector r
    real scalar i
    if (length(s) == 0) return(J(0, 1, ""))   // a table without rows
    q = (strpos(s, sep) :> 0) :| (strpos(s, char(34)) :> 0) :| (strpos(s, char(10)) :> 0) :| (strpos(s, char(13)) :> 0)
    r = s
    for (i = 1; i <= rows(s); i++) {
        if (q[i]) r[i] = char(34) + subinstr(s[i], char(34), char(34) + char(34), .) + char(34)
    }
    return(r)
}

string scalar _dw_csv_num1(real scalar x, string scalar type, string scalar fmt)
{
    string scalar s, m, e
    real scalar k
    if (x >= .) return("")
    if (regexm(fmt, "^%-?t")) return(strtrim(strofreal(x, fmt)))
    if (x == trunc(x) & abs(x) < 1e15) return(strtrim(strofreal(x, "%20.0f")))
    if (abs(x) >= 1e15) s = strtrim(strofreal(x, "%24.14e"))
    else if (type == "float") s = strtrim(strofreal(x, "%15.7g"))
    else s = strtrim(strofreal(x, "%24.15g"))
    k = strpos(s, "e")
    if (k) {
        m = substr(s, 1, k - 1)
        e = substr(s, k, .)
        if (strpos(m, ".")) {
            while (substr(m, -1, 1) == "0") m = substr(m, 1, strlen(m) - 1)
            if (substr(m, -1, 1) == ".") m = substr(m, 1, strlen(m) - 1)
        }
        s = m + e
    }
    if (substr(s, 1, 1) == ".") s = "0" + s
    else if (substr(s, 1, 2) == "-.") s = "-0" + substr(s, 2, .)
    return(s)
}

void _dw_csv_write_m(string scalar path, string scalar sep)
{
    real scalar fh, i, j, k, n
    string colvector line, col
    string rowvector names
    string scalar type, fmt
    real colvector x
    k = st_nvar()
    n = st_nobs()
    names = J(1, k, "")
    for (j = 1; j <= k; j++) names[j] = st_varname(j)
    line = J(n, 1, "")
    for (j = 1; j <= k; j++) {
        type = st_vartype(j)
        if (st_isstrvar(j)) col = _dw_csv_quote(st_sdata(., j), sep)
        else {
            fmt = st_varformat(j)
            x = st_data(., j)
            col = J(n, 1, "")
            for (i = 1; i <= n; i++) col[i] = _dw_csv_num1(x[i], type, fmt)
        }
        line = (j == 1 ? col : line :+ sep :+ col)
    }
    if (fileexists(path)) unlink(path)
    fh = fopen(path, "w")
    fwrite(fh, invtokens(_dw_csv_quote(names', sep)', sep) + char(10))
    for (i = 1; i <= n; i++) fwrite(fh, line[i] + char(10))
    fclose(fh)
}
end
